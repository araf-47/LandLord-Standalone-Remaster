# LandlordSR

**A rent management system for small landlords: properties, tenants, monthly rent, payments and expenses, kept in one place instead of a paper notebook.**

![PostgreSQL](https://img.shields.io/badge/PostgreSQL-4169E1?logo=postgresql&logoColor=white)
![Java](https://img.shields.io/badge/Java-ED8B00?logo=openjdk&logoColor=white)
![Spring Boot](https://img.shields.io/badge/Spring%20Boot-6DB33F?logo=springboot&logoColor=white)
![Database](https://img.shields.io/badge/database-phase%201%20done-brightgreen)
![Backend](https://img.shields.io/badge/backend-not%20started-lightgrey)
![License](https://img.shields.io/badge/license-MIT-blue)

> **Where things stand:** the Phase 1 database schema is finished and documented. The Spring Boot backend is the next step and hasn't been written yet. This README is honest about that, so you won't find fake "features" below.

***

## Table of contents

- [Why this exists](#why-this-exists)
- [Project status](#project-status)
- [What the system is meant to do](#what-the-system-is-meant-to-do)
- [Tech stack](#tech-stack)
- [The data model](#the-data-model)
- [How rent and payments work](#how-rent-and-payments-work)
- [Getting started](#getting-started)
- [Business rules the backend has to enforce](#business-rules-the-backend-has-to-enforce)
- [Design decisions](#design-decisions)
- [Known limitations](#known-limitations)
- [Repository layout](#repository-layout)
- [Roadmap](#roadmap)
- [Contributing](#contributing)
- [License](#license)

***

## Why this exists

Plenty of landlords still track rent in a notebook or a spreadsheet. That works until someone asks "who hasn't paid this month?" or "how much did Building A actually make last year?", and then it takes an afternoon to answer.

I'm building LandlordSR to fix that problem, and also to learn how a real Spring Boot application gets designed from the database up. So the schema came first. I drew it by hand in Draw.io, argued with it for a while, and turned it into a PostgreSQL migration. The backend gets built on top of that foundation.

If you're here to learn too, the schema is heavily explained in [`docs/database-guide.md`](docs/database-guide.md).

***

## Project status

| Part | State |
|---|---|
| Database design (Draw.io diagram) | Done |
| Phase 1 PostgreSQL schema | Done |
| Beginner-friendly schema guide | Done |
| Spring Boot backend | Not started |
| Authentication | Not started |
| Frontend | Not decided yet |

***

## What the system is meant to do

Phase 1 is deliberately small. It covers the core loop of being a landlord and nothing else.

- **Workspaces.** Every landlord gets a private workspace with its own currency and timezone. One user can own several.
- **Properties and units.** A property (a building) contains rentable units (flats, shops, rooms).
- **Tenants.** A directory of people, kept separate from the contracts they sign.
- **Tenancies.** A contract linking one tenant to one unit, with the rent amount, due day, start and end dates.
- **Monthly rent bills.** One bill per tenancy per month, created ahead of time so overdue rent is easy to find.
- **Payments.** Cash, bank or wallet payments, each with a receipt number. Wrong entries are voided, never deleted.
- **Payment allocation.** One payment can cover several months, and one month can be paid in several installments.
- **Expenses.** Repairs, utilities and so on, tied to a whole building or a single unit.

### Not in Phase 1 (on purpose)

Co-tenants, managers and staff roles, security deposits, utility billing, late fees and subscriptions. The schema leaves room for all of them, but building them now would slow everything down.

***

## Tech stack

| Layer | Choice |
|---|---|
| Database | PostgreSQL |
| Backend (planned) | Java + Spring Boot |
| Data access (planned) | Spring Data JPA / Hibernate |
| Migrations (planned) | Flyway |
| Diagramming | Draw.io, Mermaid |

***

## The data model

Ten tables, grouped into five zones.

```mermaid
erDiagram
    users ||--o{ workspaces : owns
    workspaces ||--o{ property : has
    workspaces ||--o{ tenants : has
    workspaces ||--o{ expenses : records
    property ||--o{ rental_unit : contains
    property ||--o{ expenses : incurs
    rental_unit |o--o{ expenses : "may incur"
    rental_unit ||--o{ tenancy : "rented via"
    tenants ||--o{ tenancy : signs
    tenancy ||--o{ rent_obligations : "bills monthly"
    tenancy ||--o{ payments : receives
    payments ||--o{ payment_allocations : "split into"
    rent_obligations ||--o{ payment_allocations : "paid by"

    users {
        bigint user_id PK
        varchar email UK
        varchar password_hash
    }
    workspaces {
        bigint workspace_id PK
        bigint owner_id FK
        varchar currency
        varchar timezone
    }
    property {
        bigint property_id PK
        bigint workspace_id FK
        varchar property_name
    }
    rental_unit {
        bigint unit_id PK
        bigint property_id FK
        varchar unit_name
        varchar unit_status
    }
    tenants {
        bigint tenant_id PK
        bigint workspace_id FK
        varchar nid
    }
    tenancy {
        bigint tenancy_id PK
        bigint unit_id FK
        bigint tenant_id FK
        numeric monthly_rent
        varchar tenancy_status
    }
    rent_obligations {
        bigint obligation_id PK
        bigint tenancy_id FK
        date billing_month
        numeric amount_due
        varchar status
    }
    payments {
        bigint payment_id PK
        bigint tenancy_id FK
        numeric paid_amount
        varchar receipt_no UK
        varchar status
    }
    payment_allocations {
        bigint allocation_id PK
        bigint payment_id FK
        bigint obligation_id FK
        numeric allocated_amount
    }
    expenses {
        bigint expense_id PK
        bigint workspace_id FK
        bigint property_id FK
        bigint unit_id FK
        numeric amount
    }
```

### What each table is for

| Zone | Table | What it holds |
|---|---|---|
| Identity | `users` | People who log in |
| Identity | `workspaces` | A landlord's private space; everything else hangs off it |
| Physical | `property` | A building |
| Physical | `rental_unit` | One rentable space inside a building |
| People | `tenants` | The people who rent (identity only, no rent details) |
| People | `tenancy` | The contract: who rents which unit, for how much, and when |
| Money in | `rent_obligations` | What is owed: one bill per month per tenancy |
| Money in | `payments` | What was actually received |
| Money in | `payment_allocations` | Which payment paid which bill, and how much |
| Money out | `expenses` | What the landlord spent |

***

## How rent and payments work

This is the part that looks over-engineered at first and turns out not to be. Three tables handle the money coming in:

- **`rent_obligations`** is the bill: "Karim owes 10,000 for January."
- **`payments`** is the cash: "Karim handed over 15,000 on Feb 6."
- **`payment_allocations`** is the link between them: "10,000 of that went to February, 5,000 to March."

Without that third table, a payment could only ever cover one bill and a bill could only ever be paid once. Real tenants don't behave like that.

| Event | Payment | Allocation | Result |
|---|---|---|---|
| Jan 4: pays 10,000 | P1 = 10,000 | P1 → Jan: 10,000 | Jan **paid** |
| Feb 6: pays 15,000 | P2 = 15,000 | P2 → Feb: 10,000, P2 → Mar: 5,000 | Feb **paid**, Mar **partial** |
| Mar 20: pays 5,000 | P3 = 5,000 | P3 → Mar: 5,000 | Mar **paid** |

What a bill still owes is simply:

```
amount_due  -  sum of allocations from payments that are not void
```

***

## Getting started

Right now "getting started" means getting the database running. There's nothing to launch yet.

### Prerequisites

- PostgreSQL 10 or newer (the schema uses identity columns)
- `psql`, or any SQL client that can run a script
- Docker, optional, if you'd rather not install PostgreSQL

### Option 1: local PostgreSQL

```bash
git clone https://github.com/YOUR_USERNAME/landlordsr.git
cd landlordsr

createdb landlordsr
psql -v ON_ERROR_STOP=1 -1 -d landlordsr -f database/landlord_phase1_schema_simple.sql
```

### Option 2: Docker

```bash
docker run --name landlordsr-db \
  -e POSTGRES_PASSWORD=postgres \
  -e POSTGRES_DB=landlordsr \
  -p 5432:5432 \
  -d postgres:16

psql -v ON_ERROR_STOP=1 -1 -h localhost -U postgres -d landlordsr \
  -f database/landlord_phase1_schema_simple.sql
```

### Check that it worked

```bash
psql -d landlordsr -c "\dt"
```

You should see ten tables: `users`, `workspaces`, `property`, `rental_unit`, `tenants`, `tenancy`, `rent_obligations`, `payments`, `payment_allocations` and `expenses`.

The script has no `BEGIN`/`COMMIT` of its own, because Flyway wraps each migration in a transaction. That's why the commands above use `-1` (run everything as one transaction) and `ON_ERROR_STOP` (stop at the first error): if anything fails you get an empty database rather than a half-built one. The script is meant to run against an **empty** database.

> **Using it with Flyway?** Once the backend exists, this file becomes the first migration: copy it to `backend/src/main/resources/db/migration/V1__phase1_schema.sql`. The name format matters (`V`, a version number, two underscores, a description), and the PostgreSQL module (`flyway-database-postgresql`) has to be on the classpath.

***

## Business rules the backend has to enforce

A `CHECK` constraint can only look at one row, so some rules can't live in the database. The schema file lists them at the bottom, and they're the first things the Spring Boot service layer needs to get right.

1. **Workspace isolation.** Every tenant, property, unit, tenancy, payment and expense must belong to the logged-in user's workspace. The foreign keys prove a row *exists*, not that it's *yours*. The workspace always comes from the authenticated session, never from the request body.
2. **No double-booking.** A unit can't have two ACTIVE tenancies at once. A partial unique index in the database is the safety net, but the service should still check first (for a friendly error), inside a transaction, and turn a violation into a clean 409. When swapping tenants, end the old tenancy before creating the new one.
3. **Valid allocations.** A payment and the bill it pays must belong to the same tenancy. Allocations can't add up to more than the payment, or to more than the bill.
4. **Bill status stays in sync.** After any allocation change, recompute `UNPAID` / `PARTIAL` / `PAID` in the same transaction.
5. **Never delete financial history.** Mistakes get corrected with status changes (`VOID`, `ENDED`), not `DELETE`.

Other things the application owns: calculating the real `due_date` (a due day of 31 in a 30-day month), keeping `unit_status` in sync with tenancies, validating currency and timezone values, and generating the monthly bills on a schedule.

***

## Design decisions

A few choices worth explaining, since they're the ones people ask about.

**Workspaces instead of a `user_id` on every table.** One person can run more than one business, and a manager role can be added later without touching the other tables.

**Tenants and tenancies are separate.** A tenant is a person. A tenancy is a contract. The same person can rent different units over the years, and each contract keeps its own rent and dates.

**Bills store their own `amount_due`.** It's a snapshot of the rent when the bill was created. If the rent goes up next July, last year's bills must not change.

**Void, don't delete.** A mistaken payment is marked `VOID` and stops counting. The record stays, so an old receipt number still leads somewhere.

**`NUMERIC(12, 2)` for money.** Never floating point. In Java that means `BigDecimal`.

**`billing_month` is always the first of the month.** A check constraint enforces it, so December can't sneak in twice as the 1st and the 17th.

**No cascading deletes.** The foreign keys use the default behaviour, which is to refuse to delete a parent that still has children. For financial data, that's the safe default.

**One active tenancy per unit, enforced by the database.** A partial unique index (`WHERE tenancy_status = 'ACTIVE'`) lets history pile up as `ENDED` rows but rejects a second `ACTIVE` one, even if two requests arrive at the same instant.

***

## Known limitations

Things I know about and have decided to live with for now, or still need to decide.

- **`payments.receipt_no` is globally unique.** That works if the system generates receipt numbers. It would clash if landlords typed their own.
- **No scheduled (future) tenancies.** Only one ACTIVE tenancy can exist per unit and there is no `PENDING` status, so the next tenant's contract can only be created after the current one has ended.
- **`due_day` is always required**, even when `due_day_type` is `LAST_DAY_OF_MONTH`, and nothing links the two columns.
- **`payment_method` and expense `category` are free text**, so "Cash" and "cash" are different values until the app restricts them.
- **No `updated_at` columns.** You can see when a row was created, not when it last changed.

***

## Repository layout

This is the layout I'm working towards. Adjust it if yours differs.

```
landlordsr/
├── database/
│   └── landlord_phase1_schema_simple.sql   # the Phase 1 migration
├── docs/
│   ├── database-schema-landlordSR-by-hand_drawio.xml   # the original Draw.io diagram
│   └── database-guide.md                   # the full beginner's guide to the schema
├── backend/                                # Spring Boot app (doesn't exist yet)
└── README.md
```

***

## Roadmap

- [x] Design the schema in Draw.io
- [x] Write the Phase 1 PostgreSQL migration
- [x] Write a beginner-friendly guide to the schema
- [ ] Spring Boot project setup with Flyway migrations
- [ ] Entities and repositories for all ten tables
- [ ] Registration, login and workspace creation
- [ ] Properties, units, tenants and tenancies
- [ ] Monthly rent bill generation
- [ ] Payments and allocations, with locking so two requests can't double-pay a bill
- [ ] Expenses and a monthly income and profit report
- [ ] Automated tests for the workspace isolation and payment rules
- [ ] Later: co-tenants, staff roles, deposits, utilities, late fees

***

## Contributing

This is a personal learning project, but feedback is very welcome, especially on the schema. If you spot a design problem, a missing constraint or a better way to model something, please open an issue.

If you want to send a pull request:

1. Fork the repo and create a branch.
2. Keep changes small and focused.
3. If you change the schema, update the guide in `docs/` too.
4. Open the pull request and explain *why*, not just what.

***

## License

Released under the [MIT License](LICENSE).

***

## Author

Built by **YOUR NAME**, [@YOUR_USERNAME](https://github.com/YOUR_USERNAME).

If this schema helped you understand how a rent system fits together, a star on the repo is always appreciated.
