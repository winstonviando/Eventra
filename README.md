# EVENTRA – Event Ticketing Management System

**EVENTRA** is a full-stack database-driven web application built with **Python (Django)** and **SQL** for managing indie concerts, conferences, venue sections, section-based first-come-first-served ticket bookings, payment confirmations, and single-use gate check-ins.

---

## Table of Contents
1. [Project Overview](#project-overview)
2. [Key Features](#key-features)
3. [Business Rules](#business-rules)
4. [End-to-End Workflow](#end-to-end-workflow)
5. [System Roles](#system-roles)
6. [Tech Stack](#tech-stack)
7. [Database Architecture (14 Tables)](#database-architecture-14-tables)
8. [Project Structure](#project-structure)
9. [Setup and Installation](#setup-and-installation)
10. [Team Members & Division of Work](#team-members--division-of-work)

---

## Project Overview

EVENTRA solves common data redundancy and booking concurrency problems in event ticketing platforms by enforcing a normalized **3NF relational schema** across **14 tables**. Seating is managed strictly by venue section on a **first-come, first-served** basis without individual seat assignments, and every issued ticket is validated at the gate so it can be checked in **at most once**.

### Problems Solved
- **Overselling:** Prevented by locking the ticket type and section during checkout so the first buyer wins.
- **Double Payment:** Only `PENDING` orders can be paid, and each order is strictly limited to one payment record.
- **Ticket Reuse:** Every ticket receives a unique code (e.g., `EVT001-3F9A1C2B`) and can be checked in at most once.
- **Repeated Data:** Normalized across 14 linked tables so every fact is stored once and updated in one place.

---

## Key Features

- **Event & Venue Management:** Organizers can create events, assign categories, configure venue sections, and define ticket tiers with dedicated quotas and pricing.
- **Live Catalog Browsing:** Customers can browse published events, filter by category or date, and view live remaining ticket quotas per section and ticket tier.
- **Section-Based Checkout & Payment:** Transactional ticket ordering verifies available section/tier quotas before issuing unique ticket codes upon payment confirmation.
- **Gate Check-In Validation:** Gate staff can validate ticket codes on-site, record check-in timestamps, update ticket status, and automatically reject duplicate or invalid scans.
- **Analytics & Revenue Dashboard:** Real-time organizer reporting covering gross sales, paid revenue, best-selling ticket tiers, section utilization, and staff check-in attendance rates.
- **Customer Ticket Portal:** Customers can view their purchased tickets, unique ticket codes, and full order/payment history.

---

## Business Rules

### Events, Venues & Sections
- Every event has one Organizer and one Category; Venue is optional.
- Events cannot start in the past and must end after their start time.
- Events are saved as `Draft` or `Published`; only `Published` events are visible to customers.
- Venues are split into uniquely named sections (e.g., `VIP`, `Festival`, `Tribune`), each with a fixed capacity greater than `0`.
- Each ticket type uses at most one section of the event's venue, and ticket sales must end before the event ends.

### Ordering, Payments & Check-In
- **Live Quota Calculation:** `Seats left = min(ticket quota left, section capacity left)`.
- **Order Constraints:** `PENDING` and `PAID` orders hold seats; canceling an order frees them. Orders respect the organizer's `maxPerUser` limit per ticket type.
- **Supported Payment Methods:** Bank Transfer, E-Wallet, Credit Card, or QRIS. Each payment stores a unique transaction reference.
- **Gate Staff Scope:** Gate staff work for a single organizer and can only validate/check in tickets for that organizer's events.
- **Ticket Lifecycle:** Issued tickets start as `Valid` and transition to `Used` once checked in; duplicate scans are rejected.

---

## End-to-End Workflow

1. **Organizer** creates an event and defines ticket types → saves `Event` + `TicketType`.
2. **Customer** browses published events → reads live remaining quota.
3. **Customer** chooses ticket type and quantity → locks quota and saves `PENDING` order.
4. **Customer** confirms payment → order becomes `PAID` and unique ticket codes are issued.
5. **Gate Staff** enters the ticket code at the gate → logs `CheckIn` and marks ticket `USED`.
6. **Organizer** opens the analytics dashboard → generates revenue and attendance reports.

---

## System Roles

All user roles inherit shared authentication and profile attributes from the `Account` superclass using a shared-primary-key specialization pattern:

- **Customer:** Browses events, places ticket orders, completes payments, and views issued tickets.
- **Organizer:** Creates and manages events, configures ticket tiers/quotas, and views revenue and attendance analytics.
- **Gate Staff:** Works for one organizer, validates customer ticket codes at event entry gates, and logs check-ins.

---

## Tech Stack

- **Backend:** Python 3, Django
- **Database:** MySQL / PostgreSQL (Relational SQL with 3NF Normalization, Constraints & Transactions)
- **Frontend:** HTML5, CSS3, JavaScript (Django Templates)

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

### Normalization Summary (UNF → 3NF)
- **UNF:** One wide booking log with 49 columns containing repeating ticket groups and duplicated customer/event/venue data.
- **1NF:** Atomic values, one row per ticket line, with keys identifying each row.
- **2NF:** Partial dependencies removed—event, ticket type, and venue facts no longer depend on part of the key (`Order`, `TicketType`, `OrderItem`, `Ticket`).
- **3NF:** Transitive dependencies removed—`Organizer`, `Category`, `Venue`, and `Section` are separated into their own tables, and `Account` serves as the shared superclass for `Customer`, `Organizer`, and `Staff`.

---

## Project Structure

```text
eventra/
├── config/                     # Django project settings & root URLs
│   ├── settings.py
│   └── urls.py
├── core/                       # Main ticketing application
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
│   ├── 02_seed.sql             # DML: Sample data across all entities
│   └── queries.sql             # 10 core transactional, inventory & analytical queries
├── manage.py
└── requirements.txt
```

---

## Setup and Installation

*(Add your local setup commands, environment variables, and database migration steps here.)*

---

## Team Members & Division of Work

- **Aliansky Winston V**
- **Renjiro**
- **Nizar Ramadhan**
