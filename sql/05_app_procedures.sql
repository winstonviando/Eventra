-- ============================================================================
-- Eventra - PAGE PROCEDURES (MySQL 8.0)
-- File: 05_app_procedures.sql   (run after queries_member1.sql; init_db.py does this for you)
--
-- One procedure per page. All data processing happens here: parsing and validating the
-- raw form values, filtering, availability status, totals, and the messages shown to
-- the user. The Django views only pass the raw request values to CALL and render the
-- result sets they get back (no ORM, no business logic in Python).
--
--   sp_account_for_login(email)              Login: account lookup
--   sp_dashboard(organizerId)                Analytics dashboard          (Member 3)
--   sp_browse_events(category, from, to)     Browse Events                (Member 2)
--   sp_event_form_options(organizerId)       Create Event: dropdowns      (Member 2)
--   sp_create_event(organizerId, ...)        Create Event: validate+save  (Member 2)
--   sp_checkout_options(customerId)          Checkout: dropdowns          (Member 1)
--   sp_order_access(orderId, customerId)     Order page: OK / NOT_FOUND / DENIED
--   sp_order_detail(orderId)                 Order page                   (Member 1)
--   sp_order_action(orderId, customerId, ..) Order page: pay / cancel     (Member 1)
--   sp_gate_page(staffId)                    Gate check-in page           (Member 1)
--   sp_my_tickets(customerId)                My Tickets                   (Member 3)
-- The ID arguments are the logged-in account (from the session), never a form value.
-- sp_create_order / sp_pay_order / sp_cancel_order / sp_check_in are in queries_member1.sql.
-- ============================================================================

DROP PROCEDURE IF EXISTS sp_account_for_login;
DROP PROCEDURE IF EXISTS sp_order_access;
DROP PROCEDURE IF EXISTS sp_my_tickets;
DROP PROCEDURE IF EXISTS sp_dashboard;
DROP PROCEDURE IF EXISTS sp_browse_events;
DROP PROCEDURE IF EXISTS sp_event_form_options;
DROP PROCEDURE IF EXISTS sp_create_event;
DROP PROCEDURE IF EXISTS sp_checkout_options;
DROP PROCEDURE IF EXISTS sp_order_detail;
DROP PROCEDURE IF EXISTS sp_order_action;
DROP PROCEDURE IF EXISTS sp_gate_page;

DELIMITER $$

-- ----------------------------------------------------------------------------
-- Login: the account with this e-mail (0 or 1 row). The password itself is compared
-- in core/views_auth.py, because hashed passwords use Django's password hashers.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_account_for_login(IN p_email VARCHAR(255))
BEGIN
    SELECT accountId, fullName, passwordHash, accountType
      FROM Account
     WHERE email = TRIM(p_email) AND TRIM(p_email) <> '';
END$$

-- ----------------------------------------------------------------------------
-- Analytics dashboard for one organizer (the logged-in one).
-- p_organizerId = '' -> all organizers (not used by the page, handy in Workbench).
-- Result sets: organizers, totals, financial_summary, ticket_rankings,
--              attendance, staff_checkins, section_sales
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_dashboard(IN p_organizerId VARCHAR(255))
BEGIN
    DECLARE v_org VARCHAR(255) DEFAULT NULLIF(TRIM(p_organizerId), '');

    SELECT organizerId AS id, organizationName AS name
      FROM Organizer
     WHERE v_org IS NULL OR organizerId = v_org
     ORDER BY organizationName;

    SELECT COALESCE(SUM(f.paid_revenue), 0)                AS total_revenue,
           CAST(COALESCE(SUM(f.tickets_sold), 0) AS SIGNED) AS total_tickets,
           COUNT(*)                                        AS total_events,
           CAST(COALESCE(SUM(a.checked_in), 0) AS SIGNED)   AS total_checkins
      FROM vw_event_financial_summary f
      JOIN vw_event_attendance a ON a.eventId = f.eventId
     WHERE v_org IS NULL OR f.organizerId = v_org;

    -- bar_width: revenue relative to the best event in the current selection
    SELECT eventId, event_name, tickets_sold, gross_sales, paid_revenue,
           COALESCE(ROUND(paid_revenue * 100 / NULLIF(MAX(paid_revenue) OVER (), 0), 2), 0)
               AS bar_width
      FROM vw_event_financial_summary
     WHERE v_org IS NULL OR organizerId = v_org
     ORDER BY eventId;

    SELECT eventId, event_name, typeId, ticket_type, tickets_sold, sales_rank
      FROM vw_ticket_type_rankings
     WHERE v_org IS NULL OR organizerId = v_org
     ORDER BY eventId, sales_rank, typeId;

    SELECT eventId, event_name, tickets_sold, checked_in, not_checked_in, attendance_rate
      FROM vw_event_attendance
     WHERE v_org IS NULL OR organizerId = v_org
     ORDER BY eventId;

    SELECT staffId, staff_name, role, total_checkins
      FROM vw_staff_checkins
     WHERE v_org IS NULL OR organizerId = v_org
     ORDER BY total_checkins DESC, staffId;

    SELECT eventId, event_name, section_name, capacity, tickets_sold
      FROM vw_section_sales
     WHERE v_org IS NULL OR organizerId = v_org
     ORDER BY eventId, sectionId;
