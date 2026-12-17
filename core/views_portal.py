"""
views_portal.py - Customer "My Tickets" page (raw SQL, scoped to the logged-in customer).
"""
from django.db import connection
from django.shortcuts import render

from core.decorators import CUSTOMER, role_required


def _rows(sql, params=()):
    with connection.cursor() as cur:
        cur.execute(sql, params)
        cols = [c[0] for c in cur.description]
        return [dict(zip(cols, r)) for r in cur.fetchall()]


@role_required([CUSTOMER])
def my_tickets(request):
    customer_id = request.session["accountId"]
    orders = _rows(
        "SELECT o.orderId AS order_id, o.orderDate AS order_date, o.totalAmount AS total, o.status "
        "FROM `Order` o WHERE o.customerId = %s ORDER BY o.orderDate DESC, o.orderId DESC",
        [customer_id],
    )
    tickets = _rows(
        "SELECT t.ticketCode AS code, t.attendeeName AS attendee, t.status, "
        "       tt.name AS type_name, e.title, e.startDate AS start_date, o.orderId AS order_id "
        "FROM Ticket t "
        "JOIN OrderItem oi ON oi.itemId = t.orderItemId "
        "JOIN `Order` o ON o.orderId = oi.orderId "
        "JOIN TicketType tt ON tt.typeId = oi.typeId "
        "JOIN Event e ON e.eventId = tt.eventId "
        "WHERE o.customerId = %s ORDER BY e.startDate, t.ticketId",
        [customer_id],
    )
    return render(request, "core/my_tickets.html", {"orders": orders, "tickets": tickets})
