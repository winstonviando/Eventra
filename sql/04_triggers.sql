-- ============================================================================
-- Eventra - TRIGGERS (MySQL 8.0)
-- File: 04_triggers.sql   (run after 03_views.sql; init_db.py does this for you)
--
-- The business rules now live in the database, so they hold no matter who writes
-- the data (Django pages, stored procedures, MySQL Workbench, ...):
--
--   Event       BEFORE INSERT  new DRAFT/PUBLISHED events cannot start in the past
--   TicketType  BEFORE INSERT  section must belong to the event's venue,
--               BEFORE UPDATE  sales cannot end after the event, quota >= tickets held
--   OrderItem   BEFORE INSERT  order must be PENDING, event PUBLISHED, sales window open,
--                              max per customer, tier quota and section capacity (FCFS)
--               BEFORE UPDATE  order lines cannot be changed after they are created
--               AFTER  INS/DEL keeps Order.totalAmount = SUM(quantity * unitPrice)
--   `Order`     BEFORE UPDATE  allowed status changes (PENDING -> PAID needs a SUCCESS
--                              payment; CANCELLED/EXPIRED are final; no cancel after check-in)
--               AFTER  UPDATE  PENDING -> PAID     : issue one Ticket per purchased unit
--                              -> CANCELLED/EXPIRED: cancel tickets, refund / fail payment
--   Payment     BEFORE INS/UPD paidAt is filled/cleared from the status, SUCCESS amount must
--                              equal the order total, only SUCCESS payments can be REFUNDED
--   Ticket      BEFORE UPDATE  USED and CANCELLED tickets cannot change status again
--   CheckIn     BEFORE INSERT  single-use gate validation (ticket, event, staff organizer)
--               AFTER  INSERT  marks the ticket USED
--
-- Seed data (02_seed*.sql) is loaded BEFORE this file, so historic sample rows
-- (past sale windows, etc.) are not rejected.
-- Error messages use SQLSTATE 45000; the Django pages show MESSAGE_TEXT to the user.
-- ============================================================================

DROP TRIGGER IF EXISTS trg_event_before_insert;
DROP TRIGGER IF EXISTS trg_ticket_type_before_insert;
DROP TRIGGER IF EXISTS trg_ticket_type_before_update;
DROP TRIGGER IF EXISTS trg_order_item_before_insert;
DROP TRIGGER IF EXISTS trg_order_item_after_insert;
DROP TRIGGER IF EXISTS trg_order_item_after_update;
DROP TRIGGER IF EXISTS trg_order_item_before_update;
DROP TRIGGER IF EXISTS trg_order_item_after_delete;
DROP TRIGGER IF EXISTS trg_order_before_update;
DROP TRIGGER IF EXISTS trg_order_after_update;
DROP TRIGGER IF EXISTS trg_payment_before_insert;
DROP TRIGGER IF EXISTS trg_payment_before_update;
DROP TRIGGER IF EXISTS trg_ticket_before_update;
DROP TRIGGER IF EXISTS trg_checkin_before_insert;
DROP TRIGGER IF EXISTS trg_checkin_after_insert;
DROP PROCEDURE IF EXISTS sp_validate_ticket_type;
DROP PROCEDURE IF EXISTS sp_refresh_order_total;
DROP FUNCTION  IF EXISTS fn_make_id;

DELIMITER $$

-- ----------------------------------------------------------------------------
-- Helper: builds prefixed IDs  (ORD + 7 -> ORD007, TKT + 1234 -> TKT1234)
-- Used by the ticket-issuing trigger and by the procedures in queries_member1.sql.
-- ----------------------------------------------------------------------------
CREATE FUNCTION fn_make_id(p_prefix VARCHAR(5), p_n BIGINT)
RETURNS VARCHAR(16)
DETERMINISTIC
BEGIN
    RETURN CONCAT(p_prefix, IF(p_n < 1000, LPAD(p_n, 3, '0'), CAST(p_n AS CHAR)));
END$$

