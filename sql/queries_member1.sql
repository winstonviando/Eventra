DROP FUNCTION  IF EXISTS fn_make_id;
DROP PROCEDURE IF EXISTS sp_create_order;
DROP PROCEDURE IF EXISTS sp_pay_order;
DROP PROCEDURE IF EXISTS sp_check_in;
DROP PROCEDURE IF EXISTS sp_cancel_order;

DELIMITER $$

-- ----------------------------------------------------------------------------
-- Helper: builds prefixed IDs the same way as the Django app  (ORD + 7 -> ORD007)
-- ----------------------------------------------------------------------------
CREATE FUNCTION fn_make_id(p_prefix VARCHAR(5), p_n BIGINT)
RETURNS VARCHAR(16)
DETERMINISTIC
BEGIN
    RETURN CONCAT(p_prefix, IF(p_n < 1000, LPAD(p_n, 3, '0'), CAST(p_n AS CHAR)));
END$$

-- ----------------------------------------------------------------------------
-- Q1: Order creation transaction with ticket quota and section capacity check
--     CALL sp_create_order('ACC103', 'TYP002', 2);
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_create_order(
    IN p_customerId VARCHAR(16),
    IN p_typeId     VARCHAR(16),
    IN p_qty        INT
)
BEGIN
    DECLARE v_found      TINYINT      DEFAULT 1;
    DECLARE v_haveIdLock TINYINT      DEFAULT 0;
    DECLARE v_lockOk     INT          DEFAULT 0;
    DECLARE v_dummy      VARCHAR(16);
    DECLARE v_eventId    VARCHAR(16);
    DECLARE v_sectionId  VARCHAR(16);
    DECLARE v_price      DECIMAL(12,2);
    DECLARE v_quota      INT;
    DECLARE v_maxPerUser INT;
    DECLARE v_saleStart  DATETIME;
    DECLARE v_saleEnd    DATETIME;
    DECLARE v_evStatus   VARCHAR(20);
    DECLARE v_secCap     INT          DEFAULT NULL;
    DECLARE v_tierSold   INT          DEFAULT 0;
    DECLARE v_secSold    INT          DEFAULT 0;
    DECLARE v_userHeld   INT          DEFAULT 0;
    DECLARE v_orderNo    BIGINT;
    DECLARE v_itemNo     BIGINT;
    DECLARE v_orderId    VARCHAR(16);
    DECLARE v_itemId     VARCHAR(16);

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_haveIdLock = 1 THEN DO RELEASE_LOCK('eventra_id_lock'); END IF;
        RESIGNAL;
    END;

    IF p_qty IS NULL OR p_qty < 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Quantity must be at least 1';
    END IF;

    -- READ COMMITTED: every read below sees the latest committed data once we hold the locks
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;

    SET v_found = 1;
    SELECT customerId INTO v_dummy FROM Customer WHERE customerId = p_customerId;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer not found';
    END IF;

    -- Lock the ticket type row: concurrent buyers of this tier now queue up (first come, first served)
    SET v_found = 1;
    SELECT tt.eventId, tt.sectionId, tt.price, tt.quota, tt.maxPerUser,
           tt.saleStart, tt.saleEnd, e.status
      INTO v_eventId, v_sectionId, v_price, v_quota, v_maxPerUser,
           v_saleStart, v_saleEnd, v_evStatus
      FROM TicketType tt
      JOIN Event e ON e.eventId = tt.eventId
     WHERE tt.typeId = p_typeId
       FOR UPDATE OF tt;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket type not found';
    END IF;

    -- Lock the section row too: buyers of different tiers in the same section also queue up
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

    -- Counts are read AFTER the locks are held
    SELECT COALESCE(SUM(oi.quantity), 0) INTO v_tierSold
      FROM OrderItem oi
      JOIN `Order` o ON o.orderId = oi.orderId
     WHERE oi.typeId = p_typeId AND o.status IN ('PENDING', 'PAID');

    IF v_sectionId IS NOT NULL THEN
        SELECT COALESCE(SUM(oi.quantity), 0) INTO v_secSold
          FROM TicketType t2
          JOIN OrderItem oi ON oi.typeId = t2.typeId
          JOIN `Order` o ON o.orderId = oi.orderId
         WHERE t2.eventId = v_eventId
           AND t2.sectionId = v_sectionId
           AND o.status IN ('PENDING', 'PAID');
    END IF;

    SELECT COALESCE(SUM(oi.quantity), 0) INTO v_userHeld
      FROM OrderItem oi
      JOIN `Order` o ON o.orderId = oi.orderId
     WHERE oi.typeId = p_typeId
       AND o.customerId = p_customerId
       AND o.status IN ('PENDING', 'PAID');

    IF v_userHeld + p_qty > v_maxPerUser THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Exceeds the maximum tickets allowed per customer';
    END IF;
    IF p_qty > v_quota - v_tierSold THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Not enough tickets left for this ticket type';
    END IF;
    IF v_sectionId IS NOT NULL AND p_qty > v_secCap - v_secSold THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Not enough capacity left in this section';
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
    VALUES (v_orderId, p_customerId, NOW(), v_price * p_qty, 'PENDING');

    INSERT INTO OrderItem (itemId, orderId, typeId, quantity, unitPrice)
    VALUES (v_itemId, v_orderId, p_typeId, p_qty, v_price);

    COMMIT;
    DO RELEASE_LOCK('eventra_id_lock');
    SET v_haveIdLock = 0;

    SELECT v_orderId                         AS orderId,
           v_itemId                          AS itemId,
           p_customerId                      AS customerId,
           p_typeId                          AS typeId,
           p_qty                             AS quantity,
           v_price                           AS unitPrice,
           v_price * p_qty                   AS totalAmount,
           'PENDING'                         AS status,
           v_quota - v_tierSold - p_qty      AS ticketsLeftInTier;
