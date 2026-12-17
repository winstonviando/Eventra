-- ============================================================================
-- EVENTRA - Member 3 Queries (analytics dashboard)
-- The report logic is stored in the database as views (03_views.sql); the dashboard
-- page reads these views directly. Add  WHERE organizerId = 'ACC001'  to any query
-- below to see one organizer only.
-- ============================================================================

-- Q8: Financial Summary per Event          (view vw_event_financial_summary)
SELECT eventId, event_name, tickets_sold, gross_sales, paid_revenue
FROM vw_event_financial_summary
ORDER BY eventId;

-- Q9: Best-Selling Ticket Types per Event  (view vw_ticket_type_rankings)
SELECT eventId, event_name, typeId, ticket_type, tickets_sold, sales_rank
FROM vw_ticket_type_rankings
ORDER BY eventId, sales_rank, typeId;

-- Q10A: Attendance Rate per Event          (view vw_event_attendance)
SELECT eventId, event_name, tickets_sold, checked_in, not_checked_in, attendance_rate
FROM vw_event_attendance
ORDER BY eventId;

-- Q10B: Check-ins per Staff Member         (view vw_staff_checkins)
SELECT staffId, staff_name, role, total_checkins
FROM vw_staff_checkins
ORDER BY total_checkins DESC, staffId;

-- Dashboard: Paid Ticket Sales per Section (view vw_section_sales)
SELECT eventId, event_name, section_name, capacity, tickets_sold
FROM vw_section_sales
ORDER BY eventId, sectionId;
