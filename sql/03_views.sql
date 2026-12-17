-- ============================================================================
-- Eventra - VIEWS (MySQL 8.0)
-- File: 03_views.sql   (run after 01_schema.sql and the 02_seed*.sql files)
--
-- All report / catalog data that the Django pages show now lives in the database
-- as views. The Python code only does  SELECT ... FROM vw_xxx [WHERE organizerId = ?]
-- and never reads .sql files at runtime.
--
--   vw_ticket_availability      live quota per ticket type (Browse Events, Checkout)   Q5/Q6
--   vw_section_occupancy        section capacity vs held tickets                       Q6
--   vw_event_financial_summary  tickets sold, gross order value, paid revenue          Q8
--   vw_ticket_type_rankings     best-selling ticket types per event                    Q9
--   vw_event_attendance         check-in rate per event                                Q10A
--   vw_staff_checkins           check-ins per gate staff member                        Q10B
--   vw_section_sales            paid tickets per event section (dashboard)
--   vw_payment_methods          payment methods offered on the order page
--
-- Quota rule: orders with status PENDING or PAID hold quota; CANCELLED/EXPIRED free it.
-- "Sold / paid" in the reports: order PAID and payment SUCCESS.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Ticket availability (used by Browse Events and Checkout)
-- remaining = MIN(tier quota left, section capacity left), never below 0
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_ticket_availability AS
SELECT e.eventId       AS event_id,
       e.organizerId   AS organizer_id,
       e.categoryId    AS category_id,
       e.title,
       e.description,
       e.startDate     AS start_date,
       e.endDate       AS end_date,
       e.status        AS event_status,
       c.name          AS category,
       v.name          AS venue,
       v.city,
       tt.typeId       AS type_id,
       tt.name         AS type_name,
       tt.price,
       tt.quota,
       tt.maxPerUser   AS max_per_user,
       tt.saleStart    AS sale_start,
       tt.saleEnd      AS sale_end,
       sec.name        AS section,
       sec.capacity    AS section_capacity,
       CAST(COALESCE(ts.sold, 0) AS SIGNED) AS sold,
       CAST(COALESCE(ss.sold, 0) AS SIGNED) AS section_sold,
       CAST(GREATEST(
           LEAST(tt.quota - COALESCE(ts.sold, 0),
                 IF(sec.sectionId IS NULL, tt.quota - COALESCE(ts.sold, 0),
                    sec.capacity - COALESCE(ss.sold, 0))),
           0) AS SIGNED) AS remaining,
       (CURRENT_TIMESTAMP BETWEEN tt.saleStart AND tt.saleEnd) AS on_sale
FROM TicketType tt
JOIN Event e          ON e.eventId     = tt.eventId
JOIN Category c       ON c.categoryId  = e.categoryId
LEFT JOIN Venue v     ON v.venueId     = e.venueId
LEFT JOIN Section sec ON sec.sectionId = tt.sectionId
LEFT JOIN (
    SELECT oi.typeId, SUM(oi.quantity) AS sold
    FROM OrderItem oi
    JOIN `Order` o ON o.orderId = oi.orderId
    WHERE o.status IN ('PENDING', 'PAID')
    GROUP BY oi.typeId
) ts ON ts.typeId = tt.typeId
LEFT JOIN (
    SELECT t2.eventId, t2.sectionId, SUM(oi.quantity) AS sold
    FROM TicketType t2
    JOIN OrderItem oi ON oi.typeId = t2.typeId
    JOIN `Order` o    ON o.orderId = oi.orderId
    WHERE o.status IN ('PENDING', 'PAID') AND t2.sectionId IS NOT NULL
    GROUP BY t2.eventId, t2.sectionId
) ss ON ss.eventId = tt.eventId AND ss.sectionId = tt.sectionId;

-- ----------------------------------------------------------------------------
-- Q6: Section capacity vs held tickets (PENDING + PAID), per event and section
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_section_occupancy AS
SELECT e.eventId,
       e.organizerId,
       e.title,
       sec.sectionId,
       sec.name     AS section,
       sec.capacity,
       CAST(COALESCE(SUM(CASE WHEN o.status IN ('PENDING','PAID') THEN oi.quantity ELSE 0 END), 0) AS SIGNED)
                    AS ticketsSold,
       CAST(sec.capacity - COALESCE(SUM(CASE WHEN o.status IN ('PENDING','PAID') THEN oi.quantity ELSE 0 END), 0) AS SIGNED)
                    AS seatsLeft,
       ROUND(100.0 * COALESCE(SUM(CASE WHEN o.status IN ('PENDING','PAID') THEN oi.quantity ELSE 0 END), 0)
             / sec.capacity, 1) AS occupancyPct
FROM Event e
JOIN TicketType tt     ON tt.eventId    = e.eventId
JOIN Section    sec    ON sec.sectionId = tt.sectionId
LEFT JOIN OrderItem oi ON oi.typeId     = tt.typeId
LEFT JOIN `Order`   o  ON o.orderId     = oi.orderId
GROUP BY e.eventId, e.organizerId, e.title, sec.sectionId, sec.name, sec.capacity;