END$$

-- ----------------------------------------------------------------------------
-- Browse Events. Raw filter values from the URL ('' = no filter, dates as YYYY-MM-DD).
-- Without a date filter only events that have not ended yet are shown.
-- Result sets: categories, tickets (one row per ticket type, ordered by event)
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_browse_events(
    IN p_category VARCHAR(255),
    IN p_dateFrom VARCHAR(255),
    IN p_dateTo   VARCHAR(255)
)
BEGIN
    DECLARE v_category VARCHAR(255) DEFAULT NULLIF(TRIM(p_category), '');
    DECLARE v_from     DATETIME     DEFAULT NULL;
    DECLARE v_to       DATETIME     DEFAULT NULL;
    DECLARE c_lowStock INT          DEFAULT 10;   -- "Almost sold out" at or below this

    IF TRIM(p_dateFrom) REGEXP '^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}$' THEN
        SET v_from = STR_TO_DATE(TRIM(p_dateFrom), '%Y-%m-%d');
    END IF;
    IF TRIM(p_dateTo) REGEXP '^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}$' THEN
        SET v_to = STR_TO_DATE(TRIM(p_dateTo), '%Y-%m-%d') + INTERVAL 1 DAY;
    END IF;

    SELECT categoryId AS id, name FROM Category ORDER BY name;

    SELECT event_id, title, description, start_date, end_date, category, venue, city,
           type_id, type_name, section, price, quota, remaining,
           CASE WHEN remaining = 0          THEN 'SOLD_OUT'
                WHEN remaining <= c_lowStock THEN 'LOW'
                ELSE 'AVAILABLE' END AS availability
      FROM vw_ticket_availability
     WHERE event_status = 'PUBLISHED'
       AND (v_category IS NULL OR category_id = v_category)
       AND (v_from IS NULL OR start_date >= v_from)
       AND (v_to   IS NULL OR start_date <  v_to)
       AND (v_from IS NOT NULL OR v_to IS NOT NULL OR end_date >= CURRENT_TIMESTAMP)
     ORDER BY start_date, event_id, price DESC;
END$$

-- ----------------------------------------------------------------------------
-- Create Event: dropdown data. An organizer can only create events for their own organization.
-- Result sets: organizers (just the logged-in one), categories, venues, sections,
--              tiers (one empty ticket-type row)
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_event_form_options(IN p_organizerId VARCHAR(255))
BEGIN
    SELECT organizerId AS id, organizationName AS name
      FROM Organizer WHERE organizerId = p_organizerId ORDER BY organizationName;
    SELECT categoryId AS id, name FROM Category ORDER BY name;
    SELECT venueId AS id, name, city FROM Venue ORDER BY name;
    SELECT sectionId AS id, venueId AS venue_id, name, capacity FROM Section ORDER BY venueId, name;
    SELECT '' AS name, '' AS section, '' AS price, '' AS quota,
           '' AS sale_start, '' AS sale_end, '4' AS max_per_user;
