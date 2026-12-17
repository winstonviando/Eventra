"""
views_orders.py  --  Member 1 (Stage 4): Order and Checkout pages.

Routes (add to core/urls.py):
    path("checkout/", views_orders.checkout, name="checkout"),
    path("orders/<str:order_id>/", views_orders.order_detail, name="order_detail"),

Workflow (one transaction chain, each step is a stored procedure from sql/queries_member1.sql):
    1. /checkout/            choose customer + ticket type + quantity  -> sp_create_order  (order is PENDING)
    2. /orders/<id>/         confirm payment                           -> sp_pay_order     (order PAID, tickets issued)
       /orders/<id>/         or cancel the order                       -> sp_cancel_order  (quota released)

Raw SQL only (no ORM, no Django models). The procedures do their own locking and checks, so
they are called in autocommit mode and must NOT be wrapped in transaction.atomic().
"""
from django.contrib import messages
from django.db import DatabaseError, connection
from django.http import Http404
from django.shortcuts import redirect, render
from django.views.decorators.http import require_http_methods

from core.decorators import CUSTOMER, role_required

# Same labels as the Member 3 seed data, plus QRIS, so reports group payments under one name.
PAYMENT_METHODS = ["Bank Transfer", "E-Wallet", "Credit Card", "QRIS"]


class ProcedureError(Exception):
    """A stored procedure rejected the request (SIGNAL 45000). str(e) is the readable reason."""


def _rows(sql, params=()):
    with connection.cursor() as cur:
        cur.execute(sql, params)
        cols = [c[0] for c in cur.description]
        return [dict(zip(cols, r)) for r in cur.fetchall()]


def _call(name, args):
    """CALL a stored procedure and return the rows of its first result set as dicts."""
    placeholders = ", ".join(["%s"] * len(args))
    try:
        with connection.cursor() as cur:
            cur.execute(f"CALL {name}({placeholders})", list(args))
            rows = []
            if cur.description:
                cols = [c[0] for c in cur.description]
                rows = [dict(zip(cols, r)) for r in cur.fetchall()]
            while cur.nextset():  # drain the remaining result sets or the connection gets out of sync
                pass
            return rows
    except DatabaseError as exc:
        # Procedure errors look like (1644, 'Not enough tickets left for this ticket type').
        text = exc.args[1] if len(exc.args) > 1 else str(exc)
        raise ProcedureError(text) from exc


# ----------------------------------------------------------------------------
# STEP 1: CHECKOUT (choose what to buy)
# ----------------------------------------------------------------------------
OPEN_TYPES_SQL = """
SELECT e.eventId   AS event_id, e.title, e.startDate AS start_date,
       v.name      AS venue,
       tt.typeId   AS type_id, tt.name AS type_name, tt.price, tt.quota, tt.maxPerUser AS max_per_user,
       sec.name    AS section, sec.capacity AS section_capacity,
       COALESCE(ts.sold, 0) AS sold,
       COALESCE(ss.sold, 0) AS section_sold
FROM TicketType tt
JOIN Event e ON e.eventId = tt.eventId
LEFT JOIN Venue v ON v.venueId = e.venueId
LEFT JOIN Section sec ON sec.sectionId = tt.sectionId
LEFT JOIN (
    SELECT oi.typeId, SUM(oi.quantity) AS sold
    FROM OrderItem oi JOIN `Order` o ON o.orderId = oi.orderId
    WHERE o.status IN ('PENDING','PAID')
    GROUP BY oi.typeId
) ts ON ts.typeId = tt.typeId
LEFT JOIN (
    SELECT t2.eventId, t2.sectionId, SUM(oi.quantity) AS sold
    FROM TicketType t2
    JOIN OrderItem oi ON oi.typeId = t2.typeId
    JOIN `Order` o ON o.orderId = oi.orderId
    WHERE o.status IN ('PENDING','PAID') AND t2.sectionId IS NOT NULL
    GROUP BY t2.eventId, t2.sectionId
) ss ON ss.eventId = tt.eventId AND ss.sectionId = tt.sectionId
WHERE e.status = 'PUBLISHED'
  AND CURRENT_TIMESTAMP BETWEEN tt.saleStart AND tt.saleEnd
ORDER BY e.startDate, e.eventId, tt.price DESC
"""


def _open_ticket_types():
    """Ticket types that can be bought right now, grouped by event, with live remaining counts."""
    events = {}
    for r in _rows(OPEN_TYPES_SQL):
        ev = events.setdefault(r["event_id"], {
            "title": r["title"], "start": r["start_date"], "venue": r["venue"], "types": [],
        })
        remaining = r["quota"] - int(r["sold"])
        if r["section"]:  # the section's physical capacity can also run out
            remaining = min(remaining, r["section_capacity"] - int(r["section_sold"]))
        remaining = max(remaining, 0)
        ev["types"].append({
            "id": r["type_id"], "name": r["type_name"], "section": r["section"],
            "price": r["price"], "remaining": remaining, "max_per_user": r["max_per_user"],
        })
    return list(events.values())


