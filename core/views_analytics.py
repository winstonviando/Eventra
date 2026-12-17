
from pathlib import Path
from django.shortcuts import render
from django.db import connection

from core.decorators import ORGANIZER, role_required
import sqlparse


def get_analytics():
    sql_file = (
        Path(__file__).resolve().parent.parent
        / "sql"
        / "queries_member3.sql"
    )

    sql_content = sql_file.read_text(encoding="utf-8")

    queries = [
        str(statement)
        for statement in sqlparse.parse(sql_content)
        if statement.get_type() == "SELECT"
    ]

    report_names = [
        "financial_summary",
        "ticket_rankings",
        "attendance",
        "staff_checkins"
    ]

    if len(queries) != len(report_names):
        raise ValueError("Expected four analytics queries")

    results = {}

    with connection.cursor() as cursor:
        for name, query in zip(report_names, queries):
            cursor.execute(query)

            columns = [
                column[0]
                for column in cursor.description
            ]

            results[name] = [
                dict(zip(columns, row))
                for row in cursor.fetchall()
            ]

    return results



def get_section_sales():
    query = """
        SELECT
            e.eventId,
            e.title AS event_name,
            COALESCE(sec.name, 'Unassigned') AS section_name,
            sec.capacity,

            COALESCE(SUM(CASE
                WHEN o.status = 'PAID'
                AND p.status = 'SUCCESS'
                THEN oi.quantity
                ELSE 0
            END), 0) AS tickets_sold

        FROM Event e
        JOIN TicketType tt
            ON e.eventId = tt.eventId

        LEFT JOIN Section sec
            ON tt.sectionId = sec.sectionId

        LEFT JOIN OrderItem oi
            ON tt.typeId = oi.typeId

        LEFT JOIN `Order` o
            ON oi.orderId = o.orderId

        LEFT JOIN Payment p
            ON o.orderId = p.orderId

        GROUP BY e.eventId, e.title,
                 sec.sectionId, sec.name, sec.capacity

        ORDER BY e.eventId, sec.sectionId
    """

    with connection.cursor() as cursor:
        cursor.execute(query)

        columns = [
            column[0] for column in cursor.description
        ]

        return [
            dict(zip(columns, row))
            for row in cursor.fetchall()
        ]



@role_required([ORGANIZER])
def dashboard(request):
    context = get_analytics()
    context["section_sales"] = get_section_sales()

    # An organizer only sees their own organization's analytics.
    selected_organizer = request.session["accountId"]

    with connection.cursor() as cursor:
        cursor.execute("""
            SELECT organizerId, organizationName
            FROM Organizer
            ORDER BY organizationName
        """)

        context["organizers"] = [
            {"id": row[0], "name": row[1]}
            for row in cursor.fetchall()
        ]

    context["organizers"] = [o for o in context["organizers"] if o["id"] == selected_organizer]
    context["own_only"] = True
    context["selected_organizer"] = selected_organizer

    if selected_organizer:
        with connection.cursor() as cursor:
            cursor.execute("""
                SELECT eventId
                FROM Event
                WHERE organizerId = %s
            """, [selected_organizer])

            event_ids = {
                row[0] for row in cursor.fetchall()
            }

        reports = [
            "financial_summary",
            "ticket_rankings",
            "attendance",
            "section_sales"
        ]

        for report in reports:
            context[report] = [
                row for row in context[report]
                if row["eventId"] in event_ids
            ]

        with connection.cursor() as cursor:
            cursor.execute("""
                SELECT
                    s.staffId,
                    a.fullName AS staff_name,
                    s.role,
                    COUNT(CASE
                        WHEN e.organizerId = %s
                        THEN c.checkinId
                    END) AS total_checkins

                FROM Staff s
                JOIN Account a
                    ON s.staffId = a.accountId
                LEFT JOIN CheckIn c
                    ON s.staffId = c.staffId
                LEFT JOIN Ticket t
                    ON c.ticketId = t.ticketId
                LEFT JOIN OrderItem oi
                    ON t.orderItemId = oi.itemId
                LEFT JOIN TicketType tt
                    ON oi.typeId = tt.typeId
                LEFT JOIN Event e
                    ON tt.eventId = e.eventId

                WHERE s.organizerId = %s

                GROUP BY s.staffId, a.fullName, s.role
                ORDER BY total_checkins DESC, s.staffId
            """, [selected_organizer, selected_organizer])

            columns = [
                column[0] for column in cursor.description
            ]

            context["staff_checkins"] = [
                dict(zip(columns, row))
                for row in cursor.fetchall()
            ]



    context["total_revenue"] = sum(
        row["paid_revenue"] for row in context["financial_summary"]
    )

    context["total_tickets"] = sum(
        row["tickets_sold"] for row in context["financial_summary"]
    )

    context["total_events"] = len(context["financial_summary"])

    context["total_checkins"] = sum(
        row["checked_in"] for row in context["attendance"]
    )
    max_revenue = max(
        (row["paid_revenue"] for row in context["financial_summary"]),
        default=0
    )

    for row in context["financial_summary"]:
        if max_revenue > 0:
            row["bar_width"] = round(
                row["paid_revenue"] / max_revenue * 100, 2
            )
        else:
            row["bar_width"] = 0
    return render(request, "core/dashboard.html", context)