END$$

-- ----------------------------------------------------------------------------
-- Q2: Confirm payment and issue one unique Ticket per purchased unit
--     CALL sp_pay_order('ORD001', 'QRIS', NULL);   -- NULL = auto-generate a transaction ref
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_pay_order(
    IN p_orderId        VARCHAR(16),
    IN p_method         VARCHAR(50),
    IN p_transactionRef VARCHAR(100)
)
BEGIN
    DECLARE v_found      TINYINT      DEFAULT 1;
    DECLARE v_haveIdLock TINYINT      DEFAULT 0;
    DECLARE v_lockOk     INT          DEFAULT 0;
    DECLARE v_status     VARCHAR(20);
    DECLARE v_total      DECIMAL(12,2);
    DECLARE v_customerId VARCHAR(16);
    DECLARE v_attendee   VARCHAR(100);
    DECLARE v_payId      VARCHAR(16);
    DECLARE v_payNo      BIGINT;
    DECLARE v_tktBase    BIGINT;
    DECLARE v_maxQty     INT;
    DECLARE v_txnRef     VARCHAR(100);

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_haveIdLock = 1 THEN DO RELEASE_LOCK('eventra_id_lock'); END IF;
        RESIGNAL;
    END;

    IF p_method IS NULL OR TRIM(p_method) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Payment method is required';
    END IF;

    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;

    SET v_found = 1;
    SELECT status, totalAmount, customerId
      INTO v_status, v_total, v_customerId
      FROM `Order`
     WHERE orderId = p_orderId
       FOR UPDATE;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found';
    END IF;
    IF v_status <> 'PENDING' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only PENDING orders can be paid';
    END IF;

    SELECT fullName INTO v_attendee FROM Account WHERE accountId = v_customerId;
    SELECT MAX(quantity) INTO v_maxQty FROM OrderItem WHERE orderId = p_orderId;
    IF v_maxQty IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order has no items';
    END IF;

    SET v_txnRef = COALESCE(NULLIF(TRIM(p_transactionRef), ''),
                            CONCAT('TXN-', UPPER(LPAD(HEX(FLOOR(RAND() * 1099511627776)), 10, '0'))));

    SELECT GET_LOCK('eventra_id_lock', 10) INTO v_lockOk;
    IF v_lockOk <> 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'System busy, please try again';
    END IF;
    SET v_haveIdLock = 1;

    -- Payment: reuse a PENDING/FAILED payment row if one exists (UNIQUE orderId), else insert
    SET v_found = 1;
    SELECT paymentId INTO v_payId FROM Payment WHERE orderId = p_orderId FOR UPDATE;
    IF v_found = 1 THEN
        UPDATE Payment
           SET method = p_method, amount = v_total, status = 'SUCCESS',
               transactionRef = v_txnRef, paidAt = NOW()
         WHERE orderId = p_orderId;
    ELSE
        SELECT COALESCE(MAX(CAST(SUBSTRING(paymentId, 4) AS UNSIGNED)), 0) + 1 INTO v_payNo FROM Payment;
        SET v_payId = fn_make_id('PAY', v_payNo);
        INSERT INTO Payment (paymentId, orderId, method, amount, status, transactionRef, paidAt)
        VALUES (v_payId, p_orderId, p_method, v_total, 'SUCCESS', v_txnRef, NOW());
    END IF;

    UPDATE `Order` SET status = 'PAID' WHERE orderId = p_orderId;

    -- One ticket per purchased unit, e.g. EVT001-3F9A1C2B (random part guarded by UNIQUE ticketCode)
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
     WHERE oi.orderId = p_orderId;

    COMMIT;
    DO RELEASE_LOCK('eventra_id_lock');
    SET v_haveIdLock = 0;

    SELECT t.ticketId, t.ticketCode, t.attendeeName, t.status,
           p_orderId AS orderId, v_payId AS paymentId, v_total AS amountPaid
      FROM Ticket t
      JOIN OrderItem oi ON oi.itemId = t.orderItemId
     WHERE oi.orderId = p_orderId
     ORDER BY t.ticketId;
