-- ============================================================================
-- MEMBER 2 QUERIES (MySQL 8.0)
-- "Active" orders hold ticket quota: status PENDING or PAID (CANCELLED/EXPIRED release it).
-- Table names are case-sensitive on Linux MySQL: use them exactly as in 01_schema.sql.
-- Q5/Q6 read from views (03_views.sql). Rules on Event/TicketType inserts (venue/section
-- match, sales end before the event, quota) are enforced by triggers (04_triggers.sql).
-- `Order` is a reserved word, so it must always be written with backticks.
-- ============================================================================

-- ---------------------------------------------------------------------
-- Q5: Browse published, upcoming events with remaining ticket quota
--     (the quota maths lives in the view vw_ticket_availability, 03_views.sql)
-- ---------------------------------------------------------------------
SELECT event_id     AS eventId,
       title,
       category,
       venue,
       city,
       start_date   AS startDate,
       type_name    AS ticketType,
       price,
       quota,
       sold,
       remaining
FROM vw_ticket_availability
WHERE event_status = 'PUBLISHED'
  AND start_date >= CURRENT_TIMESTAMP
ORDER BY start_date, event_id, price DESC;

-- ---------------------------------------------------------------------
-- Q6: Section capacity vs tickets sold, per event and section
--     (view vw_section_occupancy, 03_views.sql)
-- ---------------------------------------------------------------------
SELECT eventId, title, section, capacity, ticketsSold, seatsLeft, occupancyPct
FROM vw_section_occupancy
ORDER BY eventId, sectionId;

-- ---------------------------------------------------------------------
-- Q7: DELETE expired unpaid orders (PENDING for more than 30 minutes)
--     ON DELETE CASCADE also removes their OrderItem rows, which frees the quota.
-- ---------------------------------------------------------------------
-- Preview what will be removed:
SELECT orderId, customerId, orderDate, totalAmount
FROM `Order`
WHERE status = 'PENDING'
  AND orderDate < NOW() - INTERVAL 30 MINUTE;

-- Delete them (MySQL has no RETURNING; run the preview above first if you want the list).
START TRANSACTION;
DELETE o
FROM `Order` o
WHERE o.status = 'PENDING'
  AND o.orderDate < NOW() - INTERVAL 30 MINUTE
  AND NOT EXISTS (SELECT 1 FROM Payment p WHERE p.orderId = o.orderId AND p.status = 'SUCCESS');
COMMIT;