-- ----------------------------------------------------------------------------
-- Q8: Financial summary per event
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_event_financial_summary AS
SELECT e.eventId,
       e.organizerId,
       e.title AS event_name,
       CAST(COALESCE(SUM(CASE WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
                              THEN oi.quantity ELSE 0 END), 0) AS SIGNED) AS tickets_sold,
       COALESCE(SUM(oi.quantity * oi.unitPrice), 0)                       AS gross_sales,
       COALESCE(SUM(CASE WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
                         THEN oi.quantity * oi.unitPrice ELSE 0 END), 0)  AS paid_revenue
FROM Event e
LEFT JOIN TicketType tt ON e.eventId  = tt.eventId
LEFT JOIN OrderItem  oi ON tt.typeId  = oi.typeId
LEFT JOIN `Order`    o  ON oi.orderId = o.orderId
LEFT JOIN Payment    p  ON o.orderId  = p.orderId
GROUP BY e.eventId, e.organizerId, e.title;

-- ----------------------------------------------------------------------------
-- Q9: Best-selling ticket types per event
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_ticket_type_rankings AS
SELECT e.eventId,
       e.organizerId,
       e.title AS event_name,
       tt.typeId,
       tt.name AS ticket_type,
       CAST(COALESCE(SUM(CASE WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
                              THEN oi.quantity ELSE 0 END), 0) AS SIGNED) AS tickets_sold,
       DENSE_RANK() OVER (
           PARTITION BY e.eventId
           ORDER BY COALESCE(SUM(CASE WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
                                      THEN oi.quantity ELSE 0 END), 0) DESC
       ) AS sales_rank
FROM Event e
JOIN TicketType     tt ON e.eventId  = tt.eventId
LEFT JOIN OrderItem oi ON tt.typeId  = oi.typeId
LEFT JOIN `Order`   o  ON oi.orderId = o.orderId
LEFT JOIN Payment   p  ON o.orderId  = p.orderId
GROUP BY e.eventId, e.organizerId, e.title, tt.typeId, tt.name;

-- ----------------------------------------------------------------------------
-- Q10A: Attendance rate per event (paid, non-cancelled tickets only)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_event_attendance AS
SELECT e.eventId,
       e.organizerId,
       e.title AS event_name,
       COUNT(t.ticketId)                      AS tickets_sold,
       COUNT(c.checkinId)                     AS checked_in,
       COUNT(t.ticketId) - COUNT(c.checkinId) AS not_checked_in,
       ROUND(COUNT(c.checkinId) * 100.0 / NULLIF(COUNT(t.ticketId), 0), 2) AS attendance_rate
FROM Event e
LEFT JOIN TicketType tt ON e.eventId  = tt.eventId
LEFT JOIN OrderItem  oi ON tt.typeId  = oi.typeId
LEFT JOIN `Order`    o  ON oi.orderId = o.orderId
LEFT JOIN Payment    p  ON o.orderId  = p.orderId
LEFT JOIN Ticket     t  ON oi.itemId  = t.orderItemId
                       AND o.status = 'PAID'
                       AND p.status = 'SUCCESS'
                       AND t.status IN ('VALID', 'USED')
LEFT JOIN CheckIn    c  ON t.ticketId = c.ticketId
GROUP BY e.eventId, e.organizerId, e.title;

-- ----------------------------------------------------------------------------
-- Q10B: Check-ins per staff member. organizerId = the organizer the staff works for.
-- (trg_checkin_before_insert guarantees staff only check in tickets of their own organizer.)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_staff_checkins AS
SELECT s.staffId,
       s.organizerId,
       a.fullName         AS staff_name,
       s.role,
       COUNT(c.checkinId) AS total_checkins
FROM Staff s
JOIN Account a      ON s.staffId = a.accountId
LEFT JOIN CheckIn c ON s.staffId = c.staffId
GROUP BY s.staffId, s.organizerId, a.fullName, s.role;

-- ----------------------------------------------------------------------------
-- Dashboard: paid tickets per event section
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_section_sales AS
SELECT e.eventId,
       e.organizerId,
       e.title AS event_name,
       sec.sectionId,
       COALESCE(sec.name, 'Unassigned') AS section_name,
       sec.capacity,
       CAST(COALESCE(SUM(CASE WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
                              THEN oi.quantity ELSE 0 END), 0) AS SIGNED) AS tickets_sold
FROM Event e
JOIN TicketType       tt  ON e.eventId    = tt.eventId
LEFT JOIN Section     sec ON tt.sectionId = sec.sectionId
LEFT JOIN OrderItem   oi  ON tt.typeId    = oi.typeId
LEFT JOIN `Order`     o   ON oi.orderId   = o.orderId
LEFT JOIN Payment     p   ON o.orderId    = p.orderId
GROUP BY e.eventId, e.organizerId, e.title, sec.sectionId, sec.name, sec.capacity;

-- ----------------------------------------------------------------------------
-- Payment methods offered on the order page (also checked by sp_pay_order).
-- Same labels as the seed data, plus QRIS, so reports group payments under one name.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_payment_methods AS
SELECT 'Bank Transfer' AS method, 1 AS sortOrder
UNION ALL SELECT 'E-Wallet',    2
UNION ALL SELECT 'Credit Card', 3
UNION ALL SELECT 'QRIS',        4;
