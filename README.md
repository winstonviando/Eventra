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
* **Database:** MySQL / PostgreSQL (Relational SQL with 3NF Normalization, Constraints & Transactions)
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