END$$

-- ----------------------------------------------------------------------------
-- Q3: Gate check-in  (INSERT into CheckIn and UPDATE Ticket status)
--     CALL sp_check_in('EVT001-3F9A1C2B', 'ACC004');   -- ticket code, gate staff ID
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_check_in(
    IN p_ticketCode VARCHAR(50),
    IN p_staffId    VARCHAR(16)
)
BEGIN
    DECLARE v_found      TINYINT      DEFAULT 1;
    DECLARE v_haveIdLock TINYINT      DEFAULT 0;
    DECLARE v_lockOk     INT          DEFAULT 0;
    DECLARE v_ticketId   VARCHAR(16);
    DECLARE v_tStatus    VARCHAR(20);
    DECLARE v_eventId    VARCHAR(16);
    DECLARE v_title      VARCHAR(200);
    DECLARE v_eventOrg   VARCHAR(16);
    DECLARE v_evStatus   VARCHAR(20);
    DECLARE v_attendee   VARCHAR(100);
    DECLARE v_staffOrg   VARCHAR(16);
    DECLARE v_no         BIGINT;
    DECLARE v_checkinId  VARCHAR(16);

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_haveIdLock = 1 THEN DO RELEASE_LOCK('eventra_id_lock'); END IF;
        RESIGNAL;
    END;

    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;

    -- Lock the ticket row so two gates scanning the same code cannot both succeed
    SET v_found = 1;
    SELECT t.ticketId, t.status, t.attendeeName, e.eventId, e.title, e.organizerId, e.status
      INTO v_ticketId, v_tStatus, v_attendee, v_eventId, v_title, v_eventOrg, v_evStatus
      FROM Ticket t
      JOIN OrderItem oi ON oi.itemId = t.orderItemId
      JOIN TicketType tt ON tt.typeId = oi.typeId
      JOIN Event e ON e.eventId = tt.eventId
     WHERE t.ticketCode = p_ticketCode
       FOR UPDATE OF t;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ticket code not found';
    END IF;
    IF v_tStatus = 'USED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rejected: ticket has already been checked in';
    END IF;
    IF v_tStatus = 'CANCELLED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rejected: ticket is cancelled';
    END IF;
    IF v_evStatus = 'CANCELLED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rejected: event is cancelled';
    END IF;

    SET v_found = 1;
    SELECT organizerId INTO v_staffOrg FROM Staff WHERE staffId = p_staffId;
    IF v_found = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Gate staff member not found';
    END IF;
    IF v_staffOrg <> v_eventOrg THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rejected: staff does not work for this event organizer';
    END IF;

    SELECT GET_LOCK('eventra_id_lock', 10) INTO v_lockOk;
    IF v_lockOk <> 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'System busy, please try again';
    END IF;
    SET v_haveIdLock = 1;

    SELECT COALESCE(MAX(CAST(SUBSTRING(checkinId, 4) AS UNSIGNED)), 0) + 1 INTO v_no FROM CheckIn;
    SET v_checkinId = fn_make_id('CHK', v_no);

    INSERT INTO CheckIn (checkinId, ticketId, staffId, checkInTime)
    VALUES (v_checkinId, v_ticketId, p_staffId, NOW());

    UPDATE Ticket SET status = 'USED' WHERE ticketId = v_ticketId;

    COMMIT;
    DO RELEASE_LOCK('eventra_id_lock');
    SET v_haveIdLock = 0;

    SELECT v_checkinId AS checkinId, p_ticketCode AS ticketCode, v_attendee AS attendeeName,
           v_title AS eventTitle, p_staffId AS staffId, NOW() AS checkInTime, 'ACCEPTED' AS result;
