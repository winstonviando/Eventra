"""
views_gate.py  --  Member 1 (Stage 4): Gate check-in page.

Route (add to core/urls.py):
    path("gate/", views_gate.gate_checkin, name="gate_checkin"),

A gate staff member types (or scans) a ticket code and the page calls sp_check_in, which:
    - rejects unknown, already used and cancelled tickets, and cancelled events,
    - rejects staff who work for a different organizer than the event,
    - otherwise inserts a CheckIn row and marks the ticket USED (one atomic transaction).

Raw SQL only (no ORM). Like the checkout page, the procedure is called in autocommit mode.
"""
from django.contrib import messages
from django.db import DatabaseError, connection
from django.shortcuts import redirect, render
from django.urls import reverse
from django.utils.http import urlencode
from django.views.decorators.http import require_http_methods

STAFF_SQL = """
SELECT s.staffId AS id, a.fullName AS name, s.role, o.organizationName AS organizer
FROM Staff s
JOIN Account a   ON a.accountId   = s.staffId
JOIN Organizer o ON o.organizerId = s.organizerId
ORDER BY o.organizationName, a.fullName
"""

RECENT_SQL = """
SELECT c.checkInTime AS time, t.ticketCode AS code, t.attendeeName AS attendee,
       e.title AS event, a.fullName AS staff
FROM CheckIn c
JOIN Ticket t     ON t.ticketId = c.ticketId
JOIN OrderItem oi ON oi.itemId  = t.orderItemId
JOIN TicketType tt ON tt.typeId = oi.typeId
JOIN Event e      ON e.eventId  = tt.eventId
JOIN Account a    ON a.accountId = c.staffId
ORDER BY c.checkInTime DESC, c.checkinId DESC
LIMIT 10
"""


def _rows(sql, params=()):
    with connection.cursor() as cur:
        cur.execute(sql, params)
        cols = [c[0] for c in cur.description]
        return [dict(zip(cols, r)) for r in cur.fetchall()]


def _check_in(code, staff_id):
    """CALL sp_check_in and return its result row. Raises DatabaseError if the gate rejects it."""
    with connection.cursor() as cur:
        cur.execute("CALL sp_check_in(%s, %s)", [code, staff_id])
        cols = [c[0] for c in cur.description]
        row = dict(zip(cols, cur.fetchone()))
        while cur.nextset():  # drain remaining result sets so the connection stays in sync
            pass
        return row


@require_http_methods(["GET", "POST"])
def gate_checkin(request):
    if request.method == "POST":
        staff_id = request.POST.get("staff", "").strip()
        code = request.POST.get("code", "").strip()

        if not staff_id:
            messages.error(request, "Choose which gate staff member is scanning.")
        elif not code:
            messages.error(request, "Enter or scan a ticket code.")
        else:
            try:
                r = _check_in(code, staff_id)
                messages.success(
                    request,
                    f"{r['attendeeName']} is checked in for {r['eventTitle']} "
                    f"(ticket {r['ticketCode']}, check-in {r['checkinId']}).",
                )
            except DatabaseError as exc:
                # Procedure rejections look like (1644, 'Rejected: ticket has already been checked in').
                text = exc.args[1] if len(exc.args) > 1 else str(exc)
                text = text.removeprefix("Rejected: ")
                messages.error(request, text[:1].upper() + text[1:])
        # Post/redirect/get, and keep the same staff member selected for the next scan.
        target = reverse("gate_checkin")
        if staff_id:
            target += "?" + urlencode({"staff": staff_id})
        return redirect(target)

    return render(request, "core/gate_checkin.html", {
        "staff_list": _rows(STAFF_SQL),
        "selected_staff": request.GET.get("staff", ""),
        "recent": _rows(RECENT_SQL),
    })