END$$

-- ----------------------------------------------------------------------------
-- Create Event: validate the raw form and save the event with its ticket types.
-- p_organizer is the logged-in organizer (from the session), never the posted value.
-- The ticket-type columns arrive as JSON arrays (one array per form field, same order).
-- Dates arrive as the browser sends them: YYYY-MM-DDTHH:MM.
-- Result sets:
--   1. errors  (message)                    - empty when the event was saved
--   2. tiers   (the ticket-type rows, to re-fill the form after an error)
--   3. result  (event_id, success_message, warning_message) - event_id NULL on error
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_create_event(
    IN p_organizer   VARCHAR(255),
    IN p_category    VARCHAR(255),
    IN p_venue       VARCHAR(255),
    IN p_title       TEXT,
    IN p_description TEXT,
    IN p_start       VARCHAR(255),
    IN p_end         VARCHAR(255),
    IN p_status      VARCHAR(255),
    IN p_names       JSON,
    IN p_sections    JSON,
    IN p_prices      JSON,
    IN p_quotas      JSON,
    IN p_saleStarts  JSON,
    IN p_saleEnds    JSON,
    IN p_maxes       JSON
)
BEGIN
    DECLARE c_dtRegex   VARCHAR(60) DEFAULT '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$';
    DECLARE v_organizer VARCHAR(255) DEFAULT TRIM(p_organizer);
    DECLARE v_category  VARCHAR(255) DEFAULT TRIM(p_category);
    DECLARE v_venue     VARCHAR(255) DEFAULT NULLIF(TRIM(p_venue), '');
    DECLARE v_title     TEXT         DEFAULT TRIM(p_title);
    DECLARE v_status    VARCHAR(20)  DEFAULT 'DRAFT';
    DECLARE v_start     DATETIME     DEFAULT NULL;
    DECLARE v_end       DATETIME     DEFAULT NULL;
    DECLARE v_nowMinute DATETIME     DEFAULT DATE_FORMAT(NOW(), '%Y-%m-%d %H:%i:00');
    DECLARE v_tierCount INT          DEFAULT 0;
    DECLARE v_errCount  INT          DEFAULT 0;
    DECLARE v_eventId   VARCHAR(16)  DEFAULT NULL;
    DECLARE v_success   VARCHAR(500) DEFAULT NULL;
    DECLARE v_warning   VARCHAR(1000) DEFAULT NULL;

    IF UPPER(TRIM(p_status)) IN ('DRAFT', 'PUBLISHED') THEN
        SET v_status = UPPER(TRIM(p_status));
    END IF;
    IF TRIM(p_start) REGEXP c_dtRegex THEN
        SET v_start = STR_TO_DATE(TRIM(p_start), '%Y-%m-%dT%H:%i');
    END IF;
    IF TRIM(p_end) REGEXP c_dtRegex THEN
        SET v_end = STR_TO_DATE(TRIM(p_end), '%Y-%m-%dT%H:%i');
    END IF;

    DROP TEMPORARY TABLE IF EXISTS tmp_ce_errors;
    DROP TEMPORARY TABLE IF EXISTS tmp_ce_tiers;
    -- sortKey 0 = event errors, n = errors of ticket type n; seq keeps the order of the checks
    CREATE TEMPORARY TABLE tmp_ce_errors (
        seq     INT AUTO_INCREMENT PRIMARY KEY,
        sortKey INT NOT NULL,
        msg     VARCHAR(500) NOT NULL
    );

    -- ---- event fields -------------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM Organizer WHERE organizerId = v_organizer) THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'Choose a valid organizer.');
    END IF;
    IF NOT EXISTS (SELECT 1 FROM Category WHERE categoryId = v_category) THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'Choose a valid category.');
    END IF;
    IF v_venue IS NOT NULL AND NOT EXISTS (SELECT 1 FROM Venue WHERE venueId = v_venue) THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'Choose a valid venue.');
    END IF;
    IF v_title IS NULL OR v_title = '' THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'Event title is required.');
    ELSEIF CHAR_LENGTH(v_title) > 200 THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'Event title is too long (200 characters at most).');
    END IF;
    IF v_start IS NULL OR v_end IS NULL THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'Start and end date/time are required.');
    ELSEIF v_end < v_start THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'End date/time cannot be before the start.');
    ELSEIF v_start < NOW() THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'The event cannot start in the past.');
    END IF;

    -- ---- ticket types: parse the JSON arrays into rows (blank names are ignored) --------
    CREATE TEMPORARY TABLE tmp_ce_tiers AS
    WITH raw_rows AS (
        SELECT n.idx,
               TRIM(n.v)                   AS name,
               TRIM(COALESCE(s.v, ''))     AS section,
               TRIM(COALESCE(pr.v, ''))    AS price,
               TRIM(COALESCE(q.v, ''))     AS quota,
               TRIM(COALESCE(ss.v, ''))    AS sale_start,
               TRIM(COALESCE(se.v, ''))    AS sale_end,
               TRIM(COALESCE(m.v, ''))     AS max_per_user
          FROM JSON_TABLE(COALESCE(p_names, '[]'), '$[*]'
                   COLUMNS (idx FOR ORDINALITY, v VARCHAR(255) COLLATE utf8mb4_unicode_ci PATH '$')) n
          LEFT JOIN JSON_TABLE(COALESCE(p_sections, '[]'), '$[*]'
                   COLUMNS (idx FOR ORDINALITY, v VARCHAR(255) COLLATE utf8mb4_unicode_ci PATH '$')) s  ON s.idx  = n.idx
          LEFT JOIN JSON_TABLE(COALESCE(p_prices, '[]'), '$[*]'
                   COLUMNS (idx FOR ORDINALITY, v VARCHAR(255) COLLATE utf8mb4_unicode_ci PATH '$')) pr ON pr.idx = n.idx
          LEFT JOIN JSON_TABLE(COALESCE(p_quotas, '[]'), '$[*]'
                   COLUMNS (idx FOR ORDINALITY, v VARCHAR(255) COLLATE utf8mb4_unicode_ci PATH '$')) q  ON q.idx  = n.idx
          LEFT JOIN JSON_TABLE(COALESCE(p_saleStarts, '[]'), '$[*]'
                   COLUMNS (idx FOR ORDINALITY, v VARCHAR(255) COLLATE utf8mb4_unicode_ci PATH '$')) ss ON ss.idx = n.idx
          LEFT JOIN JSON_TABLE(COALESCE(p_saleEnds, '[]'), '$[*]'
                   COLUMNS (idx FOR ORDINALITY, v VARCHAR(255) COLLATE utf8mb4_unicode_ci PATH '$')) se ON se.idx = n.idx
          LEFT JOIN JSON_TABLE(COALESCE(p_maxes, '[]'), '$[*]'
                   COLUMNS (idx FOR ORDINALITY, v VARCHAR(255) COLLATE utf8mb4_unicode_ci PATH '$')) m  ON m.idx  = n.idx
         WHERE TRIM(n.v) <> ''
    ),
    numbered AS (
        SELECT r.*,
               ROW_NUMBER() OVER (ORDER BY r.idx) AS n,
               ROW_NUMBER() OVER (PARTITION BY LOWER(r.name) ORDER BY r.idx) AS name_occurrence
          FROM raw_rows r
    )
    SELECT x.*,
           CONCAT('Ticket type ', x.n, ' (', x.name, ')') AS label,
           x.price REGEXP '^[0-9]{1,10}([.][0-9]{1,2})?$'                  AS price_ok,
           (x.quota REGEXP '^[0-9]{1,9}$' AND CAST(x.quota AS UNSIGNED) > 0) AS quota_ok,
           (COALESCE(NULLIF(x.max_per_user, ''), '4') REGEXP '^[0-9]{1,9}$'
            AND CAST(COALESCE(NULLIF(x.max_per_user, ''), '4') AS UNSIGNED) > 0) AS max_ok,
           sec.venueId AS section_venue,
           IF(x.sale_start REGEXP c_dtRegex,
              STR_TO_DATE(x.sale_start, '%Y-%m-%dT%H:%i'), v_nowMinute) AS sale_start_at,
           IF(x.sale_end REGEXP c_dtRegex,
              STR_TO_DATE(x.sale_end, '%Y-%m-%dT%H:%i'), v_end)         AS sale_end_at
      FROM numbered x
      LEFT JOIN Section sec ON sec.sectionId = NULLIF(x.section, '');

    SELECT COUNT(*) INTO v_tierCount FROM tmp_ce_tiers;
    IF v_tierCount = 0 THEN
        INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, 'Add at least one ticket type.');
    END IF;

    -- one INSERT per check, so the messages of each ticket type keep this order
    INSERT INTO tmp_ce_errors (sortKey, msg)
    SELECT n, CONCAT(label, ': duplicate ticket type name.')
      FROM tmp_ce_tiers WHERE name_occurrence > 1 ORDER BY n;
    INSERT INTO tmp_ce_errors (sortKey, msg)
    SELECT n, CONCAT(label, ': price must be a number, 0 or more.')
      FROM tmp_ce_tiers WHERE NOT price_ok ORDER BY n;
    INSERT INTO tmp_ce_errors (sortKey, msg)
    SELECT n, CONCAT(label, ': quota must be a whole number above 0.')
      FROM tmp_ce_tiers WHERE NOT quota_ok ORDER BY n;
    INSERT INTO tmp_ce_errors (sortKey, msg)
    SELECT n, CONCAT(label, ': max per user must be a whole number above 0.')
      FROM tmp_ce_tiers WHERE NOT max_ok ORDER BY n;
    INSERT INTO tmp_ce_errors (sortKey, msg)
    SELECT n, CONCAT(label, IF(v_venue IS NULL,
                               ': choose a venue before assigning a section.',
                               ': that section does not belong to the chosen venue.'))
      FROM tmp_ce_tiers
     WHERE section <> '' AND (v_venue IS NULL OR NOT (section_venue <=> v_venue))
     ORDER BY n;
    INSERT INTO tmp_ce_errors (sortKey, msg)
    SELECT n, CONCAT(label, ': sales must end after they start.')
      FROM tmp_ce_tiers WHERE sale_end_at < sale_start_at ORDER BY n;
    INSERT INTO tmp_ce_errors (sortKey, msg)
    SELECT n, CONCAT(label, ': ticket sales cannot end after the event ends.')
      FROM tmp_ce_tiers WHERE sale_end_at > v_end ORDER BY n;

    SELECT COUNT(*) INTO v_errCount FROM tmp_ce_errors;

    -- ---- save (the triggers on Event / TicketType check the rules once more) ----------
    IF v_errCount = 0 THEN
        save_block: BEGIN
            DECLARE v_err     VARCHAR(500);
            DECLARE v_lockOk  INT DEFAULT 0;
            DECLARE v_eventNo BIGINT;
            DECLARE v_typeNo  BIGINT;
            DECLARE EXIT HANDLER FOR SQLEXCEPTION
            BEGIN
                GET DIAGNOSTICS CONDITION 1 v_err = MESSAGE_TEXT;
                ROLLBACK;
                DO RELEASE_LOCK('eventra_id_lock');
                SET v_eventId = NULL;
                INSERT INTO tmp_ce_errors (sortKey, msg) VALUES (0, v_err);
            END;

            SELECT GET_LOCK('eventra_id_lock', 10) INTO v_lockOk;
            IF v_lockOk <> 1 THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'System busy, please try again';
            END IF;

            START TRANSACTION;
            SELECT COALESCE(MAX(CAST(SUBSTRING(eventId, 4) AS UNSIGNED)), 0) + 1 INTO v_eventNo FROM Event;
            SELECT COALESCE(MAX(CAST(SUBSTRING(typeId, 4) AS UNSIGNED)), 0)     INTO v_typeNo  FROM TicketType;
            SET v_eventId = fn_make_id('EVT', v_eventNo);

            INSERT INTO Event (eventId, organizerId, categoryId, venueId, title, description,
                               startDate, endDate, status)
            VALUES (v_eventId, v_organizer, v_category, v_venue, v_title,
                    COALESCE(TRIM(p_description), ''), v_start, v_end, v_status);

            INSERT INTO TicketType (typeId, eventId, sectionId, name, price, quota,
                                    saleStart, saleEnd, maxPerUser)
            SELECT fn_make_id('TYP', v_typeNo + n), v_eventId, NULLIF(section, ''), name,
                   CAST(price AS DECIMAL(12, 2)), CAST(quota AS UNSIGNED),
                   sale_start_at, sale_end_at,
                   CAST(COALESCE(NULLIF(max_per_user, ''), '4') AS UNSIGNED)
              FROM tmp_ce_tiers
             ORDER BY n;

            COMMIT;
            DO RELEASE_LOCK('eventra_id_lock');
        END save_block;
    END IF;

    IF v_eventId IS NOT NULL THEN
        SET v_success = IF(v_status = 'PUBLISHED',
            CONCAT('Event "', v_title, '" was created and is now visible to customers.'),
            CONCAT('Event "', v_title, '" was saved as a draft. Publish it to show it in Browse Events.'));
        IF v_status = 'PUBLISHED' THEN
            SELECT IF(COUNT(*) = 0, NULL,
                      CONCAT('Sales for ', GROUP_CONCAT(name ORDER BY n SEPARATOR ', '),
                             ' have not started yet, so they will not appear in checkout until the sales start time.'))
              INTO v_warning
              FROM tmp_ce_tiers
             WHERE sale_start_at > NOW();
        END IF;
    END IF;

    -- ---- result sets ------------------------------------------------------------------
    SELECT msg AS message FROM tmp_ce_errors ORDER BY sortKey, seq;

    IF v_tierCount = 0 THEN
        SELECT '' AS name, '' AS section, '' AS price, '' AS quota,
               '' AS sale_start, '' AS sale_end, '4' AS max_per_user;
    ELSE
        SELECT name, section, price, quota, sale_start, sale_end, max_per_user
          FROM tmp_ce_tiers ORDER BY n;
    END IF;

    SELECT v_eventId AS event_id, v_success AS success_message, v_warning AS warning_message;

    DROP TEMPORARY TABLE IF EXISTS tmp_ce_errors;
    DROP TEMPORARY TABLE IF EXISTS tmp_ce_tiers;
