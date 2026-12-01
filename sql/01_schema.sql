-- ============================================================================
-- Eventra — Ticketing Management System (Master DDL)
-- File: 01_schema.sql
-- Dialect: MySQL 8.0+
-- Description: 14-table 3NF schema with Account superclass/subclass ISA hierarchy,
--              prefixed alphanumeric VARCHAR IDs, UNIQUE constraints, and ON DELETE rules.
-- ============================================================================

DROP DATABASE IF EXISTS eventra;
CREATE DATABASE eventra
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

USE eventra;

-- ----------------------------------------------------------------------------
-- 1. Account Superclass & Role Subclasses (ISA Hierarchy)
-- ----------------------------------------------------------------------------

CREATE TABLE Account (
    accountId    VARCHAR(16)  NOT NULL,
    fullName     VARCHAR(100) NOT NULL,
    email        VARCHAR(150) NOT NULL,
    phone        VARCHAR(25)  NOT NULL,
    passwordHash VARCHAR(255) NOT NULL,
    accountType  ENUM('ORGANIZER', 'STAFF', 'CUSTOMER') NOT NULL,
    createdAt    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_account PRIMARY KEY (accountId),
    CONSTRAINT uq_account_email UNIQUE (email)
) ENGINE=InnoDB;

CREATE TABLE Organizer (
    organizerId      VARCHAR(16)  NOT NULL,
    organizationName VARCHAR(150) NOT NULL,
    taxId            VARCHAR(50)  NOT NULL,
    verifiedStatus   ENUM('PENDING', 'VERIFIED', 'REJECTED') NOT NULL DEFAULT 'PENDING',
    CONSTRAINT pk_organizer PRIMARY KEY (organizerId),
    CONSTRAINT uq_organizer_taxId UNIQUE (taxId),
    CONSTRAINT fk_organizer_account
        FOREIGN KEY (organizerId) REFERENCES Account(accountId)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE Staff (
    staffId     VARCHAR(16)  NOT NULL,
    organizerId VARCHAR(16)  NOT NULL,
    role        VARCHAR(100) NOT NULL,
    CONSTRAINT pk_staff PRIMARY KEY (staffId),
    CONSTRAINT fk_staff_account
        FOREIGN KEY (staffId) REFERENCES Account(accountId)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT fk_staff_organizer
        FOREIGN KEY (organizerId) REFERENCES Organizer(organizerId)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE Customer (
    customerId VARCHAR(16) NOT NULL,
    CONSTRAINT pk_customer PRIMARY KEY (customerId),
    CONSTRAINT fk_customer_account
        FOREIGN KEY (customerId) REFERENCES Account(accountId)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB;

-- ----------------------------------------------------------------------------
-- 2. Category, Venue & Section
-- ----------------------------------------------------------------------------

CREATE TABLE Category (
    categoryId VARCHAR(16)  NOT NULL,
    name       VARCHAR(100) NOT NULL,
    CONSTRAINT pk_category PRIMARY KEY (categoryId),
    CONSTRAINT uq_category_name UNIQUE (name)
) ENGINE=InnoDB;

CREATE TABLE Venue (
    venueId  VARCHAR(16)  NOT NULL,
    name     VARCHAR(150) NOT NULL,
    address  VARCHAR(255) NOT NULL,
    city     VARCHAR(100) NOT NULL,
    capacity INT          NOT NULL,
    CONSTRAINT pk_venue PRIMARY KEY (venueId),
    CONSTRAINT chk_venue_capacity CHECK (capacity > 0)
) ENGINE=InnoDB;

CREATE TABLE Section (
    sectionId VARCHAR(16)  NOT NULL,
    venueId   VARCHAR(16)  NOT NULL,
    name      VARCHAR(100) NOT NULL,
    capacity  INT          NOT NULL,
    CONSTRAINT pk_section PRIMARY KEY (sectionId),
    CONSTRAINT uq_section_venue_name UNIQUE (venueId, name),
    CONSTRAINT chk_section_capacity CHECK (capacity > 0),
    CONSTRAINT fk_section_venue
        FOREIGN KEY (venueId) REFERENCES Venue(venueId)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB;

-- ----------------------------------------------------------------------------
-- 3. Event & TicketType
-- ----------------------------------------------------------------------------

CREATE TABLE Event (
    eventId     VARCHAR(16)  NOT NULL,
    organizerId VARCHAR(16)  NOT NULL,
    categoryId  VARCHAR(16)  NOT NULL,
    venueId     VARCHAR(16)  NULL,
    title       VARCHAR(200) NOT NULL,
    description TEXT         NULL,
    startDate   DATETIME     NOT NULL,
    endDate     DATETIME     NOT NULL,
    status      ENUM('DRAFT', 'PUBLISHED', 'CANCELLED', 'COMPLETED') NOT NULL DEFAULT 'DRAFT',
    CONSTRAINT pk_event PRIMARY KEY (eventId),
    CONSTRAINT chk_event_dates CHECK (endDate >= startDate),
    CONSTRAINT fk_event_organizer
        FOREIGN KEY (organizerId) REFERENCES Organizer(organizerId)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT fk_event_category
        FOREIGN KEY (categoryId) REFERENCES Category(categoryId)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT fk_event_venue
        FOREIGN KEY (venueId) REFERENCES Venue(venueId)
        ON UPDATE CASCADE
        ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE TicketType (
    typeId     VARCHAR(16)    NOT NULL,
    eventId    VARCHAR(16)    NOT NULL,
    sectionId  VARCHAR(16)    NULL,
    name       VARCHAR(100)   NOT NULL,
    price      DECIMAL(12, 2) NOT NULL,
    quota      INT            NOT NULL,
    saleStart  DATETIME       NOT NULL,
    saleEnd    DATETIME       NOT NULL,
    maxPerUser INT            NOT NULL DEFAULT 5,
    CONSTRAINT pk_ticket_type PRIMARY KEY (typeId),
    CONSTRAINT chk_ticket_type_price CHECK (price >= 0),
    CONSTRAINT chk_ticket_type_quota CHECK (quota >= 0),
    CONSTRAINT chk_ticket_type_max CHECK (maxPerUser >= 1),
    CONSTRAINT chk_ticket_type_sales CHECK (saleEnd >= saleStart),
    CONSTRAINT fk_ticket_type_event
        FOREIGN KEY (eventId) REFERENCES Event(eventId)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT fk_ticket_type_section
        FOREIGN KEY (sectionId) REFERENCES Section(sectionId)
        ON UPDATE CASCADE
        ON DELETE SET NULL
) ENGINE=InnoDB;

-- ----------------------------------------------------------------------------
-- 4. Order, OrderItem, Payment, Ticket & CheckIn
-- ----------------------------------------------------------------------------

CREATE TABLE `Order` (
    orderId     VARCHAR(16)    NOT NULL,
    customerId  VARCHAR(16)    NOT NULL,
    orderDate   DATETIME       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    totalAmount DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    status      ENUM('PENDING', 'PAID', 'CANCELLED', 'EXPIRED') NOT NULL DEFAULT 'PENDING',
    CONSTRAINT pk_order PRIMARY KEY (orderId),
    CONSTRAINT chk_order_total CHECK (totalAmount >= 0),
    CONSTRAINT fk_order_customer
        FOREIGN KEY (customerId) REFERENCES Customer(customerId)
        ON UPDATE CASCADE
        ON DELETE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE OrderItem (
    itemId    VARCHAR(16)    NOT NULL,
    orderId   VARCHAR(16)    NOT NULL,
    typeId    VARCHAR(16)    NOT NULL,
    quantity  INT            NOT NULL,
    unitPrice DECIMAL(12, 2) NOT NULL,
    CONSTRAINT pk_order_item PRIMARY KEY (itemId),
    CONSTRAINT uq_order_item_order_type UNIQUE (orderId, typeId),
    CONSTRAINT chk_order_item_qty CHECK (quantity >= 1),
    CONSTRAINT chk_order_item_price CHECK (unitPrice >= 0),
    CONSTRAINT fk_order_item_order
        FOREIGN KEY (orderId) REFERENCES `Order`(orderId)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT fk_order_item_type
        FOREIGN KEY (typeId) REFERENCES TicketType(typeId)
        ON UPDATE CASCADE
        ON DELETE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE Payment (
    paymentId      VARCHAR(16)    NOT NULL,
    orderId        VARCHAR(16)    NOT NULL,
    method         VARCHAR(50)    NOT NULL,
    amount         DECIMAL(12, 2) NOT NULL,
    status         ENUM('PENDING', 'SUCCESS', 'FAILED', 'REFUNDED') NOT NULL DEFAULT 'PENDING',
    transactionRef VARCHAR(100)   NULL,
    paidAt         DATETIME       NULL,
    CONSTRAINT pk_payment PRIMARY KEY (paymentId),
    CONSTRAINT uq_payment_order UNIQUE (orderId),
    CONSTRAINT uq_payment_txn_ref UNIQUE (transactionRef),
    CONSTRAINT chk_payment_amount CHECK (amount >= 0),
    CONSTRAINT fk_payment_order
        FOREIGN KEY (orderId) REFERENCES `Order`(orderId)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE Ticket (
    ticketId     VARCHAR(16)  NOT NULL,
    orderItemId  VARCHAR(16)  NOT NULL,
    ticketCode   VARCHAR(50)  NOT NULL,
    attendeeName VARCHAR(100) NOT NULL,
    status       ENUM('VALID', 'USED', 'CANCELLED') NOT NULL DEFAULT 'VALID',
    CONSTRAINT pk_ticket PRIMARY KEY (ticketId),
    CONSTRAINT uq_ticket_code UNIQUE (ticketCode),
    CONSTRAINT fk_ticket_order_item
        FOREIGN KEY (orderItemId) REFERENCES OrderItem(itemId)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE CheckIn (
    checkinId   VARCHAR(16) NOT NULL,
    ticketId    VARCHAR(16) NOT NULL,
    staffId     VARCHAR(16) NOT NULL,
    checkInTime DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_checkin PRIMARY KEY (checkinId),
    CONSTRAINT uq_checkin_ticket UNIQUE (ticketId),
    CONSTRAINT fk_checkin_ticket
        FOREIGN KEY (ticketId) REFERENCES Ticket(ticketId)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT fk_checkin_staff
        FOREIGN KEY (staffId) REFERENCES Staff(staffId)
        ON UPDATE CASCADE
        ON DELETE RESTRICT
) ENGINE=InnoDB;