-- ----------------------------------------------------------------------------
-- Helper procedures (called only from triggers)
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_validate_ticket_type(
    IN p_eventId   VARCHAR(16),
    IN p_sectionId VARCHAR(16),
    IN p_saleEnd   DATETIME
)
BEGIN
    DECLARE v_eventVenue   VARCHAR(16);
    DECLARE v_eventEnd     DATETIME;
    DECLARE v_sectionVenue VARCHAR(16);

    SELECT venueId, endDate INTO v_eventVenue, v_eventEnd
      FROM Event WHERE eventId = p_eventId;

    IF p_sectionId IS NOT NULL THEN
        SELECT venueId INTO v_sectionVenue FROM Section WHERE sectionId = p_sectionId;
        IF v_eventVenue IS NULL OR NOT (v_sectionVenue <=> v_eventVenue) THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'That section does not belong to the venue of this event';
        END IF;
    END IF;

    IF v_eventEnd IS NOT NULL AND p_saleEnd > v_eventEnd THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket sales cannot end after the event ends';
    END IF;
END$$

CREATE PROCEDURE sp_refresh_order_total(IN p_orderId VARCHAR(16))
BEGIN
    UPDATE `Order`
       SET totalAmount = (SELECT COALESCE(SUM(quantity * unitPrice), 0)
                            FROM OrderItem WHERE orderId = p_orderId)
     WHERE orderId = p_orderId;
END$$

-- ----------------------------------------------------------------------------
-- Event
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_event_before_insert
BEFORE INSERT ON Event
FOR EACH ROW
BEGIN
    IF NEW.status IN ('DRAFT', 'PUBLISHED') AND NEW.startDate < NOW() THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The event cannot start in the past';
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- TicketType
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_ticket_type_before_insert
BEFORE INSERT ON TicketType
FOR EACH ROW
BEGIN
    CALL sp_validate_ticket_type(NEW.eventId, NEW.sectionId, NEW.saleEnd);
END$$

CREATE TRIGGER trg_ticket_type_before_update
BEFORE UPDATE ON TicketType
FOR EACH ROW
BEGIN
    DECLARE v_held INT DEFAULT 0;

    CALL sp_validate_ticket_type(NEW.eventId, NEW.sectionId, NEW.saleEnd);

    IF NEW.quota < OLD.quota THEN
        SELECT COALESCE(SUM(oi.quantity), 0) INTO v_held
          FROM OrderItem oi
          JOIN `Order` o ON o.orderId = oi.orderId
         WHERE oi.typeId = OLD.typeId AND o.status IN ('PENDING', 'PAID');
        IF NEW.quota < v_held THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Quota cannot be lower than the tickets already ordered';
        END IF;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- OrderItem: first-come-first-served quota check
