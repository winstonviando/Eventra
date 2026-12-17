-- ============================================================================
-- MEMBER 1 - Stored procedures (MySQL 8.0)
-- File: queries_member1.sql   (run after 04_triggers.sql; init_db.py does this for you)
--
-- The procedures are the transaction entry points used by the Django pages. They lock
-- rows, generate IDs and write the data; the business rules themselves are enforced by
-- the triggers in 04_triggers.sql:
--   sp_create_order -> trg_order_item_before_insert  (quota / section / max per user / sales window)
--                      trg_order_item_after_insert   (Order.totalAmount)
--   sp_pay_order    -> trg_payment_before_*          (amount, paidAt)
--                      trg_order_before_update       (PENDING -> PAID needs a SUCCESS payment)
--                      trg_order_after_update        (issues the tickets)
--   sp_check_in     -> trg_checkin_before_insert     (single-use gate validation)
--                      trg_checkin_after_insert      (ticket becomes USED)
--   sp_cancel_order -> trg_order_before_update       (no cancel after check-in)
--                      trg_order_after_update        (cancel tickets, refund / fail payment)
-- fn_make_id (prefixed IDs) is defined in 04_triggers.sql.
-- Every procedure returns a "message" column with the text the page shows on success;
-- on failure it raises SQLSTATE 45000 and the page shows MESSAGE_TEXT.
-- ============================================================================

DROP PROCEDURE IF EXISTS sp_create_order;
DROP PROCEDURE IF EXISTS sp_pay_order;
DROP PROCEDURE IF EXISTS sp_check_in;
DROP PROCEDURE IF EXISTS sp_cancel_order;

DELIMITER $$

-- ----------------------------------------------------------------------------
-- Q1: Order creation transaction with ticket quota and section capacity check
--     CALL sp_create_order('ACC103', 'TYP002', '2');   -- quantity is the raw form text
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_create_order(
    IN p_customerId VARCHAR(255),
    IN p_typeId     VARCHAR(255),
    IN p_qtyText    VARCHAR(255)        -- raw form value, validated here
)
BEGIN
    DECLARE v_found      TINYINT      DEFAULT 1;
    DECLARE v_haveIdLock TINYINT      DEFAULT 0;
    DECLARE v_lockOk     INT          DEFAULT 0;
    DECLARE v_dummy      VARCHAR(16);
    DECLARE v_quota      INT;
    DECLARE v_price      DECIMAL(12,2);
    DECLARE v_tierHeld   INT          DEFAULT 0;
    DECLARE v_orderNo    BIGINT;
    DECLARE v_itemNo     BIGINT;
    DECLARE v_orderId    VARCHAR(16);
    DECLARE v_itemId     VARCHAR(16);
    DECLARE p_qty        INT;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_haveIdLock = 1 THEN DO RELEASE_LOCK('eventra_id_lock'); END IF;
        RESIGNAL;
    END;

    SET p_customerId = TRIM(p_customerId);
    SET p_typeId     = TRIM(p_typeId);
    IF COALESCE(p_customerId, '') = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Please log in as a customer.';
    END IF;
    IF COALESCE(p_typeId, '') = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Please choose a ticket type.';
    END IF;
    IF NOT (COALESCE(TRIM(p_qtyText), '') REGEXP '^[0-9]{1,6}$') OR CAST(TRIM(p_qtyText) AS UNSIGNED) < 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Quantity must be a whole number of at least 1.';
    END IF;
    SET p_qty = CAST(TRIM(p_qtyText) AS UNSIGNED);

    -- READ COMMITTED: every read sees the latest committed data once the locks are held
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;

    SET v_found = 1;
    SELECT customerId INTO v_dummy FROM Customer WHERE customerId = p_customerId;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer not found';
    END IF;

    SET v_found = 1;
    SELECT quota INTO v_quota FROM TicketType WHERE typeId = p_typeId;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket type not found';
    END IF;

    -- Generate IDs (one global named lock so two buyers can never get the same ID)
    SELECT GET_LOCK('eventra_id_lock', 10) INTO v_lockOk;
    IF v_lockOk <> 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'System busy, please try again';
    END IF;
    SET v_haveIdLock = 1;

    SELECT COALESCE(MAX(CAST(SUBSTRING(orderId, 4) AS UNSIGNED)), 0) + 1 INTO v_orderNo FROM `Order`;
    SELECT COALESCE(MAX(CAST(SUBSTRING(itemId, 4) AS UNSIGNED)), 0) + 1 INTO v_itemNo FROM OrderItem;
    SET v_orderId = fn_make_id('ORD', v_orderNo);
    SET v_itemId  = fn_make_id('ITM', v_itemNo);

    INSERT INTO `Order` (orderId, customerId, orderDate, totalAmount, status)
    VALUES (v_orderId, p_customerId, NOW(), 0, 'PENDING');

    -- trg_order_item_before_insert locks the tier/section rows, checks every rule and sets
    -- unitPrice; trg_order_item_after_insert fills in Order.totalAmount.
    INSERT INTO OrderItem (itemId, orderId, typeId, quantity, unitPrice)
    VALUES (v_itemId, v_orderId, p_typeId, p_qty, 0);

    SELECT unitPrice INTO v_price FROM OrderItem WHERE itemId = v_itemId;
    SELECT COALESCE(SUM(oi.quantity), 0) INTO v_tierHeld
      FROM OrderItem oi
      JOIN `Order` o ON o.orderId = oi.orderId
     WHERE oi.typeId = p_typeId AND o.status IN ('PENDING', 'PAID');

    COMMIT;
    DO RELEASE_LOCK('eventra_id_lock');
    SET v_haveIdLock = 0;

    SELECT CONCAT('Order ', v_orderId, ' created. Confirm payment to receive your tickets.') AS message,
           v_orderId             AS orderId,
           v_itemId              AS itemId,
           p_customerId          AS customerId,
           p_typeId              AS typeId,
           p_qty                 AS quantity,
           v_price               AS unitPrice,
           v_price * p_qty       AS totalAmount,
           'PENDING'             AS status,
           v_quota - v_tierHeld  AS ticketsLeftInTier;
