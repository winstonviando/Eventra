
from django.urls import path
from django.views.generic import RedirectView

from core import views_events
from core import views_analytics

urlpatterns = [
    path("", RedirectView.as_view(pattern_name="browse_events", permanent=False)),
    path("events/", views_events.browse_events, name="browse_events"),
    path("events/new/", views_events.create_event, name="create_event"),

    # Member 3: Analytics Dashboard
    path("dashboard/", views_analytics.dashboard, name="dashboard"),

    # Member 1: add checkout (views_orders), gate check-in
    # Member 3: my tickets
]
