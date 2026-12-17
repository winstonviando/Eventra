"""
views_orders.py  --  Member 1: Checkout and Order pages (customers only).

Workflow (each step is one stored procedure; the rules are enforced by the triggers
in sql/04_triggers.sql):
    1. /checkout/      choose ticket type + quantity -> sp_create_order (order PENDING)
    2. /orders/<id>/   confirm payment or cancel      -> sp_order_action
                       (calls sp_pay_order: order PAID, tickets issued,
                        or sp_cancel_order: quota released)
Page data comes from sp_checkout_options, sp_order_access and sp_order_detail
(sql/05_app_procedures.sql). The customer is always the logged-in account; MySQL checks
that an order belongs to them. No ORM. The procedures manage their own transactions,
so they run in autocommit mode and must NOT be wrapped in transaction.atomic().
"""
from django.contrib import messages
from django.db import DatabaseError
from django.http import Http404
from django.shortcuts import redirect, render
from django.views.decorators.http import require_http_methods

from core.db import call, error_message
from core.decorators import CUSTOMER, role_required


@role_required([CUSTOMER])
@require_http_methods(["GET", "POST"])
def checkout(request):
    customer_id = request.session["accountId"]
    if request.method == "POST":
        try:
            (order,), *_ = call("sp_create_order", [customer_id] + [request.POST.get(k, "")
                                                                   for k in ("type_id", "quantity")])
        except DatabaseError as exc:
            messages.error(request, error_message(exc))
        else:
            messages.success(request, order["message"])
            return redirect("order_detail", order_id=order["orderId"])

    customers, ticket_types = call("sp_checkout_options", [customer_id])
    return render(request, "core/checkout.html", {
        "customers": customers,
        "ticket_types": ticket_types,  # ordered by event; the template groups them
        "selected": request.POST,
    })


@role_required([CUSTOMER])
@require_http_methods(["GET", "POST"])
def order_detail(request, order_id):
    customer_id = request.session["accountId"]
    (access,), = call("sp_order_access", [order_id, customer_id])
    if access["access"] == "NOT_FOUND":
        raise Http404("Order not found")
    if access["access"] == "DENIED":
        return render(request, "auth/access_denied.html", {
            "allowed_roles": ["the customer who placed this order"],
            "current_role": request.session.get("accountType"),
        }, status=403)

    if request.method == "POST":
        try:
            (result, *_), *_ = call("sp_order_action", [
                order_id, customer_id, request.POST.get("action", ""), request.POST.get("method", "")])
            messages.success(request, result["message"])
        except DatabaseError as exc:
            messages.error(request, error_message(exc))
        return redirect("order_detail", order_id=order_id)  # post/redirect/get: a refresh cannot pay twice

    order, items, payment, tickets, payment_methods = call("sp_order_detail", [order_id])
    return render(request, "core/order_detail.html", {
        "order": order[0],
        "items": items,
        "payment": payment[0] if payment else None,
        "tickets": tickets,
        "payment_methods": payment_methods,
    })