END$$

-- ----------------------------------------------------------------------------
-- Q4: Order cancellation and ticket quota release
--     CALL sp_cancel_order('ORD005');
--     PENDING order: becomes CANCELLED, its pending payment becomes FAILED.
--     PAID order   : refused if any ticket was already checked in; otherwise tickets become
--                    CANCELLED, the payment becomes REFUNDED and the order CANCELLED.
--     Quota is released automatically because only PENDING/PAID orders hold quota (Q5/Q6).
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_cancel_order(IN p_orderId VARCHAR(16))
BEGIN
    DECLARE v_found  TINYINT     DEFAULT 1;
    DECLARE v_status VARCHAR(20);
    DECLARE v_used   INT         DEFAULT 0;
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

    IF v_status = 'PAID' THEN
        SELECT COUNT(*) INTO v_used
          FROM Ticket t
          JOIN OrderItem oi ON oi.itemId = t.orderItemId
         WHERE oi.orderId = p_orderId AND t.status = 'USED'
           FOR UPDATE;
        IF v_used > 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot cancel: some tickets are already checked in';
        END IF;

        UPDATE Ticket t
          JOIN OrderItem oi ON oi.itemId = t.orderItemId
           SET t.status = 'CANCELLED'
         WHERE oi.orderId = p_orderId;
        UPDATE Payment SET status = 'REFUNDED' WHERE orderId = p_orderId AND status = 'SUCCESS';
    ELSE
        UPDATE Payment SET status = 'FAILED' WHERE orderId = p_orderId AND status = 'PENDING';
    END IF;

    UPDATE `Order` SET status = 'CANCELLED' WHERE orderId = p_orderId;

    SELECT COALESCE(SUM(quantity), 0) INTO v_qty FROM OrderItem WHERE orderId = p_orderId;

    COMMIT;

    SELECT p_orderId AS orderId, v_status AS previousStatus, 'CANCELLED' AS newStatus,
           v_qty AS ticketsReleased;
END$$

DELIMITER ;