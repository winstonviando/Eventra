"""
views_events.py  --  Member 2: Browse Events + Create Event pages.

Each page calls one stored procedure (sql/05_app_procedures.sql):
    Browse Events  -> sp_browse_events(category, date_from, date_to)
    Create Event   -> sp_event_form_options(organizer)  and  sp_create_event(organizer, ...)
The raw form values are passed straight to MySQL, which parses, validates and saves
them (the triggers in sql/04_triggers.sql check the rules once more). No ORM.
The organizer is always the logged-in account, never the posted value.
"""
import json

from django.contrib import messages
from django.shortcuts import redirect, render
from django.views.decorators.http import require_http_methods

from core.db import call
from core.decorators import ORGANIZER, role_required

TIER_FIELDS = ["tt_name", "tt_section", "tt_price", "tt_quota", "tt_sale_start", "tt_sale_end", "tt_max"]


def browse_events(request):
    params = {k: request.GET.get(k, "") for k in ("category", "date_from", "date_to")}
    categories, tickets = call("sp_browse_events", list(params.values()))
    return render(request, "core/browse_events.html", {
        "categories": categories,
        "tickets": tickets,  # one row per ticket type; the template groups them by event
        "selected_category": params["category"],
        "date_from": params["date_from"],
        "date_to": params["date_to"],
    })


def _render_form(request, form, tiers=None, errors=(), status=200):
    organizers, categories, venues, sections, blank_tiers = call(
        "sp_event_form_options", [request.session["accountId"]])
    return render(request, "core/create_event.html", {
        "organizers": organizers, "categories": categories, "venues": venues,
        "sections": sections, "form": form, "tiers": tiers or blank_tiers, "errors": errors,
    }, status=status)


@role_required([ORGANIZER])
@require_http_methods(["GET", "POST"])
def create_event(request):
    organizer_id = request.session["accountId"]
    if request.method == "GET":
        return _render_form(request, form={"status": "DRAFT", "organizer": organizer_id})

    p = request.POST
    event_args = [organizer_id] + [p.get(k, "") for k in
                                   ("category", "venue", "title", "description", "start", "end", "status")]
    tier_args = [json.dumps(p.getlist(k)) for k in TIER_FIELDS]  # each list sent as a JSON array
    errors, tiers, (result,) = call("sp_create_event", event_args + tier_args)

    if result["event_id"] is None:
        return _render_form(request, form=p, tiers=tiers, errors=errors, status=400)
    if result["warning_message"]:
        messages.warning(request, result["warning_message"])
    messages.success(request, result["success_message"])
    return redirect("browse_events")
