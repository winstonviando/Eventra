"""
views_events.py  --  Member 2 (Stage 4): Browse Events + Create Event pages.

Integration (Member 1 owns urls.py):
    from core import views_events
    path("events/", views_events.browse_events, name="browse_events"),
    path("events/new/", views_events.create_event, name="create_event"),

Database: PostgreSQL, tables as defined in 01_schema.sql ("Event", "TicketType", ...).
Raw SQL is used on purpose (the schema is hand-written, there are no Django models).
Quota rule (same as Q5/Q6): orders with status PENDING or PAID hold quota; CANCELLED frees it.
"""
from datetime import datetime, timedelta
from decimal import Decimal, InvalidOperation

from django.contrib import messages
from django.db import connection, transaction
from django.shortcuts import redirect, render
from django.views.decorators.http import require_http_methods

LOW_STOCK_THRESHOLD = 10  # show "Almost sold out" at or below this many tickets


def _rows(sql, params=()):
    with connection.cursor() as cur:
        cur.execute(sql, params)
        cols = [c[0] for c in cur.description]
        return [dict(zip(cols, r)) for r in cur.fetchall()]


def _parse_date(value):
    try:
        return datetime.strptime(value, "%Y-%m-%d")
    except (TypeError, ValueError):
        return None


def _parse_dt(value):
    try:
        return datetime.strptime(value, "%Y-%m-%dT%H:%M")
    except (TypeError, ValueError):
        return None


# ----------------------------------------------------------------------------
# BROWSE EVENTS
# ----------------------------------------------------------------------------
BROWSE_SQL = """
SELECT e.eventId   AS event_id,
       e.title, e.description, e.startDate AS start_date, e.endDate AS end_date,
       c.name      AS category,
       v.name      AS venue, v.city,
       tt.typeId   AS type_id,
       tt.name     AS type_name,
       tt.price, tt.quota,
       COALESCE(ts.sold, 0)  AS sold,
       sec.name    AS section,
       sec.capacity AS section_capacity,
       COALESCE(ss.sold, 0)  AS section_sold
FROM "Event" e
JOIN "Category"   c   ON c.categoryId = e.categoryId
LEFT JOIN "Venue" v   ON v.venueId    = e.venueId
JOIN "TicketType" tt  ON tt.eventId   = e.eventId
LEFT JOIN "Section" sec ON sec.sectionId = tt.sectionId
LEFT JOIN (
    SELECT oi.typeId, SUM(oi.quantity) AS sold
    FROM "OrderItem" oi JOIN "Order" o ON o.orderId = oi.orderId
    WHERE o.status IN ('PENDING','PAID')
    GROUP BY oi.typeId
) ts ON ts.typeId = tt.typeId
LEFT JOIN (
    SELECT t2.eventId, t2.sectionId, SUM(oi.quantity) AS sold
    FROM "TicketType" t2
    JOIN "OrderItem" oi ON oi.typeId = t2.typeId
    JOIN "Order" o ON o.orderId = oi.orderId
    WHERE o.status IN ('PENDING','PAID') AND t2.sectionId IS NOT NULL
    GROUP BY t2.eventId, t2.sectionId
) ss ON ss.eventId = tt.eventId AND ss.sectionId = tt.sectionId
WHERE {where}
ORDER BY e.startDate, e.eventId, tt.price DESC
"""


def browse_events(request):
    category = request.GET.get("category", "").strip()
    date_from = request.GET.get("date_from", "").strip()
    date_to = request.GET.get("date_to", "").strip()

    where, params = ["e.status = 'PUBLISHED'"], []
    if category.isdigit():
        where.append("e.categoryId = %s")
        params.append(int(category))
    d_from, d_to = _parse_date(date_from), _parse_date(date_to)
    if d_from:
        where.append("e.startDate >= %s")
        params.append(d_from)
    if d_to:
        where.append("e.startDate < %s")
        params.append(d_to + timedelta(days=1))
    if not d_from and not d_to:
        where.append("e.endDate >= CURRENT_TIMESTAMP")  # default: upcoming only

    events = {}
    for r in _rows(BROWSE_SQL.format(where=" AND ".join(where)), params):
        ev = events.setdefault(r["event_id"], {
            "id": r["event_id"], "title": r["title"], "description": r["description"],
            "start": r["start_date"], "end": r["end_date"], "category": r["category"],
            "venue": r["venue"], "city": r["city"], "tickets": [],
        })
        remaining = r["quota"] - r["sold"]
        if r["section"]:  # the section's physical capacity can also run out
            remaining = min(remaining, r["section_capacity"] - r["section_sold"])
        remaining = max(remaining, 0)
        ev["tickets"].append({
            "name": r["type_name"], "section": r["section"], "price": r["price"],
            "quota": r["quota"], "remaining": remaining,
            "sold_out": remaining == 0,
            "low": 0 < remaining <= LOW_STOCK_THRESHOLD,
        })

    context = {
        "events": list(events.values()),
        "categories": _rows('SELECT categoryId AS id, name FROM "Category" ORDER BY name'),
        "selected_category": category,
        "date_from": date_from,
        "date_to": date_to,
    }
    return render(request, "core/browse_events.html", context)