END$$

-- ----------------------------------------------------------------------------
-- Checkout: dropdown data for the logged-in customer.
-- Result sets: customer (1 row), ticket types on sale now (ordered by event, for regrouping)
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_checkout_options(IN p_customerId VARCHAR(255))
BEGIN
    SELECT a.accountId AS id, a.fullName AS name, a.email
      FROM Customer c
      JOIN Account a ON a.accountId = c.customerId
     WHERE c.customerId = p_customerId;

    SELECT event_id, title, start_date, venue, type_id, type_name, price, max_per_user,
           section, remaining,
           (section IS NOT NULL AND section <> type_name) AS show_section
      FROM vw_ticket_availability
     WHERE event_status = 'PUBLISHED' AND on_sale = 1
     ORDER BY start_date, event_id, price DESC;
END$$

-- ----------------------------------------------------------------------------
-- Order page access: a customer may only open, pay or cancel their own orders.
-- One row: access = 'OK', 'NOT_FOUND' or 'DENIED'
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_order_access(IN p_orderId VARCHAR(255), IN p_customerId VARCHAR(255))
BEGIN
    SELECT CASE WHEN o.orderId IS NULL            THEN 'NOT_FOUND'
                WHEN o.customerId = p_customerId THEN 'OK'
                ELSE 'DENIED' END AS access
      FROM (SELECT 1) one
      LEFT JOIN `Order` o ON o.orderId = p_orderId;
