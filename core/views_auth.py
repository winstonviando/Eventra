"""
views_auth.py - Login / Logout against the existing MySQL Account table (raw SQL, no ORM).

Sessions use the signed-cookie backend (settings.SESSION_ENGINE), so nothing is stored in MySQL.
Seed data stores passwordHash as plain placeholder text (e.g. 'hash_org1'); real Django hashes
(pbkdf2_sha256$..., argon2$..., etc.) are also accepted, so the table can be upgraded later.
"""
from django.contrib import messages
from django.contrib.auth.hashers import check_password, identify_hasher
from django.db import connection
from django.shortcuts import redirect, render
from django.utils.crypto import constant_time_compare
from django.utils.http import url_has_allowed_host_and_scheme
from django.views.decorators.http import require_http_methods

HOME_BY_ROLE = {
    "CUSTOMER": "browse_events",
    "ORGANIZER": "dashboard",
    "STAFF": "gate_checkin",
}

# Taken from sql/02_seed_member2.sql and sql/02_seed_member3.sql (shown on the login page).
DEMO_ACCOUNTS = [
    {"role": "CUSTOMER", "name": "Raka Pratama", "email": "raka@example.com", "password": "hash_cust1", "note": "has seeded orders"},
    {"role": "CUSTOMER", "name": "Maya Putri", "email": "maya@example.com", "password": "hash_cust2", "note": ""},
    {"role": "ORGANIZER", "name": "Nusantara Live", "email": "org1@nusantaralive.id", "password": "hash_org1", "note": "events EVT001, EVT005"},
    {"role": "ORGANIZER", "name": "Tech Indo Events", "email": "org2@techindo.id", "password": "hash_org2", "note": "events EVT002, EVT004"},
    {"role": "STAFF", "name": "Budi Santoso", "email": "budi@nusantaralive.id", "password": "hash_stf1", "note": "works for Nusantara Live"},
    {"role": "STAFF", "name": "Agus Pratama", "email": "agus@techindo.id", "password": "hash_stf3", "note": "works for Tech Indo"},
]


def _password_ok(raw, stored):
    try:
        identify_hasher(stored)
    except ValueError:
        return constant_time_compare(raw, stored)  # plain text, as in the seed data
    return check_password(raw, stored)


def _find_account(email):
    with connection.cursor() as cur:
        cur.execute(
            "SELECT accountId, fullName, passwordHash, accountType FROM Account WHERE email = %s",
            [email],
        )
        row = cur.fetchone()
    if not row:
        return None
    return {"accountId": row[0], "fullName": row[1], "passwordHash": row[2], "accountType": row[3]}


@require_http_methods(["GET", "POST"])
def login_view(request):
    next_url = request.POST.get("next") or request.GET.get("next") or ""

    if request.method == "POST":
        email = request.POST.get("email", "").strip()
        password = request.POST.get("password", "")
        account = _find_account(email) if email else None

        if account and _password_ok(password, account["passwordHash"]):
            request.session.flush()  # new session key: prevents session fixation
            request.session["accountId"] = account["accountId"]
            request.session["fullName"] = account["fullName"]
            request.session["accountType"] = account["accountType"]
            if next_url and url_has_allowed_host_and_scheme(
                next_url, allowed_hosts={request.get_host()}, require_https=request.is_secure()
            ):
                return redirect(next_url)
            return redirect(HOME_BY_ROLE.get(account["accountType"], "browse_events"))

        messages.error(request, "Invalid email or password.")

    return render(request, "auth/login.html", {
        "next": next_url,
        "demo_accounts": DEMO_ACCOUNTS,
        "email": request.POST.get("email", ""),
    })


def logout_view(request):
    request.session.flush()
    messages.success(request, "You have been logged out.")
    return redirect("login")
