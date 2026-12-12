-- EVENTRA - Member 3 Sample Data

USE eventra;

START TRANSACTION;

-- 1. Account (Customers)
INSERT INTO Account
(accountId, fullName, email, phone, passwordHash, accountType, createdAt)
VALUES
('ACC101', 'Raka Pratama', 'raka@example.com', '081200000101', 'hash_cust1', 'CUSTOMER', '2026-09-10 10:00:00'),
('ACC102', 'Maya Putri', 'maya@example.com', '081200000102', 'hash_cust2', 'CUSTOMER', '2026-09-10 11:00:00'),
('ACC103', 'Dina Sari', 'dina@example.com', '081200000103', 'hash_cust3', 'CUSTOMER', '2026-09-11 10:00:00'),
('ACC104', 'Kevin Wijaya', 'kevin@example.com', '081200000104', 'hash_cust4', 'CUSTOMER', '2026-09-11 11:00:00'),
('ACC105', 'Andi Pratama', 'andi@example.com', '081200000105', 'hash_cust5', 'CUSTOMER', '2026-09-12 10:00:00');

-- 2. Customer
INSERT INTO Customer (customerId)
VALUES
('ACC101'),
('ACC102'),
('ACC103'),
('ACC104'),
('ACC105');

-- 3. Order
INSERT INTO `Order`
(orderId, customerId, orderDate, totalAmount, status)
VALUES
('ORD501', 'ACC101', '2026-11-15 10:00:00', 1450000, 'PAID'),
('ORD502', 'ACC102', '2026-11-20 11:00:00', 1200000, 'PAID'),
('ORD503', 'ACC103', '2026-10-01 12:00:00', 500000, 'PAID'),
('ORD504', 'ACC104', '2026-12-12 23:30:00', 500000, 'PENDING'),
('ORD505', 'ACC105', '2026-12-03 15:00:00', 1500000, 'CANCELLED'),
('ORD506', 'ACC105', '2026-10-05 16:00:00', 150000, 'PAID');

-- 4. OrderItem
INSERT INTO OrderItem
(itemId, orderId, typeId, quantity, unitPrice)
VALUES
('ITM601', 'ORD501', 'TYP001', 1, 750000),
('ITM602', 'ORD501', 'TYP002', 2, 350000),
('ITM603', 'ORD502', 'TYP005', 2, 600000),
('ITM604', 'ORD503', 'TYP009', 2, 250000),
('ITM605', 'ORD504', 'TYP003', 2, 250000),
('ITM606', 'ORD505', 'TYP004', 1, 1500000),
('ITM607', 'ORD506', 'TYP010', 1, 150000);


-- 5. Payment
INSERT INTO Payment
(paymentId, orderId, method, amount, status, transactionRef, paidAt)
VALUES
('PAY701', 'ORD501', 'Bank Transfer', 1450000, 'SUCCESS', 'TRX701', '2026-11-15 10:05:00'),
('PAY702', 'ORD502', 'E-Wallet', 1200000, 'SUCCESS', 'TRX702', '2026-11-20 11:05:00'),
('PAY703', 'ORD503', 'Credit Card', 500000, 'SUCCESS', 'TRX703', '2026-10-01 12:05:00'),
('PAY704', 'ORD504', 'Bank Transfer', 500000, 'PENDING', NULL, NULL),
('PAY705', 'ORD505', 'E-Wallet', 1500000, 'FAILED', 'TRX705', NULL),
('PAY706', 'ORD506', 'Bank Transfer', 150000, 'SUCCESS', 'TRX706', '2026-10-05 16:05:00');

-- 6. Ticket
INSERT INTO Ticket
(ticketId, orderItemId, ticketCode, attendeeName, status)
VALUES
('TKT901', 'ITM601', 'EVT-0001', 'Raka Pratama', 'VALID'),
('TKT902', 'ITM602', 'EVT-0002', 'Raka Pratama', 'VALID'),
('TKT903', 'ITM602', 'EVT-0003', 'Dina Sari', 'VALID'),
('TKT904', 'ITM603', 'EVT-0004', 'Maya Putri', 'USED'),
('TKT905', 'ITM603', 'EVT-0005', 'Kevin Wijaya', 'VALID'),
('TKT906', 'ITM604', 'EVT-0006', 'Dina Sari', 'USED'),
('TKT907', 'ITM604', 'EVT-0007', 'Raka Pratama', 'VALID'),
('TKT908', 'ITM607', 'EVT-0008', 'Andi Pratama', 'USED');

-- 7. CheckIn
INSERT INTO CheckIn
(checkinId, ticketId, staffId, checkInTime)
VALUES
('CHK801', 'TKT904', 'ACC006', '2026-12-05 08:05:00'),
('CHK802', 'TKT906', 'ACC004', '2026-10-11 16:05:00'),
('CHK803', 'TKT908', 'ACC005', '2026-10-11 16:10:00');

COMMIT;
