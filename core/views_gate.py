"""
views_gate.py  --  Member 1: Gate check-in page (gate staff only).

The logged-in staff member types (or scans) a ticket code and the page calls sp_check_in.
MySQL does all the work: the procedure checks the input, and the CheckIn triggers
(sql/04_triggers.sql)
    - reject unknown, already used and cancelled tickets, and cancelled events,
    - reject staff who work for a different organizer than the event,
    - otherwise insert the CheckIn row and mark the ticket USED (one atomic transaction).
The page data (this staff member, recent check-ins) comes from sp_gate_page. No ORM.
"""
from django.contrib import messages
from django.db import DatabaseError
from django.shortcuts import redirect, render
from django.views.decorators.http import require_http_methods

from core.db import call, error_message
from core.decorators import STAFF, role_required


@role_required([STAFF])
@require_http_methods(["GET", "POST"])
def gate_checkin(request):
    staff_id = request.session["accountId"]  # the logged-in staff member is the one scanning
    if request.method == "POST":
        try:
            (result,), = call("sp_check_in", [request.POST.get("code", ""), staff_id])
            messages.success(request, result["message"])
        except DatabaseError as exc:
            messages.error(request, error_message(exc))
        return redirect("gate_checkin")  # post/redirect/get so a refresh cannot scan twice

    staff_list, recent = call("sp_gate_page", [staff_id])
    return render(request, "core/gate_checkin.html", {
        "staff_list": staff_list,
        "selected_staff": staff_id,
        "recent": recent,
    })
