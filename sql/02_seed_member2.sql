-- ============================================================================
-- MEMBER 2 SEED DATA (MySQL 8.0). Insert order respects foreign keys.
-- ID ranges (agreed to avoid clashes with Member 3):
--   Account ACC001-ACC099 = organizers/staff (Member 2)
--   Account ACC101+       = customers (Member 3)
-- IDs are prefixed text codes, matching 01_schema.sql and the normalization workbook.
-- Run AFTER 01_schema.sql:  mysql -u root -p eventra < sql/02_seed_member2.sql
-- ============================================================================

START TRANSACTION;

INSERT INTO Category (categoryId, name) VALUES
 ('CAT001', 'Music Concert'),
 ('CAT002', 'Conference'),
 ('CAT003', 'Workshop'),
 ('CAT004', 'Festival');

INSERT INTO Venue (venueId, name, address, city, capacity) VALUES
 ('VEN001', 'Jakarta Convention Hall', 'Jl. Gatot Subroto No. 1', 'Jakarta',  2000),
 ('VEN002', 'Bandung Creative Arena',  'Jl. Asia Afrika No. 25',  'Bandung',  1200),
 ('VEN003', 'Surabaya Expo Center',    'Jl. Ahmad Yani No. 99',   'Surabaya', 1500);

INSERT INTO Section (sectionId, venueId, name, capacity) VALUES
 ('SEC001', 'VEN001', 'VIP',       200),
 ('SEC002', 'VEN001', 'Festival', 1000),
 ('SEC003', 'VEN001', 'Tribune',   800),
 ('SEC004', 'VEN002', 'VIP',       150),
 ('SEC005', 'VEN002', 'General',  1050),
 ('SEC006', 'VEN003', 'Front Row', 300),
 ('SEC007', 'VEN003', 'General',  1200);

-- Accounts for organizers (ACC001-003) and gate staff (ACC004-007)
INSERT INTO Account (accountId, fullName, email, phone, passwordHash, accountType, createdAt) VALUES
 ('ACC001', 'Nusantara Live',   'org1@nusantaralive.id', '081200000001', 'hash_org1', 'ORGANIZER', '2026-09-01 09:00:00'),
 ('ACC002', 'Tech Indo Events', 'org2@techindo.id',      '081200000002', 'hash_org2', 'ORGANIZER', '2026-09-02 09:00:00'),
 ('ACC003', 'Rumah Indie',      'org3@rumahindie.id',    '081200000003', 'hash_org3', 'ORGANIZER', '2026-09-03 09:00:00'),
 ('ACC004', 'Budi Santoso',     'budi@nusantaralive.id', '081200000011', 'hash_stf1', 'STAFF',     '2026-09-05 10:00:00'),
 ('ACC005', 'Siti Rahma',       'siti@nusantaralive.id', '081200000012', 'hash_stf2', 'STAFF',     '2026-09-05 10:00:00'),
 ('ACC006', 'Agus Pratama',     'agus@techindo.id',      '081200000013', 'hash_stf3', 'STAFF',     '2026-09-06 10:00:00'),
 ('ACC007', 'Dewi Lestari',     'dewi@rumahindie.id',    '081200000014', 'hash_stf4', 'STAFF',     '2026-09-07 10:00:00');

INSERT INTO Organizer (organizerId, organizationName, taxId, verifiedStatus) VALUES
 ('ACC001', 'PT Nusantara Live Entertainment', '01.234.567.8-001.000', 'VERIFIED'),
 ('ACC002', 'PT Tech Indo Events',             '02.345.678.9-002.000', 'VERIFIED'),
 ('ACC003', 'Rumah Indie Collective',          '03.456.789.0-003.000', 'PENDING');

INSERT INTO Staff (staffId, organizerId, role) VALUES
 ('ACC004', 'ACC001', 'Gate Staff'),
 ('ACC005', 'ACC001', 'Gate Supervisor'),
 ('ACC006', 'ACC002', 'Gate Staff'),
 ('ACC007', 'ACC003', 'Gate Staff');

INSERT INTO Event (eventId, organizerId, categoryId, venueId, title, description, startDate, endDate, status) VALUES
 ('EVT001', 'ACC001', 'CAT001', 'VEN001', 'Indie Night Jakarta',    'Indie bands live in Jakarta.',            '2026-12-20 18:00:00', '2026-12-20 23:00:00', 'PUBLISHED'),
 ('EVT002', 'ACC002', 'CAT002', 'VEN001', 'DevCon Indonesia 2026',  'Annual developer conference.',            '2026-12-05 08:00:00', '2026-12-05 17:00:00', 'PUBLISHED'),
 ('EVT003', 'ACC003', 'CAT004', 'VEN002', 'Bandung Music Fest',     'Two-day outdoor music festival.',         '2027-01-15 14:00:00', '2027-01-16 23:00:00', 'PUBLISHED'),
 ('EVT004', 'ACC002', 'CAT003', 'VEN003', 'Data Workshop Surabaya', 'Hands-on SQL and Django workshop.',       '2027-02-10 09:00:00', '2027-02-10 16:00:00', 'DRAFT'),
 ('EVT005', 'ACC001', 'CAT001', 'VEN003', 'Acoustic Sunday',        'Past acoustic show.',                     '2026-10-11 16:00:00', '2026-10-11 20:00:00', 'COMPLETED');

INSERT INTO TicketType (typeId, eventId, sectionId, name, price, quota, saleStart, saleEnd, maxPerUser) VALUES
 ('TYP001', 'EVT001', 'SEC001', 'VIP',           750000, 100, '2026-10-01 00:00:00', '2026-12-20 17:00:00', 4),
 ('TYP002', 'EVT001', 'SEC002', 'Festival',      350000, 500, '2026-10-01 00:00:00', '2026-12-20 17:00:00', 6),
 ('TYP003', 'EVT001', 'SEC003', 'Tribune',       250000, 400, '2026-10-01 00:00:00', '2026-12-20 17:00:00', 6),
 ('TYP004', 'EVT002', 'SEC001', 'Premium Pass', 1500000, 100, '2026-09-15 00:00:00', '2026-12-04 23:59:00', 2),
 ('TYP005', 'EVT002', 'SEC003', 'Regular Pass',  600000, 400, '2026-09-15 00:00:00', '2026-12-04 23:59:00', 4),
 ('TYP006', 'EVT003', 'SEC004', 'VIP',           900000, 100, '2026-11-01 00:00:00', '2027-01-14 23:59:00', 4),
 ('TYP007', 'EVT003', 'SEC005', 'General',       300000, 800, '2026-11-01 00:00:00', '2027-01-14 23:59:00', 6),
 ('TYP008', 'EVT004', 'SEC007', 'Workshop Seat', 200000, 150, '2026-12-15 00:00:00', '2027-02-09 23:59:00', 1),
 ('TYP009', 'EVT005', 'SEC006', 'Front Row',     250000, 200, '2026-08-01 00:00:00', '2026-10-10 23:59:00', 4),
 ('TYP010', 'EVT005', 'SEC007', 'General',       150000, 600, '2026-08-01 00:00:00', '2026-10-10 23:59:00', 6);

COMMIT;
