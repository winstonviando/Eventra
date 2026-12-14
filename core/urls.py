from django.urls import path
from django.views.generic import RedirectView

from core import views_analytics, views_auth, views_events, views_gate, views_orders, views_portal

urlpatterns = [
    path("", RedirectView.as_view(pattern_name="browse_events", permanent=False)),
    path("events/", views_events.browse_events, name="browse_events"),
    path("events/new/", views_events.create_event, name="create_event"),
    path("checkout/", views_orders.checkout, name="checkout"),
    path("orders/<str:order_id>/", views_orders.order_detail, name="order_detail"),
    path("dashboard/", views_analytics.dashboard, name="dashboard"),
    path("gate/", views_gate.gate_checkin, name="gate_checkin"),
    path("tickets/", views_portal.my_tickets, name="my_tickets"),
    path("login/", views_auth.login_view, name="login"),
    path("logout/", views_auth.logout_view, name="logout"),
]   