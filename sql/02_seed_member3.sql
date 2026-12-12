-- ============================================================================
-- MEMBER 3 SEED DATA (MySQL 8.0)
-- ID ranges (agreed to avoid clashes with Member 2):
--   Account ACC001-ACC099 = organizers/staff (Member 2)
--   Account ACC101+       = customers (Member 3)
-- Insert order respects foreign keys:
--   Account -> Customer -> Order -> OrderItem -> Payment -> Ticket -> CheckIn
-- ============================================================================

START TRANSACTION;

-- 1. Customer Accounts (ACC101-ACC105)
INSERT INTO Account (accountId, fullName, email, phone, passwordHash, accountType, createdAt) VALUES
  ('ACC101', 'Rina Wijaya',      'rina.wijaya@email.id',   '081311110001', 'hash_cust1', 'CUSTOMER', '2026-09-10 11:00:00'),
  ('ACC102', 'Dimas Saputra',    'dimas.saputra@email.id', '081311110002', 'hash_cust2', 'CUSTOMER', '2026-09-12 14:20:00'),
  ('ACC103', 'Ayu Kartika',      'ayu.kartika@email.id',   '081311110003', 'hash_cust3', 'CUSTOMER', '2026-09-15 09:45:00'),
  ('ACC104', 'Fajar Nugroho',    'fajar.nugroho@email.id', '081311110004', 'hash_cust4', 'CUSTOMER', '2026-09-20 16:10:00'),
  ('ACC105', 'Nadia Putri',      'nadia.putri@email.id',   '081311110005', 'hash_cust5', 'CUSTOMER', '2026-10-01 12:30:00');

INSERT INTO Customer (customerId) VALUES
  ('ACC101'),
  ('ACC102'),
  ('ACC103'),
  ('ACC104'),
  ('ACC105');

-- 2. Orders (covering PAID, PENDING, and CANCELLED states)
INSERT INTO `Order` (orderId, customerId, orderDate, totalAmount, status) VALUES
  ('ORD001', 'ACC101', '2026-10-05 10:15:00', 1500000.00, 'PAID'),      -- 2x VIP Indie Night
  ('ORD002', 'ACC102', '2026-10-10 14:30:00',  700000.00, 'PAID'),      -- 2x Festival Indie Night
  ('ORD003', 'ACC103', '2026-11-02 19:00:00', 1500000.00, 'PAID'),      -- 1x Premium Pass DevCon
  ('ORD004', 'ACC104', '2026-11-15 08:45:00',  900000.00, 'PAID'),      -- 1x VIP Bandung Music Fest
  ('ORD005', 'ACC105', '2026-12-01 13:00:00',  500000.00, 'PENDING'),   -- 2x Tribune Indie Night (holds quota, unpaid)
  ('ORD006', 'ACC101', '2026-11-20 16:00:00',  600000.00, 'CANCELLED'); -- 2x General Bandung (quota released)

-- 3. OrderItems
INSERT INTO OrderItem (itemId, orderId, typeId, quantity, unitPrice) VALUES
  ('ITM001', 'ORD001', 'TYP001', 2, 750000.00),
  ('ITM002', 'ORD002', 'TYP002', 2, 350000.00),
  ('ITM003', 'ORD003', 'TYP004', 1, 1500000.00),
  ('ITM004', 'ORD004', 'TYP006', 1, 900000.00),
  ('ITM005', 'ORD005', 'TYP003', 2, 250000.00),
  ('ITM006', 'ORD006', 'TYP007', 2, 300000.00);

-- 4. Payments (1:1 with Order)
INSERT INTO Payment (paymentId, orderId, method, amount, status, transactionRef, paidAt) VALUES
  ('PAY001', 'ORD001', 'QRIS',          1500000.00, 'SUCCESS',  'TXN-20261005-001', '2026-10-05 10:16:30'),
  ('PAY002', 'ORD002', 'VIRTUAL_ACCOUNT', 700000.00, 'SUCCESS',  'TXN-20261010-002', '2026-10-10 14:35:10'),
  ('PAY003', 'ORD003', 'CREDIT_CARD',   1500000.00, 'SUCCESS',  'TXN-20261102-003', '2026-11-02 19:02:05'),
  ('PAY004', 'ORD004', 'QRIS',           900000.00, 'SUCCESS',  'TXN-20261115-004', '2026-11-15 08:46:00'),
  ('PAY005', 'ORD005', 'VIRTUAL_ACCOUNT', 500000.00, 'PENDING',  'TXN-20261201-005', NULL),
  ('PAY006', 'ORD006', 'QRIS',           600000.00, 'FAILED',   'TXN-20261120-006', NULL);

-- 5. Issued Tickets (only for PAID orders ORD001-ORD004)
INSERT INTO Ticket (ticketId, orderItemId, ticketCode, attendeeName, status) VALUES
  ('TKT001', 'ITM001', 'EVT001-VIP-849201', 'Rina Wijaya',   'VALID'),
  ('TKT002', 'ITM001', 'EVT001-VIP-849202', 'Bima Wijaya',   'VALID'),
  ('TKT003', 'ITM002', 'EVT001-FST-391044', 'Dimas Saputra', 'VALID'),
  ('TKT004', 'ITM002', 'EVT001-FST-391045', 'Tari Anindya',  'VALID'),
  ('TKT005', 'ITM003', 'EVT002-PRM-552810', 'Ayu Kartika',   'USED'),
  ('TKT006', 'ITM004', 'EVT003-VIP-773190', 'Fajar Nugroho', 'VALID');

-- 6. Gate CheckIns (single-use validation records for USED tickets)
INSERT INTO CheckIn (checkinId, ticketId, staffId, checkInTime) VALUES
  ('CHK002', 'TKT005', 'ACC006', '2026-12-05 07:50:00');

COMMIT;