END$$

-- ----------------------------------------------------------------------------
-- Q2: Confirm payment; trg_order_after_update issues one unique Ticket per unit
--     CALL sp_pay_order('ORD001', 'QRIS', NULL);   -- NULL = auto-generate a transaction ref
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_pay_order(
    IN p_orderId        VARCHAR(255),
    IN p_method         VARCHAR(255),
    IN p_transactionRef VARCHAR(100)
)
BEGIN
    DECLARE v_found      TINYINT      DEFAULT 1;
    DECLARE v_haveIdLock TINYINT      DEFAULT 0;
    DECLARE v_lockOk     INT          DEFAULT 0;
    DECLARE v_status     VARCHAR(20);
    DECLARE v_total      DECIMAL(12,2);
    DECLARE v_payId      VARCHAR(16);
    DECLARE v_payNo      BIGINT;
    DECLARE v_txnRef     VARCHAR(100);

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_haveIdLock = 1 THEN DO RELEASE_LOCK('eventra_id_lock'); END IF;
        RESIGNAL;
    END;

    SET p_method = TRIM(p_method);
    IF NOT EXISTS (SELECT 1 FROM vw_payment_methods WHERE method = p_method) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Please choose a payment method.';
    END IF;

    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;

    SET v_found = 1;
    SELECT status, totalAmount INTO v_status, v_total
      FROM `Order`
     WHERE orderId = p_orderId
       FOR UPDATE;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found';
    END IF;
    IF v_status <> 'PENDING' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only PENDING orders can be paid';
    END IF;

    SET v_txnRef = COALESCE(NULLIF(TRIM(p_transactionRef), ''),
                            CONCAT('TXN-', UPPER(LPAD(HEX(FLOOR(RAND() * 1099511627776)), 10, '0'))));

    -- The named lock also protects the ticket IDs generated by trg_order_after_update
    SELECT GET_LOCK('eventra_id_lock', 10) INTO v_lockOk;
    IF v_lockOk <> 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'System busy, please try again';
    END IF;
    SET v_haveIdLock = 1;

    -- Payment: reuse a PENDING/FAILED payment row if one exists (UNIQUE orderId), else insert.
    -- paidAt is filled in by the payment triggers.
    SET v_found = 1;
    SELECT paymentId INTO v_payId FROM Payment WHERE orderId = p_orderId FOR UPDATE;
    IF v_found = 1 THEN
        UPDATE Payment
           SET method = p_method, amount = v_total, status = 'SUCCESS',
               transactionRef = v_txnRef, paidAt = NULL
         WHERE orderId = p_orderId;
    ELSE
        SELECT COALESCE(MAX(CAST(SUBSTRING(paymentId, 4) AS UNSIGNED)), 0) + 1 INTO v_payNo FROM Payment;
        SET v_payId = fn_make_id('PAY', v_payNo);
        INSERT INTO Payment (paymentId, orderId, method, amount, status, transactionRef)
        VALUES (v_payId, p_orderId, p_method, v_total, 'SUCCESS', v_txnRef);
    END IF;

    -- trg_order_before_update checks the payment, trg_order_after_update issues the tickets
    UPDATE `Order` SET status = 'PAID' WHERE orderId = p_orderId;

    COMMIT;
    DO RELEASE_LOCK('eventra_id_lock');
    SET v_haveIdLock = 0;

    SELECT CONCAT('Payment confirmed. ', COUNT(*), ' ticket(s) issued.') AS message,
           p_orderId AS orderId, v_payId AS paymentId, v_total AS amountPaid
      FROM Ticket t
      JOIN OrderItem oi ON oi.itemId = t.orderItemId
     WHERE oi.orderId = p_orderId;

    SELECT t.ticketId, t.ticketCode, t.attendeeName, t.status
      FROM Ticket t
      JOIN OrderItem oi ON oi.itemId = t.orderItemId
     WHERE oi.orderId = p_orderId
     ORDER BY t.ticketId;
