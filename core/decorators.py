"""
decorators.py - session-based login check + role-based access control (RBAC).

Roles are the values of Account.accountType in MySQL: 'CUSTOMER', 'ORGANIZER', 'STAFF'.
Usage:
    @role_required(["CUSTOMER"])
    def checkout(request): ...
"""
from functools import wraps

from django.contrib import messages
from django.shortcuts import redirect, render
from django.utils.http import urlencode

CUSTOMER = "CUSTOMER"
ORGANIZER = "ORGANIZER"
STAFF = "STAFF"


def role_required(allowed_roles):
    allowed = {r.upper() for r in allowed_roles}

    def decorator(view):
        @wraps(view)
        def wrapper(request, *args, **kwargs):
            role = request.session.get("accountType")
            if not request.session.get("accountId") or not role:
                messages.warning(request, "Please log in to continue.")
                query = urlencode({"next": request.get_full_path()})
                return redirect(f"/login/?{query}")
            if role not in allowed:
                return render(
                    request,
                    "auth/access_denied.html",
                    {"allowed_roles": sorted(allowed), "current_role": role},
                    status=403,
                )
            return view(request, *args, **kwargs)

        return wrapper

    return decorator