# ----------------------------------------------------------------------------
# CREATE EVENT
# ----------------------------------------------------------------------------
def _form_options():
    return {
        "organizers": _rows(
            'SELECT o.organizerId AS id, o.organizationName AS name '
            'FROM "Organizer" o ORDER BY o.organizationName'),
        "categories": _rows('SELECT categoryId AS id, name FROM "Category" ORDER BY name'),
        "venues": _rows('SELECT venueId AS id, name, city FROM "Venue" ORDER BY name'),
        "sections": _rows(
            'SELECT s.sectionId AS id, s.venueId AS venue_id, s.name, s.capacity '
            'FROM "Section" s ORDER BY s.venueId, s.name'),
    }


def _empty_tier():
    return {"name": "", "section": "", "price": "", "quota": "", "sale_start": "",
            "sale_end": "", "max_per_user": "4"}


@require_http_methods(["GET", "POST"])
def create_event(request):
    ctx = _form_options()
    if request.method == "GET":
        ctx.update({"form": {"status": "DRAFT"}, "tiers": [_empty_tier()], "errors": []})
        return render(request, "core/create_event.html", ctx)

    p = request.POST
    form = {k: p.get(k, "").strip() for k in
            ("organizer", "category", "venue", "title", "description", "start", "end", "status")}
    tiers = [
        {"name": n.strip(), "section": s.strip(), "price": pr.strip(), "quota": q.strip(),
         "sale_start": ss.strip(), "sale_end": se.strip(), "max_per_user": m.strip()}
        for n, s, pr, q, ss, se, m in zip(
            p.getlist("tt_name"), p.getlist("tt_section"), p.getlist("tt_price"),
            p.getlist("tt_quota"), p.getlist("tt_sale_start"), p.getlist("tt_sale_end"),
            p.getlist("tt_max"))
    ]
    tiers = [t for t in tiers if t["name"]]  # ignore blank rows

    errors = []
    valid_ids = {k: {str(r["id"]) for r in ctx[plural]} for k, plural in
                 (("organizer", "organizers"), ("category", "categories"), ("venue", "venues"))}
    if form["organizer"] not in valid_ids["organizer"]:
        errors.append("Choose a valid organizer.")
    if form["category"] not in valid_ids["category"]:
        errors.append("Choose a valid category.")
    if form["venue"] and form["venue"] not in valid_ids["venue"]:
        errors.append("Choose a valid venue.")
    if not form["title"]:
        errors.append("Event title is required.")
    if form["status"] not in ("DRAFT", "PUBLISHED"):
        form["status"] = "DRAFT"
    start, end = _parse_dt(form["start"]), _parse_dt(form["end"])
    if not start or not end:
        errors.append("Start and end date/time are required.")
    elif end < start:
        errors.append("End date/time cannot be before the start.")

    section_venue = {str(s["id"]): str(s["venue_id"]) for s in ctx["sections"]}
    clean_tiers, seen = [], set()
    if not tiers:
        errors.append("Add at least one ticket type.")
    for i, t in enumerate(tiers, 1):
        label = f"Ticket type {i} ({t['name']})"
        if t["name"].lower() in seen:
            errors.append(f"{label}: duplicate ticket type name.")
        seen.add(t["name"].lower())
        try:
            price = Decimal(t["price"])
            if price < 0:
                raise InvalidOperation
        except InvalidOperation:
            errors.append(f"{label}: price must be a number, 0 or more.")
            price = None
        try:
            quota = int(t["quota"])
            if quota <= 0:
                raise ValueError
        except ValueError:
            errors.append(f"{label}: quota must be a whole number above 0.")
            quota = None
        try:
            max_pu = int(t["max_per_user"] or 4)
            if max_pu <= 0:
                raise ValueError
        except ValueError:
            errors.append(f"{label}: max per user must be a whole number above 0.")
            max_pu = None
        section_id = None
        if t["section"]:
            if not form["venue"]:
                errors.append(f"{label}: choose a venue before assigning a section.")
            elif section_venue.get(t["section"]) != form["venue"]:
                errors.append(f"{label}: that section does not belong to the chosen venue.")
            else:
                section_id = int(t["section"])
        sale_start = _parse_dt(t["sale_start"]) or datetime.now().replace(second=0, microsecond=0)
        sale_end = _parse_dt(t["sale_end"]) or start
        if sale_end and sale_end < sale_start:
            errors.append(f"{label}: sales must end after they start.")
        clean_tiers.append((t["name"], section_id, price, quota, sale_start, sale_end, max_pu))

    if errors:
        ctx.update({"form": form, "tiers": tiers or [_empty_tier()], "errors": errors})
        return render(request, "core/create_event.html", ctx, status=400)

    with transaction.atomic(), connection.cursor() as cur:
        cur.execute(
            'INSERT INTO "Event"(organizerId, categoryId, venueId, title, description, '
            'startDate, endDate, status) VALUES (%s,%s,%s,%s,%s,%s,%s,%s) RETURNING eventId',
            [int(form["organizer"]), int(form["category"]), int(form["venue"]) if form["venue"] else None,
             form["title"], form["description"], start, end, form["status"]])
        event_id = cur.fetchone()[0]
        for name, section_id, price, quota, s_start, s_end, max_pu in clean_tiers:
            cur.execute(
                'INSERT INTO "TicketType"(eventId, sectionId, name, price, quota, saleStart, '
                'saleEnd, maxPerUser) VALUES (%s,%s,%s,%s,%s,%s,%s,%s)',
                [event_id, section_id, name, price, quota, s_start, s_end, max_pu])

    if form["status"] == "PUBLISHED":
        messages.success(request, f'Event "{form["title"]}" was created and is now visible to customers.')
    else:
        messages.success(request, f'Event "{form["title"]}" was saved as a draft. Publish it to show it in Browse Events.')
    return redirect("browse_events")