END$$

-- ----------------------------------------------------------------------------
-- Order page.
-- Result sets: order (0 rows = not found), items, payment (0 or 1 row), tickets,
--              payment_methods
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_order_detail(IN p_orderId VARCHAR(255))
BEGIN
    SELECT o.orderId AS order_id, o.status, o.orderDate AS order_date, o.totalAmount AS total,
           a.fullName AS customer, a.email
      FROM `Order` o
      JOIN Account a ON a.accountId = o.customerId
     WHERE o.orderId = p_orderId;

    SELECT oi.quantity, oi.unitPrice AS unit_price, oi.quantity * oi.unitPrice AS subtotal,
           tt.name AS type_name, e.title, e.startDate AS start_date
      FROM OrderItem oi
      JOIN TicketType tt ON tt.typeId = oi.typeId
      JOIN Event e       ON e.eventId = tt.eventId
     WHERE oi.orderId = p_orderId
     ORDER BY oi.itemId;

    SELECT method, amount, status, transactionRef AS ref, paidAt AS paid_at
      FROM Payment
     WHERE orderId = p_orderId;

    SELECT t.ticketId AS id, t.ticketCode AS code, t.attendeeName AS attendee, t.status
      FROM Ticket t
      JOIN OrderItem oi ON oi.itemId = t.orderItemId
     WHERE oi.orderId = p_orderId
     ORDER BY t.ticketId;

    SELECT method FROM vw_payment_methods ORDER BY sortOrder;