END$$

-- ----------------------------------------------------------------------------
-- Q3: Gate check-in  (INSERT into CheckIn; the triggers validate and mark the ticket USED)
--     CALL sp_check_in('EVT001-3F9A1C2B', 'ACC004');   -- ticket code, gate staff ID
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_check_in(
    IN p_ticketCode VARCHAR(255),
    IN p_staffId    VARCHAR(255)
)
BEGIN
    DECLARE v_found      TINYINT      DEFAULT 1;
    DECLARE v_haveIdLock TINYINT      DEFAULT 0;
    DECLARE v_lockOk     INT          DEFAULT 0;
    DECLARE v_ticketId   VARCHAR(16);
    DECLARE v_title      VARCHAR(200);
    DECLARE v_attendee   VARCHAR(100);
    DECLARE v_no         BIGINT;
    DECLARE v_checkinId  VARCHAR(16);
    DECLARE v_time       DATETIME;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_haveIdLock = 1 THEN DO RELEASE_LOCK('eventra_id_lock'); END IF;
        RESIGNAL;
    END;

    SET p_staffId    = TRIM(p_staffId);
    SET p_ticketCode = TRIM(p_ticketCode);
    IF COALESCE(p_staffId, '') = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Choose which gate staff member is scanning.';
    END IF;
    IF COALESCE(p_ticketCode, '') = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Enter or scan a ticket code.';
    END IF;

    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;

    SET v_found = 1;
    SELECT t.ticketId, t.attendeeName, e.title
      INTO v_ticketId, v_attendee, v_title
      FROM Ticket t
      JOIN OrderItem oi  ON oi.itemId = t.orderItemId
      JOIN TicketType tt ON tt.typeId = oi.typeId
      JOIN Event e       ON e.eventId = tt.eventId
     WHERE t.ticketCode = p_ticketCode
       FOR UPDATE OF t;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket code not found';
    END IF;

    SELECT GET_LOCK('eventra_id_lock', 10) INTO v_lockOk;
    IF v_lockOk <> 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'System busy, please try again';
    END IF;
    SET v_haveIdLock = 1;

    SELECT COALESCE(MAX(CAST(SUBSTRING(checkinId, 4) AS UNSIGNED)), 0) + 1 INTO v_no FROM CheckIn;
    SET v_checkinId = fn_make_id('CHK', v_no);
    SET v_time = NOW();

    -- trg_checkin_before_insert: used / cancelled ticket, cancelled event, wrong organizer
    -- trg_checkin_after_insert : Ticket.status = 'USED'
    INSERT INTO CheckIn (checkinId, ticketId, staffId, checkInTime)
    VALUES (v_checkinId, v_ticketId, p_staffId, v_time);

    COMMIT;
    DO RELEASE_LOCK('eventra_id_lock');
    SET v_haveIdLock = 0;

    SELECT CONCAT(v_attendee, ' is checked in for ', v_title, ' (ticket ', p_ticketCode,
                  ', check-in ', v_checkinId, ').') AS message,
           v_checkinId AS checkinId, p_ticketCode AS ticketCode, v_attendee AS attendeeName,
           v_title AS eventTitle, p_staffId AS staffId, v_time AS checkInTime, 'ACCEPTED' AS result;
END$$

-- ----------------------------------------------------------------------------
-- Q4: Order cancellation and ticket quota release
--     CALL sp_cancel_order('ORD005');
--     PENDING order: becomes CANCELLED, its pending payment becomes FAILED.
--     PAID order   : refused if any ticket was already checked in; otherwise tickets become
--                    CANCELLED, the payment becomes REFUNDED and the order CANCELLED.
--     (all of this is done by trg_order_before_update / trg_order_after_update)
--     Quota is released automatically because only PENDING/PAID orders hold quota.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_cancel_order(IN p_orderId VARCHAR(255))
BEGIN
    DECLARE v_found  TINYINT     DEFAULT 1;
    DECLARE v_status VARCHAR(20);
    DECLARE v_qty    INT         DEFAULT 0;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;

    SET v_found = 1;
    SELECT status INTO v_status FROM `Order` WHERE orderId = p_orderId FOR UPDATE;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found';
    END IF;
    IF v_status IN ('CANCELLED', 'EXPIRED') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order is already cancelled or expired';
    END IF;

    UPDATE `Order` SET status = 'CANCELLED' WHERE orderId = p_orderId;

    SELECT COALESCE(SUM(quantity), 0) INTO v_qty FROM OrderItem WHERE orderId = p_orderId;

    COMMIT;

    SELECT CONCAT('Order cancelled (', v_qty, ' ticket(s) released back to sale).') AS message,
           p_orderId AS orderId, v_status AS previousStatus, 'CANCELLED' AS newStatus,
           v_qty AS ticketsReleased;
END$$

DELIMITER ;
