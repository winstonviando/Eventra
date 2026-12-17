"""
views_portal.py - Customer "My Tickets" page, scoped to the logged-in customer.

Data comes from the stored procedure sp_my_tickets (sql/05_app_procedures.sql). No ORM.
"""
from django.shortcuts import render

from core.db import call
from core.decorators import CUSTOMER, role_required


@role_required([CUSTOMER])
def my_tickets(request):
    orders, tickets = call("sp_my_tickets", [request.session["accountId"]])
    return render(request, "core/my_tickets.html", {"orders": orders, "tickets": tickets})