@role_required([CUSTOMER])
@require_http_methods(["GET", "POST"])
def checkout(request):
    customer_id = request.session["accountId"]
    selected = {
        "customer": customer_id,
        "type_id": request.POST.get("type_id", ""),
        "quantity": request.POST.get("quantity", "1"),
    }

    if request.method == "POST":
        try:
            qty = int(selected["quantity"])
        except ValueError:
            qty = 0
        if not selected["type_id"]:
            messages.error(request, "Please choose a ticket type.")
        elif qty < 1:
            messages.error(request, "Quantity must be a whole number of at least 1.")
        else:
            try:
                order = _call("sp_create_order", [selected["customer"], selected["type_id"], qty])[0]
            except ProcedureError as exc:
                messages.error(request, str(exc))
            else:
                messages.success(request, f"Order {order['orderId']} created. Confirm payment to receive your tickets.")
                return redirect("order_detail", order_id=order["orderId"])

    context = {
        "customers": _rows(
            "SELECT a.accountId AS id, a.fullName AS name, a.email "
            "FROM Customer c JOIN Account a ON a.accountId = c.customerId WHERE c.customerId = %s",
            [customer_id],
        ),
        "events": _open_ticket_types(),
        "selected": selected,
    }
    return render(request, "core/checkout.html", context)


# ----------------------------------------------------------------------------
# STEP 2: ORDER PAGE (confirm payment / cancel / see tickets)
# ----------------------------------------------------------------------------
def _load_order(order_id):
    orders = _rows(
        "SELECT o.orderId AS order_id, o.customerId AS customer_id, o.status, o.orderDate AS order_date, "
        "       o.totalAmount AS total, a.fullName AS customer, a.email "
        "FROM `Order` o JOIN Account a ON a.accountId = o.customerId WHERE o.orderId = %s",
        [order_id],
    )
    if not orders:
        raise Http404("Order not found")
    order = orders[0]
    order["items"] = _rows(
        "SELECT oi.quantity, oi.unitPrice AS unit_price, tt.name AS type_name, "
        "       e.title, e.startDate AS start_date "
        "FROM OrderItem oi "
        "JOIN TicketType tt ON tt.typeId = oi.typeId "
        "JOIN Event e ON e.eventId = tt.eventId "
        "WHERE oi.orderId = %s",
        [order_id],
    )
    payments = _rows(
        "SELECT method, amount, status, transactionRef AS ref, paidAt AS paid_at "
        "FROM Payment WHERE orderId = %s",
        [order_id],
    )
    order["payment"] = payments[0] if payments else None
    order["tickets"] = _rows(
        "SELECT t.ticketId AS id, t.ticketCode AS code, t.attendeeName AS attendee, t.status "
        "FROM Ticket t JOIN OrderItem oi ON oi.itemId = t.orderItemId "
        "WHERE oi.orderId = %s ORDER BY t.ticketId",
        [order_id],
    )
    return order


@role_required([CUSTOMER])
@require_http_methods(["GET", "POST"])
def order_detail(request, order_id):
    # A customer may only open, pay or cancel their own orders.
    owner = _rows("SELECT customerId FROM `Order` WHERE orderId = %s", [order_id])
    if not owner:
        raise Http404("Order not found")
    if owner[0]["customerId"] != request.session["accountId"]:
        return render(request, "auth/access_denied.html", {
            "allowed_roles": ["the customer who placed this order"],
            "current_role": request.session.get("accountType"),
        }, status=403)

    if request.method == "POST":
        action = request.POST.get("action", "")
        try:
            if action == "pay":
                method = request.POST.get("method", "").strip()
                if method not in PAYMENT_METHODS:
                    raise ProcedureError("Please choose a payment method.")
                tickets = _call("sp_pay_order", [order_id, method, None])
                messages.success(request, f"Payment confirmed. {len(tickets)} ticket(s) issued.")
            elif action == "cancel":
                result = _call("sp_cancel_order", [order_id])[0]
                messages.success(
                    request,
                    f"Order cancelled ({result['ticketsReleased']} ticket(s) released back to sale).",
                )
            else:
                raise ProcedureError("Unknown action.")
        except ProcedureError as exc:
            messages.error(request, str(exc))
        return redirect("order_detail", order_id=order_id)  # post/redirect/get: a refresh cannot pay twice

    return render(request, "core/order_detail.html", {
        "order": _load_order(order_id),
        "payment_methods": PAYMENT_METHODS,
    })