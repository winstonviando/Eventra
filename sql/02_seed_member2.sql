-- MEMBER 2 SEED DATA (PostgreSQL). Insert order respects foreign keys.
-- ID ranges (agreed to avoid clashes with Member 3):  Account 1-10 = organizers/staff (Member 2),
--                                                      Account 101+ = customers (Member 3).
BEGIN;

INSERT INTO "Category"(categoryId, name) VALUES
 (1,'Music Concert'),(2,'Conference'),(3,'Workshop'),(4,'Festival');

INSERT INTO "Venue"(venueId, name, address, city, capacity) VALUES
 (1,'Jakarta Convention Hall','Jl. Gatot Subroto No. 1','Jakarta',2000),
 (2,'Bandung Creative Arena','Jl. Asia Afrika No. 25','Bandung',1200),
 (3,'Surabaya Expo Center','Jl. Ahmad Yani No. 99','Surabaya',1500);

INSERT INTO "Section"(sectionId, venueId, name, capacity) VALUES
 (1,1,'VIP',200),(2,1,'Festival',1000),(3,1,'Tribune',800),
 (4,2,'VIP',150),(5,2,'General',1050),
 (6,3,'Front Row',300),(7,3,'General',1200);

-- Accounts for organizers (1-3) and gate staff (4-7)
INSERT INTO "Account"(accountId, fullName, email, phone, passwordHash, accountType, createdAt) VALUES
 (1,'Nusantara Live','org1@nusantaralive.id','081200000001','hash_org1','ORGANIZER','2026-09-01 09:00'),
 (2,'Tech Indo Events','org2@techindo.id','081200000002','hash_org2','ORGANIZER','2026-09-02 09:00'),
 (3,'Rumah Indie','org3@rumahindie.id','081200000003','hash_org3','ORGANIZER','2026-09-03 09:00'),
 (4,'Budi Santoso','budi@nusantaralive.id','081200000011','hash_stf1','STAFF','2026-09-05 10:00'),
 (5,'Siti Rahma','siti@nusantaralive.id','081200000012','hash_stf2','STAFF','2026-09-05 10:00'),
 (6,'Agus Pratama','agus@techindo.id','081200000013','hash_stf3','STAFF','2026-09-06 10:00'),
 (7,'Dewi Lestari','dewi@rumahindie.id','081200000014','hash_stf4','STAFF','2026-09-07 10:00');

INSERT INTO "Organizer"(organizerId, organizationName, taxId, verifiedStatus) VALUES
 (1,'PT Nusantara Live Entertainment','01.234.567.8-001.000','VERIFIED'),
 (2,'PT Tech Indo Events','02.345.678.9-002.000','VERIFIED'),
 (3,'Rumah Indie Collective','03.456.789.0-003.000','PENDING');

INSERT INTO "Staff"(staffId, organizerId, role) VALUES
 (4,1,'Gate Staff'),(5,1,'Gate Supervisor'),(6,2,'Gate Staff'),(7,3,'Gate Staff');

INSERT INTO "Event"(eventId, organizerId, categoryId, venueId, title, description, startDate, endDate, status) VALUES
 (1,1,1,1,'Indie Night Jakarta','Indie bands live in Jakarta.','2026-12-20 18:00','2026-12-20 23:00','PUBLISHED'),
 (2,2,2,1,'DevCon Indonesia 2026','Annual developer conference.','2026-12-05 08:00','2026-12-05 17:00','PUBLISHED'),
 (3,3,4,2,'Bandung Music Fest','Two-day outdoor music festival.','2027-01-15 14:00','2027-01-16 23:00','PUBLISHED'),
 (4,2,3,3,'Data Workshop Surabaya','Hands-on SQL and Django workshop.','2027-02-10 09:00','2027-02-10 16:00','DRAFT'),
 (5,1,1,3,'Acoustic Sunday','Past acoustic show.','2026-10-11 16:00','2026-10-11 20:00','COMPLETED');

INSERT INTO "TicketType"(typeId, eventId, sectionId, name, price, quota, saleStart, saleEnd, maxPerUser) VALUES
 (1,1,1,'VIP',750000,100,'2026-10-01 00:00','2026-12-20 17:00',4),
 (2,1,2,'Festival',350000,500,'2026-10-01 00:00','2026-12-20 17:00',6),
 (3,1,3,'Tribune',250000,400,'2026-10-01 00:00','2026-12-20 17:00',6),
 (4,2,1,'Premium Pass',1500000,100,'2026-09-15 00:00','2026-12-04 23:59',2),
 (5,2,3,'Regular Pass',600000,400,'2026-09-15 00:00','2026-12-04 23:59',4),
 (6,3,4,'VIP',900000,100,'2026-11-01 00:00','2027-01-14 23:59',4),
 (7,3,5,'General',300000,800,'2026-11-01 00:00','2027-01-14 23:59',6),
 (8,4,7,'Workshop Seat',200000,150,'2026-12-15 00:00','2027-02-09 23:59',1),
 (9,5,6,'Front Row',250000,200,'2026-08-01 00:00','2026-10-10 23:59',4),
 (10,5,7,'General',150000,600,'2026-08-01 00:00','2026-10-10 23:59',6);

-- Re-sync auto-increment counters after inserting explicit IDs
SELECT setval(pg_get_serial_sequence('"Account"','accountid'),   (SELECT MAX(accountId) FROM "Account"));
SELECT setval(pg_get_serial_sequence('"Category"','categoryid'), (SELECT MAX(categoryId) FROM "Category"));
SELECT setval(pg_get_serial_sequence('"Venue"','venueid'),       (SELECT MAX(venueId) FROM "Venue"));
SELECT setval(pg_get_serial_sequence('"Section"','sectionid'),   (SELECT MAX(sectionId) FROM "Section"));
SELECT setval(pg_get_serial_sequence('"Event"','eventid'),       (SELECT MAX(eventId) FROM "Event"));
SELECT setval(pg_get_serial_sequence('"TicketType"','typeid'),   (SELECT MAX(typeId) FROM "TicketType"));

COMMIT;