-- The TicketType row (and its Section row) is locked FOR UPDATE, so concurrent buyers
-- of the same tier/section queue up and the counts below are always current.
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_order_item_before_insert
BEFORE INSERT ON OrderItem
FOR EACH ROW
BEGIN
    DECLARE v_orderStatus VARCHAR(20);
    DECLARE v_customerId  VARCHAR(16);
    DECLARE v_eventId     VARCHAR(16);
    DECLARE v_sectionId   VARCHAR(16);
    DECLARE v_price       DECIMAL(12,2);
    DECLARE v_quota       INT;
    DECLARE v_maxPerUser  INT;
    DECLARE v_saleStart   DATETIME;
    DECLARE v_saleEnd     DATETIME;
    DECLARE v_evStatus    VARCHAR(20);
    DECLARE v_secCap      INT DEFAULT NULL;
    DECLARE v_tierHeld    INT DEFAULT 0;
    DECLARE v_secHeld     INT DEFAULT 0;
    DECLARE v_userHeld    INT DEFAULT 0;

    IF NEW.quantity IS NULL OR NEW.quantity < 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Quantity must be at least 1';
    END IF;

    SELECT status, customerId INTO v_orderStatus, v_customerId
      FROM `Order` WHERE orderId = NEW.orderId;
    IF v_orderStatus IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found';
    END IF;
    IF v_orderStatus <> 'PENDING' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Items can only be added to a PENDING order';
    END IF;

    SELECT tt.eventId, tt.sectionId, tt.price, tt.quota, tt.maxPerUser,
           tt.saleStart, tt.saleEnd, e.status
      INTO v_eventId, v_sectionId, v_price, v_quota, v_maxPerUser,
           v_saleStart, v_saleEnd, v_evStatus
      FROM TicketType tt
      JOIN Event e ON e.eventId = tt.eventId
     WHERE tt.typeId = NEW.typeId
       FOR UPDATE OF tt;
    IF v_eventId IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket type not found';
    END IF;

    IF v_sectionId IS NOT NULL THEN
        SELECT capacity INTO v_secCap FROM Section WHERE sectionId = v_sectionId FOR UPDATE;
    END IF;

    IF v_evStatus <> 'PUBLISHED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Event is not open for ticket sales';
    END IF;
    IF NOW() < v_saleStart THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket sales have not started yet';
    END IF;
    IF NOW() > v_saleEnd THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket sales have ended';
    END IF;

    -- The price is always taken from the ticket type at the moment of ordering
    SET NEW.unitPrice = v_price;

    SELECT COALESCE(SUM(oi.quantity), 0) INTO v_tierHeld
      FROM OrderItem oi
      JOIN `Order` o ON o.orderId = oi.orderId
     WHERE oi.typeId = NEW.typeId AND o.status IN ('PENDING', 'PAID');

    IF v_sectionId IS NOT NULL THEN
        SELECT COALESCE(SUM(oi.quantity), 0) INTO v_secHeld
          FROM TicketType t2
          JOIN OrderItem oi ON oi.typeId = t2.typeId
          JOIN `Order` o    ON o.orderId = oi.orderId
         WHERE t2.eventId = v_eventId
           AND t2.sectionId = v_sectionId
           AND o.status IN ('PENDING', 'PAID');
    END IF;

    SELECT COALESCE(SUM(oi.quantity), 0) INTO v_userHeld
      FROM OrderItem oi
      JOIN `Order` o ON o.orderId = oi.orderId
     WHERE oi.typeId = NEW.typeId
       AND o.customerId = v_customerId
       AND o.status IN ('PENDING', 'PAID');

    IF v_userHeld + NEW.quantity > v_maxPerUser THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Exceeds the maximum tickets allowed per customer';
    END IF;
    IF NEW.quantity > v_quota - v_tierHeld THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Not enough tickets left for this ticket type';
    END IF;
    IF v_sectionId IS NOT NULL AND NEW.quantity > v_secCap - v_secHeld THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Not enough capacity left in this section';
    END IF;
END$$

-- OrderItem -> Order.totalAmount stays in sync
-- (ON DELETE CASCADE from `Order` does not fire triggers, so deleting an order is safe.)
CREATE TRIGGER trg_order_item_after_insert
AFTER INSERT ON OrderItem
FOR EACH ROW
BEGIN
    CALL sp_refresh_order_total(NEW.orderId);
END$$

-- Order lines are fixed once created (the quota was checked for exactly this line):
-- to change a booking, cancel the order and create a new one.
CREATE TRIGGER trg_order_item_before_update
BEFORE UPDATE ON OrderItem
FOR EACH ROW
BEGIN
    IF NOT (NEW.orderId <=> OLD.orderId) OR NOT (NEW.typeId <=> OLD.typeId)
       OR NOT (NEW.quantity <=> OLD.quantity) OR NOT (NEW.unitPrice <=> OLD.unitPrice) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Order items cannot be changed; cancel the order and create a new one';
    END IF;
END$$

CREATE TRIGGER trg_order_item_after_delete
AFTER DELETE ON OrderItem
FOR EACH ROW
BEGIN
    CALL sp_refresh_order_total(OLD.orderId);
END$$

