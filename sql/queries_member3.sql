-- EVENTRA - Member 3 Queries

USE eventra;

-- Q8: Financial Summary per Event
SELECT
    e.eventId,
    e.title AS event_name,

    SUM(CASE
        WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
        THEN oi.quantity
        ELSE 0
    END) AS tickets_sold,

    COALESCE(SUM(oi.quantity * oi.unitPrice), 0)
        AS gross_sales,

    SUM(CASE
        WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
        THEN oi.quantity * oi.unitPrice
        ELSE 0
    END) AS paid_revenue

FROM Event e
LEFT JOIN TicketType tt ON e.eventId = tt.eventId
LEFT JOIN OrderItem oi ON tt.typeId = oi.typeId
LEFT JOIN `Order` o ON oi.orderId = o.orderId
LEFT JOIN Payment p ON o.orderId = p.orderId

GROUP BY e.eventId, e.title
ORDER BY e.eventId;

-- Q9: Best-Selling Ticket Types per Event
SELECT
    e.eventId,
    e.title AS event_name,
    tt.typeId,
    tt.name AS ticket_type,

    SUM(CASE
        WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
        THEN oi.quantity
        ELSE 0
    END) AS tickets_sold,

    DENSE_RANK() OVER (
        PARTITION BY e.eventId
        ORDER BY SUM(CASE
            WHEN o.status = 'PAID' AND p.status = 'SUCCESS'
            THEN oi.quantity
            ELSE 0
        END) DESC
    ) AS sales_rank

FROM Event e
JOIN TicketType tt ON e.eventId = tt.eventId
LEFT JOIN OrderItem oi ON tt.typeId = oi.typeId
LEFT JOIN `Order` o ON oi.orderId = o.orderId
LEFT JOIN Payment p ON o.orderId = p.orderId

GROUP BY e.eventId, e.title, tt.typeId, tt.name
ORDER BY e.eventId, sales_rank, tt.typeId;

-- Q10A: Attendance Rate per Event
SELECT
    e.eventId,
    e.title AS event_name,
    COUNT(t.ticketId) AS tickets_sold,
    COUNT(c.checkinId) AS checked_in,

    COUNT(t.ticketId) - COUNT(c.checkinId)
        AS not_checked_in,

    ROUND(
        COUNT(c.checkinId) * 100.0 /
        NULLIF(COUNT(t.ticketId), 0), 2
    ) AS attendance_rate

FROM Event e
LEFT JOIN TicketType tt ON e.eventId = tt.eventId
LEFT JOIN OrderItem oi ON tt.typeId = oi.typeId
LEFT JOIN `Order` o ON oi.orderId = o.orderId
LEFT JOIN Payment p ON o.orderId = p.orderId
LEFT JOIN Ticket t ON oi.itemId = t.orderItemId
    AND o.status = 'PAID'
    AND p.status = 'SUCCESS'
    AND t.status IN ('VALID', 'USED')
LEFT JOIN CheckIn c ON t.ticketId = c.ticketId

GROUP BY e.eventId, e.title
ORDER BY e.eventId;

-- Q10B: Check-ins per Staff Member
SELECT
    s.staffId,
    a.fullName AS staff_name,
    s.role,
    COUNT(c.checkinId) AS total_checkins

FROM Staff s
JOIN Account a ON s.staffId = a.accountId
LEFT JOIN CheckIn c ON s.staffId = c.staffId

GROUP BY s.staffId, a.fullName, s.role
ORDER BY total_checkins DESC, s.staffId;