END$$

-- ----------------------------------------------------------------------------
-- Order page buttons: p_action = 'pay' or 'cancel'.
-- The first result set has a "message" column with the text to show.
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_order_action(
    IN p_orderId    VARCHAR(255),
    IN p_customerId VARCHAR(255),
    IN p_action     VARCHAR(255),
    IN p_method     VARCHAR(255)
)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM `Order` WHERE orderId = p_orderId AND customerId = p_customerId) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'You can only manage your own orders.';
    END IF;

    CASE TRIM(p_action)
        WHEN 'pay'    THEN CALL sp_pay_order(p_orderId, p_method, NULL);
        WHEN 'cancel' THEN CALL sp_cancel_order(p_orderId);
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unknown action.';
    END CASE;
END$$

-- ----------------------------------------------------------------------------
-- Gate check-in page for the logged-in staff member.
-- Result sets: staff (that member, with organizer), the 10 most recent check-ins
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_gate_page(IN p_staffId VARCHAR(255))
BEGIN
    SELECT s.staffId AS id, a.fullName AS name, s.role, o.organizationName AS organizer
      FROM Staff s
      JOIN Account a   ON a.accountId   = s.staffId
      JOIN Organizer o ON o.organizerId = s.organizerId
     WHERE s.staffId = p_staffId;

    SELECT c.checkInTime AS time, t.ticketCode AS code, t.attendeeName AS attendee,
           e.title AS event, a.fullName AS staff
      FROM CheckIn c
      JOIN Ticket t      ON t.ticketId  = c.ticketId
      JOIN OrderItem oi  ON oi.itemId   = t.orderItemId
      JOIN TicketType tt ON tt.typeId   = oi.typeId
      JOIN Event e       ON e.eventId   = tt.eventId
      JOIN Account a     ON a.accountId = c.staffId
     ORDER BY c.checkInTime DESC, c.checkinId DESC
     LIMIT 10;
END$$

-- ----------------------------------------------------------------------------
-- My Tickets for the logged-in customer.
-- Result sets: orders, tickets
-- ----------------------------------------------------------------------------
CREATE PROCEDURE sp_my_tickets(IN p_customerId VARCHAR(255))
BEGIN
    SELECT o.orderId AS order_id, o.orderDate AS order_date, o.totalAmount AS total, o.status
      FROM `Order` o
     WHERE o.customerId = p_customerId
     ORDER BY o.orderDate DESC, o.orderId DESC;

    SELECT t.ticketCode AS code, t.attendeeName AS attendee, t.status,
           tt.name AS type_name, e.title, e.startDate AS start_date, o.orderId AS order_id
      FROM Ticket t
      JOIN OrderItem oi  ON oi.itemId  = t.orderItemId
      JOIN `Order` o     ON o.orderId  = oi.orderId
      JOIN TicketType tt ON tt.typeId  = oi.typeId
      JOIN Event e       ON e.eventId  = tt.eventId
     WHERE o.customerId = p_customerId
     ORDER BY e.startDate, t.ticketId;
END$$

DELIMITER ;
