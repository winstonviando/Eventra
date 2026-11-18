USE eventra;

SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS Notification, Review, Waitlist, Refund, Payment,
                    Ticket, EventSeat, OrderItem, `Order`, Voucher,
                    TicketType, Event, Staff, Seat, Section,
                    Venue, Category, Organizer, User;
SET FOREIGN_KEY_CHECKS = 1;

CREATE TABLE User (
    userId        VARCHAR(20)  PRIMARY KEY,
    fullName      VARCHAR(100) NOT NULL,
    email         VARCHAR(150) NOT NULL UNIQUE,
    phone         VARCHAR(25)  NOT NULL,
    passwordHash  VARCHAR(255) NOT NULL,
    profileUrl    VARCHAR(255) NULL,
    createdAt     DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

CREATE TABLE Category (
    categoryId    VARCHAR(20)  PRIMARY KEY,
    name          VARCHAR(80)  NOT NULL UNIQUE,
    description   TEXT         NULL,
    iconUrl       VARCHAR(255) NULL
) ENGINE=InnoDB;

CREATE TABLE Venue (
    venueId       VARCHAR(20)  PRIMARY KEY,
    name          VARCHAR(120) NOT NULL,
    address       VARCHAR(255) NOT NULL,
    city          VARCHAR(80)  NOT NULL,
    capacity      INT          NOT NULL CHECK (capacity > 0),
    mapUrl        VARCHAR(255) NULL
) ENGINE=InnoDB;

CREATE TABLE Organizer (
    organizerId     VARCHAR(20)  PRIMARY KEY,
    userId          VARCHAR(20)  NOT NULL UNIQUE,
    name            VARCHAR(120) NOT NULL,
    email           VARCHAR(150) NOT NULL,
    phone           VARCHAR(25)  NOT NULL,
    bankAccount     VARCHAR(50)  NOT NULL,
    taxId           VARCHAR(30)  NOT NULL,
    verifiedStatus  ENUM('Pending', 'Verified', 'Rejected') NOT NULL DEFAULT 'Pending',
    CONSTRAINT fk_organizer_user
        FOREIGN KEY (userId) REFERENCES User(userId)
        ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE Staff (
    staffId       VARCHAR(20)  PRIMARY KEY,
    organizerId   VARCHAR(20)  NOT NULL,
    fullName      VARCHAR(100) NOT NULL,
    email         VARCHAR(150) NOT NULL UNIQUE,
    role          VARCHAR(60)  NOT NULL,
    CONSTRAINT fk_staff_organizer
        FOREIGN KEY (organizerId) REFERENCES Organizer(organizerId)
        ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE Section (
    sectionId     VARCHAR(20)  PRIMARY KEY,
    venueId       VARCHAR(20)  NOT NULL,
    name          VARCHAR(80)  NOT NULL,
    rowCount      INT          NOT NULL CHECK (rowCount > 0),
    seatsPerRow   INT          NOT NULL CHECK (seatsPerRow > 0),
    seatType      ENUM('Reserved', 'General Admission') NOT NULL DEFAULT 'Reserved',
    CONSTRAINT fk_section_venue
        FOREIGN KEY (venueId) REFERENCES Venue(venueId)
        ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE Seat (
    seatId        VARCHAR(20)  PRIMARY KEY,
    sectionId     VARCHAR(20)  NOT NULL,
    rowLabel      VARCHAR(10)  NOT NULL,
    seatNumber    INT          NOT NULL CHECK (seatNumber > 0),
    CONSTRAINT uq_section_row_seat UNIQUE (sectionId, rowLabel, seatNumber),
    CONSTRAINT fk_seat_section
        FOREIGN KEY (sectionId) REFERENCES Section(sectionId)
        ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE Event (
    eventId       VARCHAR(20)  PRIMARY KEY,
    organizerId   VARCHAR(20)  NOT NULL,
    categoryId    VARCHAR(20)  NOT NULL,
    venueId       VARCHAR(20)  NOT NULL,
    title         VARCHAR(150) NOT NULL,
    description   TEXT         NULL,
    bannerUrl     VARCHAR(255) NULL,
    startDate     DATETIME     NOT NULL,
    endDate       DATETIME     NOT NULL,
    status        ENUM('Draft', 'Published', 'Cancelled', 'Completed') NOT NULL DEFAULT 'Draft',
    CONSTRAINT chk_event_dates CHECK (endDate >= startDate),
    CONSTRAINT fk_event_organizer
        FOREIGN KEY (organizerId) REFERENCES Organizer(organizerId)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_event_category
        FOREIGN KEY (categoryId) REFERENCES Category(categoryId)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_event_venue
        FOREIGN KEY (venueId) REFERENCES Venue(venueId)
        ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE TicketType (
    typeId        VARCHAR(20)    PRIMARY KEY,
    eventId       VARCHAR(20)    NOT NULL,
    sectionId     VARCHAR(20)    NULL,
    name          VARCHAR(80)    NOT NULL,
    description   TEXT           NULL,
    price         DECIMAL(12, 2) NOT NULL CHECK (price >= 0),
    quota         INT            NOT NULL CHECK (quota >= 0),
    saleStart     DATETIME       NOT NULL,
    saleEnd       DATETIME       NOT NULL,
    maxPerUser    INT            NOT NULL DEFAULT 4 CHECK (maxPerUser > 0),
    CONSTRAINT chk_ticket_sale_dates CHECK (saleEnd >= saleStart),
    CONSTRAINT fk_tickettype_event
        FOREIGN KEY (eventId) REFERENCES Event(eventId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_tickettype_section
        FOREIGN KEY (sectionId) REFERENCES Section(sectionId)
        ON UPDATE CASCADE ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE Voucher (
    voucherId      VARCHAR(20)    PRIMARY KEY,
    organizerId    VARCHAR(20)    NOT NULL,
    eventId        VARCHAR(20)    NULL,
    code           VARCHAR(40)    NOT NULL UNIQUE,
    discountType   ENUM('Fixed', 'Percentage') NOT NULL DEFAULT 'Fixed',
    discountValue  DECIMAL(12, 2) NOT NULL CHECK (discountValue > 0),
    validFrom      DATETIME       NOT NULL,
    validTo        DATETIME       NOT NULL,
    maxUses        INT            NOT NULL CHECK (maxUses > 0),
    CONSTRAINT chk_voucher_dates CHECK (validTo >= validFrom),
    CONSTRAINT fk_voucher_organizer
        FOREIGN KEY (organizerId) REFERENCES Organizer(organizerId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_voucher_event
        FOREIGN KEY (eventId) REFERENCES Event(eventId)
        ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE `Order` (
    orderId         VARCHAR(20)    PRIMARY KEY,
    userId          VARCHAR(20)    NOT NULL,
    voucherId       VARCHAR(20)    NULL,
    orderDate       DATETIME       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    subtotal        DECIMAL(12, 2) NOT NULL CHECK (subtotal >= 0),
    discountAmount  DECIMAL(12, 2) NOT NULL DEFAULT 0.00 CHECK (discountAmount >= 0),
    totalAmount     DECIMAL(12, 2) NOT NULL CHECK (totalAmount >= 0),
    status          ENUM('Pending', 'Paid', 'Cancelled', 'Refunded') NOT NULL DEFAULT 'Pending',
    CONSTRAINT fk_order_user
        FOREIGN KEY (userId) REFERENCES User(userId)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_order_voucher
        FOREIGN KEY (voucherId) REFERENCES Voucher(voucherId)
        ON UPDATE CASCADE ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE OrderItem (
    orderItemId   VARCHAR(20)    PRIMARY KEY,
    orderId       VARCHAR(20)    NOT NULL,
    typeId        VARCHAR(20)    NOT NULL,
    quantity      INT            NOT NULL CHECK (quantity > 0),
    unitPrice     DECIMAL(12, 2) NOT NULL CHECK (unitPrice >= 0),
    subtotal      DECIMAL(12, 2) NOT NULL CHECK (subtotal >= 0),
    CONSTRAINT fk_orderitem_order
        FOREIGN KEY (orderId) REFERENCES `Order`(orderId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_orderitem_tickettype
        FOREIGN KEY (typeId) REFERENCES TicketType(typeId)
        ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE EventSeat (
    eventSeatId   VARCHAR(20) PRIMARY KEY,
    eventId       VARCHAR(20) NOT NULL,
    seatId        VARCHAR(20) NOT NULL,
    status        ENUM('Available', 'Reserved', 'Sold') NOT NULL DEFAULT 'Available',
    reservedAt    DATETIME    NULL,
    expiresAt     DATETIME    NULL,
    CONSTRAINT uq_event_seat UNIQUE (eventId, seatId),
    CONSTRAINT fk_eventseat_event
        FOREIGN KEY (eventId) REFERENCES Event(eventId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_eventseat_seat
        FOREIGN KEY (seatId) REFERENCES Seat(seatId)
        ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE Ticket (
    ticketId      VARCHAR(20)  PRIMARY KEY,
    orderItemId   VARCHAR(20)  NOT NULL,
    eventSeatId   VARCHAR(20)  NULL UNIQUE,
    checkedInBy   VARCHAR(20)  NULL,
    ticketCode    VARCHAR(50)  NOT NULL UNIQUE,
    attendeeName  VARCHAR(100) NOT NULL,
    checkInTime   DATETIME     NULL,
    status        ENUM('Valid', 'Used', 'Cancelled', 'Refunded') NOT NULL DEFAULT 'Valid',
    CONSTRAINT fk_ticket_orderitem
        FOREIGN KEY (orderItemId) REFERENCES OrderItem(orderItemId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_ticket_eventseat
        FOREIGN KEY (eventSeatId) REFERENCES EventSeat(eventSeatId)
        ON UPDATE CASCADE ON DELETE SET NULL,
    CONSTRAINT fk_ticket_staff
        FOREIGN KEY (checkedInBy) REFERENCES Staff(staffId)
        ON UPDATE CASCADE ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE Payment (
    paymentId       VARCHAR(20)    PRIMARY KEY,
    orderId         VARCHAR(20)    NOT NULL,
    transactionRef  VARCHAR(100)   NOT NULL UNIQUE,
    method          ENUM('Credit Card', 'Bank Transfer', 'E-Wallet', 'QRIS') NOT NULL,
    amount          DECIMAL(12, 2) NOT NULL CHECK (amount >= 0),
    status          ENUM('Pending', 'Successful', 'Failed', 'Refunded') NOT NULL DEFAULT 'Pending',
    paidAt          DATETIME       NULL,
    CONSTRAINT fk_payment_order
        FOREIGN KEY (orderId) REFERENCES `Order`(orderId)
        ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE Refund (
    refundId      VARCHAR(20)    PRIMARY KEY,
    paymentId     VARCHAR(20)    NOT NULL,
    ticketId      VARCHAR(20)    NULL,
    amount        DECIMAL(12, 2) NOT NULL CHECK (amount > 0),
    reason        TEXT           NOT NULL,
    status        ENUM('Pending', 'Completed', 'Rejected') NOT NULL DEFAULT 'Pending',
    processedAt   DATETIME       NULL,
    CONSTRAINT fk_refund_payment
        FOREIGN KEY (paymentId) REFERENCES Payment(paymentId)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_refund_ticket
        FOREIGN KEY (ticketId) REFERENCES Ticket(ticketId)
        ON UPDATE CASCADE ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE TABLE Waitlist (
    waitlistId    VARCHAR(20) PRIMARY KEY,
    userId        VARCHAR(20) NOT NULL,
    eventId       VARCHAR(20) NOT NULL,
    typeId        VARCHAR(20) NOT NULL,
    joinedAt      DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    status        ENUM('Waiting', 'Notified', 'Expired', 'Converted') NOT NULL DEFAULT 'Waiting',
    CONSTRAINT fk_waitlist_user
        FOREIGN KEY (userId) REFERENCES User(userId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_waitlist_event
        FOREIGN KEY (eventId) REFERENCES Event(eventId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_waitlist_tickettype
        FOREIGN KEY (typeId) REFERENCES TicketType(typeId)
        ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE Review (
    reviewId      VARCHAR(20) PRIMARY KEY,
    userId        VARCHAR(20) NOT NULL,
    eventId       VARCHAR(20) NOT NULL,
    ticketId      VARCHAR(20) NOT NULL,
    rating        INT         NOT NULL CHECK (rating BETWEEN 1 AND 5),
    comment       TEXT        NULL,
    createdAt     DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_user_event_review UNIQUE (userId, eventId),
    CONSTRAINT fk_review_user
        FOREIGN KEY (userId) REFERENCES User(userId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_review_event
        FOREIGN KEY (eventId) REFERENCES Event(eventId)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT fk_review_ticket
        FOREIGN KEY (ticketId) REFERENCES Ticket(ticketId)
        ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE Notification (
    notificationId  VARCHAR(20) PRIMARY KEY,
    userId          VARCHAR(20) NOT NULL,
    type            VARCHAR(40) NOT NULL,
    message         TEXT        NOT NULL,
    isRead          BOOLEAN     NOT NULL DEFAULT FALSE,
    sentAt          DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_notification_user
        FOREIGN KEY (userId) REFERENCES User(userId)
        ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;