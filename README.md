# EVENTRA – Event Ticketing Management System

**EVENTRA** is a full-stack database-driven web application built with **Python (Django)** and **SQL** for managing indie concerts, conferences, venue sections, section-based first-come-first-served ticket bookings, payment confirmations, and single-use gate check-ins.

---

## Table of Contents
1. [Project Overview](#project-overview)
2. [Key Features](#key-features)
3. [System Roles](#system-roles)
4. [Tech Stack](#tech-stack)
5. [Database Architecture (14 Tables)](#database-architecture-14-tables)
6. [Project Structure](#project-structure)
7. [Views & Triggers](#views--triggers)
7. [Setup and Installation](#setup-and-installation)
8. [Team Members & Division of Work](#team-members--division-of-work)

---

## Project Overview

EVENTRA solves common data redundancy and booking concurrency problems in event ticketing platforms by enforcing a normalized **3NF relational schema** across **14 tables**. Seating is managed strictly by venue section on a **first-come, first-served** basis without individual seat assignments, and every issued ticket is validated at the gate so it can be checked in **at most once**.

---

## Key Features

* **Event & Venue Management:** Organizers can create events, assign categories, configure venue sections, and define ticket tiers with dedicated quotas and pricing.
* **Live Catalog Browsing:** Customers can browse published events, filter by category or date, and view live remaining ticket quotas per section and ticket tier.
* **Section-Based Checkout & Payment:** Transactional ticket ordering verifies available section/tier quotas before issuing unique ticket codes upon payment confirmation.
* **Gate Check-In Validation:** Gate staff can validate ticket codes on-site, record check-in timestamps, update ticket status, and automatically reject duplicate or invalid scans.
* **Analytics & Revenue Dashboard:** Real-time organizer reporting covering gross sales, paid revenue, best-selling ticket tiers, section utilization, and staff check-in attendance rates.
* **Customer Ticket Portal:** Customers can view their purchased tickets, unique ticket codes, and full order/payment history.

---

## System Roles

All user roles inherit shared authentication and profile attributes from the `Account` superclass using a shared-primary-key specialization pattern:

* **Customer:** Browses events, places ticket orders, completes payments, and views issued tickets.
* **Organizer:** Creates and manages events, configures ticket tiers/quotas, and views revenue and attendance analytics.
* **Gate Staff:** Validates customer ticket codes at event entry gates and logs check-ins.

---

## Tech Stack

* **Backend:** Python 3, Django
* **Database:** MySQL 8.0
* **Frontend:** HTML5, CSS3, JavaScript (Django Templates)

---

## Database Architecture (14 Tables)

The relational schema is normalized to **Third Normal Form (3NF)** to eliminate insertion, update, and deletion anomalies:

1. `Account` *(Superclass: shared credentials and contact details)*
2. `Customer` *(Subclass of Account)*
3. `Organizer` *(Subclass of Account)*
4. `Staff` *(Subclass of Account)*
5. `Category` *(Event classifications)*
6. `Venue` *(Physical event locations)*
7. `Section` *(Venue seating/standing zones and capacities)*
8. `Event` *(Concert or conference details linked to Venue, Category, and Organizer)*
9. `TicketType` *(Tiered pricing, quotas, and section mapping per event)*
10. `Order` *(Customer booking header and status)*
11. `OrderItem` *(Line items with `UNIQUE(orderId, typeId)` constraint)*
12. `Payment` *(Transaction method, reference, and payment status linked 1:1 to Order)*
13. `Ticket` *(Issued tickets with unique `ticketCode` and status tracking)*
14. `CheckIn` *(Single-use gate validation log with `UNIQUE(ticketId)` constraint)*

---

### Design Documents

* [Entity Relationship Diagram (ERD)](ERD%20and%20Normalization/Eventra_ERD.jpeg)
* [Normalization: UNF to 3NF (Excel)](ERD%20and%20Normalization/Eventra_Normalization.xlsx)

## Project Structure

```text
eventra/
├── config/                     # Django project settings & root URLs
│   ├── settings.py
│   └── urls.py
├── core/                       # Main ticketing application (no models, no ORM)
│   ├── db.py                   # call(): runs CALL sp_...() and returns the result sets
│   ├── views_events.py         # Event catalog & creation views
│   ├── views_orders.py         # Checkout, payment & gate check-in views
│   ├── views_analytics.py      # Organizer dashboard & reporting views
│   └── urls.py
├── templates/
│   └── core/
│       ├── base.html           # Shared layout template
│       ├── browse_events.html  # Event catalog & live quota view
│       ├── create_event.html   # Organizer event creation form
│       ├── checkout.html       # Ticket ordering & payment screen
│       ├── gate_checkin.html   # Staff ticket validation screen
│       ├── dashboard.html      # Organizer analytics & revenue report
│       └── my_tickets.html     # Customer ticket & order history portal
├── sql/
│   ├── 01_schema.sql           # DDL: All 14 CREATE TABLE statements & constraints
│   ├── 02_seed_member2.sql     # DML: categories, venues, organizers, staff, events, ticket types
│   ├── 02_seed_member3.sql     # DML: customers, orders, payments, tickets, check-ins
│   ├── 03_views.sql            # Views read by the pages (dashboard reports, live ticket availability)
│   ├── 04_triggers.sql         # Triggers: business rules (quota, status changes, gate check-in, totals)
│   ├── queries_member1.sql     # Stored procedures: create order, pay, check in, cancel (Q1-Q4)
│   ├── 05_app_procedures.sql   # One stored procedure per page (all page data processing)
│   ├── queries_member2.sql     # Q5-Q7 (Q5/Q6 read from the views)
│   └── queries_member3.sql     # Q8-Q10B (read from the views)
├── init_db.py                  # Rebuilds the database from all files in sql/ (in the right order)
├── manage.py
└── requirements.txt

```

## Views & Triggers

**All data processing happens in MySQL. No ORM is used** (no Django models or migrations).
Each page calls exactly one stored procedure through `core/db.py` and only renders what it
returns. Validation of form input, parsing of dates and numbers, filters, totals, stock
status and the messages shown to the user are all done in SQL.

| Page | Procedure (`sql/05_app_procedures.sql` / `queries_member1.sql`) |
|---|---|
| Dashboard | `sp_dashboard(organizerId)` |
| Browse Events | `sp_browse_events(category, dateFrom, dateTo)` |
| Create Event | `sp_event_form_options()`, `sp_create_event(...)` |
| Checkout | `sp_checkout_options()`, `sp_create_order(customer, type, qty)` |
| Order page | `sp_order_detail(orderId)`, `sp_order_action(orderId, 'pay'/'cancel', method)` |
| Gate check-in | `sp_gate_page()`, `sp_check_in(code, staff)` |

**Views (`sql/03_views.sql`)**

| View | Used by |
|---|---|
| `vw_ticket_availability` | Browse Events, Checkout (remaining = tier quota and section capacity) |
| `vw_section_occupancy` | Q6 |
| `vw_event_financial_summary` | Dashboard (Q8), dashboard totals |
| `vw_ticket_type_rankings` | Dashboard (Q9) |
| `vw_event_attendance` | Dashboard (Q10A) |
| `vw_staff_checkins` | Dashboard (Q10B) |
| `vw_section_sales` | Dashboard |
| `vw_payment_methods` | Order page, `sp_pay_order` |

Every report view has an `organizerId` column, so the dashboard filter is a plain `WHERE organizerId = ?`.

**Triggers (`sql/04_triggers.sql`)**

| Table | Trigger | Rule |
|---|---|---|
| Event | before insert | new DRAFT/PUBLISHED events cannot start in the past |
| TicketType | before insert/update | section belongs to the event's venue, sales end before the event, quota ≥ tickets held |
| OrderItem | before insert | order PENDING, event PUBLISHED, sales window open, max per customer, tier quota, section capacity (rows locked: first come, first served) |
| OrderItem | before update | order lines cannot be changed |
| OrderItem | after insert/delete | keeps `Order.totalAmount` in sync |
| Order | before update | PENDING → PAID needs a SUCCESS payment; CANCELLED/EXPIRED are final; no cancel after check-in |
| Order | after update | PAID: issues one ticket per unit; CANCELLED: cancels tickets, refunds / fails the payment |
| Payment | before insert/update | SUCCESS amount = order total, `paidAt` set automatically, only SUCCESS can be REFUNDED |
| Ticket | before update | USED / CANCELLED tickets cannot change status |
| CheckIn | before insert | single-use gate validation (ticket, event, staff organizer) |
| CheckIn | after insert | ticket becomes USED |

The stored procedures in `queries_member1.sql` are the transaction entry points (locking and
ID generation); the triggers enforce the rules, so they also apply to data entered directly
in MySQL Workbench.

## Setup and Installation

Requires Python 3.10+ and MySQL 8.0.

1. Install the dependencies: `pip install -r requirements.txt`
2. Copy `.env.example` to `.env` and fill in your MySQL username and password.
3. Build the database: `python init_db.py` (this drops and recreates the `eventra` database)
4. Start the app: `python manage.py runserver`, then open http://127.0.0.1:8000/

Demo accounts for each role are listed on the login page.