-- ----------------------------------------------------------------------------
-- `Order`: status rules
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_order_before_update
BEFORE UPDATE ON `Order`
FOR EACH ROW
BEGIN
    DECLARE v_paid  INT DEFAULT 0;
    DECLARE v_items INT DEFAULT 0;
    DECLARE v_used  INT DEFAULT 0;

    IF NOT (NEW.status <=> OLD.status) THEN

        IF NEW.status = 'PAID' AND OLD.status <> 'PENDING' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only PENDING orders can be paid';
        END IF;

        IF OLD.status IN ('CANCELLED', 'EXPIRED') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order is already cancelled or expired';
        END IF;

        IF OLD.status = 'PAID' AND NEW.status IN ('PENDING', 'EXPIRED') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A paid order can only be cancelled';
        END IF;

        IF NEW.status = 'PAID' THEN
            SELECT COUNT(*) INTO v_items FROM OrderItem WHERE orderId = NEW.orderId;
            IF v_items = 0 THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order has no items';
            END IF;
            SELECT COUNT(*) INTO v_paid
              FROM Payment WHERE orderId = NEW.orderId AND status = 'SUCCESS';
            IF v_paid = 0 THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order has no successful payment';
            END IF;
        END IF;

        IF OLD.status = 'PAID' AND NEW.status = 'CANCELLED' THEN
            SELECT COUNT(*) INTO v_used
              FROM Ticket t
              JOIN OrderItem oi ON oi.itemId = t.orderItemId
             WHERE oi.orderId = NEW.orderId AND t.status = 'USED';
            IF v_used > 0 THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Cannot cancel: some tickets are already checked in';
            END IF;
        END IF;
    END IF;
END$$

-- `Order`: what happens after a status change
CREATE TRIGGER trg_order_after_update
AFTER UPDATE ON `Order`
FOR EACH ROW
BEGIN
    DECLARE v_attendee VARCHAR(100);
    DECLARE v_tktBase  BIGINT;
    DECLARE v_maxQty   INT;

    IF OLD.status = 'PENDING' AND NEW.status = 'PAID' THEN
        -- Issue one ticket per purchased unit, e.g. EVT001-3F9A1C2B
        -- (callers hold the 'eventra_id_lock' named lock while paying, so IDs cannot clash;
        --  the random part of the code is guarded by UNIQUE ticketCode)
        SELECT fullName INTO v_attendee FROM Account WHERE accountId = NEW.customerId;
        SELECT MAX(quantity) INTO v_maxQty FROM OrderItem WHERE orderId = NEW.orderId;
        SELECT COALESCE(MAX(CAST(SUBSTRING(ticketId, 4) AS UNSIGNED)), 0) INTO v_tktBase FROM Ticket;

        INSERT INTO Ticket (ticketId, orderItemId, ticketCode, attendeeName, status)
        WITH RECURSIVE seq (n) AS (
            SELECT 1
            UNION ALL
            SELECT n + 1 FROM seq WHERE n < v_maxQty
        )
        SELECT fn_make_id('TKT', v_tktBase + ROW_NUMBER() OVER (ORDER BY oi.itemId, seq.n)),
               oi.itemId,
               CONCAT(tt.eventId, '-', UPPER(LPAD(HEX(FLOOR(RAND() * 4294967296)), 8, '0'))),
               v_attendee,
               'VALID'
          FROM OrderItem oi
          JOIN TicketType tt ON tt.typeId = oi.typeId
          JOIN seq ON seq.n <= oi.quantity
         WHERE oi.orderId = NEW.orderId;
    END IF;

    IF OLD.status IN ('PENDING', 'PAID') AND NEW.status IN ('CANCELLED', 'EXPIRED') THEN
        -- Quota is released automatically: only PENDING/PAID orders hold quota.
        UPDATE Ticket t
          JOIN OrderItem oi ON oi.itemId = t.orderItemId
           SET t.status = 'CANCELLED'
         WHERE oi.orderId = NEW.orderId AND t.status = 'VALID';

        UPDATE Payment SET status = 'REFUNDED' WHERE orderId = NEW.orderId AND status = 'SUCCESS';
        UPDATE Payment SET status = 'FAILED'   WHERE orderId = NEW.orderId AND status = 'PENDING';
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- Payment
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_payment_before_insert
BEFORE INSERT ON Payment
FOR EACH ROW
BEGIN
    DECLARE v_total DECIMAL(12,2);

    IF NEW.status = 'SUCCESS' THEN
        SELECT totalAmount INTO v_total FROM `Order` WHERE orderId = NEW.orderId;
        IF NEW.amount <> v_total THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment amount must equal the order total';
        END IF;
        SET NEW.paidAt = COALESCE(NEW.paidAt, NOW());
    ELSEIF NEW.status IN ('PENDING', 'FAILED') THEN
        SET NEW.paidAt = NULL;
    END IF;
