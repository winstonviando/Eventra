-- ============================================================================
-- MEMBER 2 QUERIES (MySQL 8.0)
-- "Active" orders hold ticket quota: status PENDING or PAID (CANCELLED/EXPIRED release it).
-- Table names are case-sensitive on Linux MySQL: use them exactly as in 01_schema.sql.
-- `Order` is a reserved word, so it must always be written with backticks.
-- ============================================================================

-- ---------------------------------------------------------------------
-- Q5: Browse published, upcoming events with remaining ticket quota
-- ---------------------------------------------------------------------
SELECT e.eventId,
       e.title,
       c.name                         AS category,
       v.name                         AS venue,
       v.city,
       e.startDate,
       tt.name                        AS ticketType,
       tt.price,
       tt.quota,
       COALESCE(s.sold, 0)            AS sold,
       tt.quota - COALESCE(s.sold, 0) AS remaining
FROM Event e
JOIN Category   c  ON c.categoryId = e.categoryId
LEFT JOIN Venue v  ON v.venueId    = e.venueId
JOIN TicketType tt ON tt.eventId   = e.eventId
LEFT JOIN (
    SELECT oi.typeId, SUM(oi.quantity) AS sold
    FROM OrderItem oi
    JOIN `Order` o ON o.orderId = oi.orderId
    WHERE o.status IN ('PENDING', 'PAID')
    GROUP BY oi.typeId
) s ON s.typeId = tt.typeId
WHERE e.status = 'PUBLISHED'
  AND e.startDate >= CURRENT_TIMESTAMP
ORDER BY e.startDate, e.eventId, tt.price DESC;

-- ---------------------------------------------------------------------
-- Q6: Section capacity vs tickets sold, per event and section
-- ---------------------------------------------------------------------
SELECT e.eventId,
       e.title,
       sec.name                     AS section,
       sec.capacity,
       COALESCE(SUM(CASE WHEN o.status IN ('PENDING','PAID') THEN oi.quantity ELSE 0 END), 0) AS ticketsSold,
       sec.capacity - COALESCE(SUM(CASE WHEN o.status IN ('PENDING','PAID') THEN oi.quantity ELSE 0 END), 0) AS seatsLeft,
       ROUND(100.0 * COALESCE(SUM(CASE WHEN o.status IN ('PENDING','PAID') THEN oi.quantity ELSE 0 END), 0)
             / sec.capacity, 1)     AS occupancyPct
FROM Event e
JOIN TicketType tt  ON tt.eventId    = e.eventId
JOIN Section    sec ON sec.sectionId = tt.sectionId
LEFT JOIN OrderItem oi ON oi.typeId  = tt.typeId
LEFT JOIN `Order`   o  ON o.orderId  = oi.orderId
GROUP BY e.eventId, e.title, sec.sectionId, sec.name, sec.capacity
ORDER BY e.eventId, sec.sectionId;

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
