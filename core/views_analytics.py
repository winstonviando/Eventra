"""
views_analytics.py  --  Member 3: Organizer analytics dashboard.

An organizer only sees their own organization's analytics. All report data, totals and
the revenue bar widths come from the stored procedure sp_dashboard
(sql/05_app_procedures.sql), which reads the views in sql/03_views.sql.
No ORM, no processing in Python.
"""
from django.shortcuts import render

from core.db import call
from core.decorators import ORGANIZER, role_required

RESULT_SETS = ["organizers", "totals", "financial_summary", "ticket_rankings",
               "attendance", "staff_checkins", "section_sales"]


@role_required([ORGANIZER])
def dashboard(request):
    organizer_id = request.session["accountId"]
    context = dict(zip(RESULT_SETS, call("sp_dashboard", [organizer_id])))
    context.update(context.pop("totals")[0])
    context["selected_organizer"] = organizer_id
    context["own_only"] = True
    return render(request, "core/dashboard.html", context)