END$$

CREATE TRIGGER trg_payment_before_update
BEFORE UPDATE ON Payment
FOR EACH ROW
BEGIN
    DECLARE v_total DECIMAL(12,2);

    IF NEW.status = 'REFUNDED' AND OLD.status <> 'REFUNDED' AND OLD.status <> 'SUCCESS' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only successful payments can be refunded';
    END IF;
    IF OLD.status = 'REFUNDED' AND NEW.status <> 'REFUNDED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A refunded payment cannot change status';
    END IF;

    IF NEW.status = 'SUCCESS' THEN
        IF OLD.status <> 'SUCCESS' THEN
            SELECT totalAmount INTO v_total FROM `Order` WHERE orderId = NEW.orderId;
            IF NEW.amount <> v_total THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment amount must equal the order total';
            END IF;
            SET NEW.paidAt = COALESCE(NEW.paidAt, NOW());
        END IF;
    ELSEIF NEW.status IN ('PENDING', 'FAILED') THEN
        SET NEW.paidAt = NULL;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- Ticket
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_ticket_before_update
BEFORE UPDATE ON Ticket
FOR EACH ROW
BEGIN
    IF NOT (NEW.status <=> OLD.status) THEN
        IF OLD.status = 'USED' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket has already been checked in';
        END IF;
        IF OLD.status = 'CANCELLED' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket is cancelled';
        END IF;
    END IF;
END$$

-- ----------------------------------------------------------------------------
-- CheckIn: single-use gate validation
-- ----------------------------------------------------------------------------
CREATE TRIGGER trg_checkin_before_insert
BEFORE INSERT ON CheckIn
FOR EACH ROW
BEGIN
    DECLARE v_tStatus  VARCHAR(20);
    DECLARE v_evStatus VARCHAR(20);
    DECLARE v_eventOrg VARCHAR(16);
    DECLARE v_staffOrg VARCHAR(16);
    DECLARE v_orderSt  VARCHAR(20);

    -- Lock the ticket row so two gates scanning the same code cannot both succeed
    SELECT t.status, e.status, e.organizerId, o.status
      INTO v_tStatus, v_evStatus, v_eventOrg, v_orderSt
      FROM Ticket t
      JOIN OrderItem oi  ON oi.itemId  = t.orderItemId
      JOIN `Order` o     ON o.orderId  = oi.orderId
      JOIN TicketType tt ON tt.typeId  = oi.typeId
      JOIN Event e       ON e.eventId  = tt.eventId
     WHERE t.ticketId = NEW.ticketId
       FOR UPDATE OF t;

    IF v_tStatus IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket code not found';
    END IF;
    IF v_tStatus = 'USED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket has already been checked in';
    END IF;
    IF v_tStatus = 'CANCELLED' OR v_orderSt <> 'PAID' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket is cancelled';
    END IF;
    IF v_evStatus = 'CANCELLED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Event is cancelled';
    END IF;

    SELECT organizerId INTO v_staffOrg FROM Staff WHERE staffId = NEW.staffId;
    IF v_staffOrg IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Gate staff member not found';
    END IF;
    IF v_staffOrg <> v_eventOrg THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Staff does not work for this event organizer';
    END IF;

    SET NEW.checkInTime = COALESCE(NEW.checkInTime, NOW());
END$$

CREATE TRIGGER trg_checkin_after_insert
AFTER INSERT ON CheckIn
FOR EACH ROW
BEGIN
    UPDATE Ticket SET status = 'USED' WHERE ticketId = NEW.ticketId;
END$$

DELIMITER ;
