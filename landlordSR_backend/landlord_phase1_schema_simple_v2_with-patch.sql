-- LandLord Standalone Remastered
-- Phase 1 MVP database schema
-- PostgreSQL
--
-- This version follows the supplied Draw.io diagram:
--   * One tenant per tenancy (tenancy.tenant_id).
--   * No tenancy_tenants junction table.
--   * No managers, deposits, utilities, late fees, or subscription tables.
--
-- Run this script against an empty database.

-- BEGIN; -- if I am using flyway, I should remove this because Flyway automatically wraps each PostgreSQL migration script in its own transaction by default. Leaving manual BEGIN; and COMMIT; statements in the file interferes with Flyway's transaction management—PostgreSQL will warn that a transaction is already in progress, and your COMMIT; will end Flyway's transaction prematurely.

-- 1. Users and workspaces

CREATE TABLE users (
    user_id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    email            VARCHAR(255) NOT NULL UNIQUE,
    password_hash    VARCHAR(255) NOT NULL,
    first_name       VARCHAR(100) NOT NULL,
    last_name        VARCHAR(100) NOT NULL,
    date_of_birth    DATE,
    profile_pic_url  VARCHAR(2048),
    contact          VARCHAR(30) UNIQUE,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE workspaces (
    workspace_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    owner_id        BIGINT NOT NULL REFERENCES users(user_id),
    workspace_name  VARCHAR(150) NOT NULL,
    currency        VARCHAR(3) NOT NULL,
    timezone        VARCHAR(100) NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- 2. Properties and rental units

CREATE TABLE property (
    property_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    property_name     VARCHAR(150) NOT NULL,
    property_address  TEXT NOT NULL,
    workspace_id      BIGINT NOT NULL REFERENCES workspaces(workspace_id),
    created_at        TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE rental_unit (
    unit_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    unit_name    VARCHAR(100) NOT NULL,
    unit_status  VARCHAR(30) NOT NULL DEFAULT 'AVAILABLE'
        CHECK (unit_status IN (
            'AVAILABLE',
            'OCCUPIED',
            'UNDER_MAINTENANCE',
            'UNAVAILABLE'
        )),
    property_id  BIGINT NOT NULL REFERENCES property(property_id),
    created_at   TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_rental_unit_property_name UNIQUE (property_id, unit_name)
);

-- 3. Tenants and tenancies
-- MVP rule: one tenant is linked directly to each tenancy.
-- patched : the uppercase status problem.

CREATE TABLE tenants (
    tenant_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    workspace_id    BIGINT NOT NULL REFERENCES workspaces(workspace_id),
    first_name      VARCHAR(100) NOT NULL,
    last_name       VARCHAR(100) NOT NULL,
    nid             VARCHAR(30),
    contact         VARCHAR(30) NOT NULL,
    address         TEXT,
    marital_status  VARCHAR(20)
        CHECK (marital_status IN ('SINGLE', 'MARRIED', 'DIVORCED', 'WIDOWED')),
    occupation      VARCHAR(100),
    image_url       VARCHAR(2048),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_tenants_workspace_nid UNIQUE (workspace_id, nid)
);

CREATE TABLE tenancy (
    tenancy_id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    unit_id             BIGINT NOT NULL REFERENCES rental_unit(unit_id),
    tenant_id           BIGINT NOT NULL REFERENCES tenants(tenant_id),
    monthly_rent        NUMERIC(12, 2) NOT NULL CHECK (monthly_rent > 0),
    due_day             SMALLINT NOT NULL CHECK (due_day BETWEEN 1 AND 31),
    due_day_type        VARCHAR(30) NOT NULL DEFAULT 'DAY_OF_MONTH'
        CHECK (due_day_type IN ('DAY_OF_MONTH', 'LAST_DAY_OF_MONTH')),
    start_date          DATE NOT NULL,
    end_date            DATE,
    tenancy_status      VARCHAR(10) NOT NULL DEFAULT 'ACTIVE'
        CHECK (tenancy_status IN ('ACTIVE', 'ENDED')),
    termination_reason  TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_tenancy_dates
        CHECK (end_date IS NULL OR end_date >= start_date)
);

-- 4. Rent obligations
-- patched : the uppercase status problem.

CREATE TABLE rent_obligations (
    obligation_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenancy_id     BIGINT NOT NULL REFERENCES tenancy(tenancy_id),
    billing_month  DATE NOT NULL,
    amount_due     NUMERIC(12, 2) NOT NULL CHECK (amount_due > 0),
    due_date       DATE NOT NULL,
    status         VARCHAR(20) NOT NULL DEFAULT 'UNPAID'
        CHECK (status IN ('UNPAID', 'PARTIAL', 'PAID')),
    created_at     TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_obligation_tenancy_month UNIQUE (tenancy_id, billing_month),
    CONSTRAINT chk_billing_month_first_day
        CHECK (EXTRACT(DAY FROM billing_month) = 1)
);

-- 5. Payments and payment allocations
-- patched : the uppercase status problem.

CREATE TABLE payments (
    payment_id      BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    payment_date    DATE NOT NULL,
    payment_method  VARCHAR(50) NOT NULL,
    paid_amount     NUMERIC(12, 2) NOT NULL CHECK (paid_amount > 0),
    transaction_id  VARCHAR(150),
    receipt_no      VARCHAR(100) NOT NULL UNIQUE,
    status          VARCHAR(20) NOT NULL DEFAULT 'COMPLETED'
        CHECK (status IN ('COMPLETED', 'VOID')),
    tenancy_id      BIGINT NOT NULL REFERENCES tenancy(tenancy_id),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE payment_allocations (
    allocation_id    BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    payment_id       BIGINT NOT NULL REFERENCES payments(payment_id),
    obligation_id    BIGINT NOT NULL REFERENCES rent_obligations(obligation_id),
    allocated_amount NUMERIC(12, 2) NOT NULL CHECK (allocated_amount > 0),
    created_at       TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_payment_obligation UNIQUE (payment_id, obligation_id)
);

-- 6. Expenses

CREATE TABLE expenses (
    expense_id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    workspace_id     BIGINT NOT NULL REFERENCES workspaces(workspace_id),
    property_id      BIGINT NOT NULL REFERENCES property(property_id),
    unit_id          BIGINT REFERENCES rental_unit(unit_id),
    category         VARCHAR(100) NOT NULL,
    billing_month    DATE,
    amount           NUMERIC(12, 2) NOT NULL CHECK (amount > 0),
    expense_date     DATE NOT NULL,
    reference_number VARCHAR(150),
    description      TEXT,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chk_expense_billing_month_first_day
        CHECK (
            billing_month IS NULL
            OR EXTRACT(DAY FROM billing_month) = 1
        )
);

-- 7. Useful indexes for common lookups and joins.
-- Primary keys and UNIQUE constraints already create their own indexes.

CREATE INDEX idx_workspaces_owner_id
    ON workspaces(owner_id);

CREATE INDEX idx_property_workspace_id
    ON property(workspace_id);

CREATE INDEX idx_rental_unit_property_id
    ON rental_unit(property_id);

CREATE INDEX idx_tenants_workspace_id
    ON tenants(workspace_id);

CREATE INDEX idx_tenancy_unit_status
    ON tenancy(unit_id, tenancy_status);

CREATE INDEX idx_tenancy_tenant_id
    ON tenancy(tenant_id);

CREATE INDEX idx_rent_obligations_tenancy_due_date
    ON rent_obligations(tenancy_id, due_date);

CREATE INDEX idx_payments_tenancy_payment_date
    ON payments(tenancy_id, payment_date);

CREATE INDEX idx_payment_allocations_obligation_id
    ON payment_allocations(obligation_id);

CREATE INDEX idx_expenses_workspace_date
    ON expenses(workspace_id, expense_date);

CREATE INDEX idx_expenses_property_date
    ON expenses(property_id, expense_date);

-- patch 2:
-- (1) after CREATE TABLE tenancy:
CREATE UNIQUE INDEX uq_active_tenancy_per_unit
    ON tenancy (unit_id)
    WHERE tenancy_status = 'ACTIVE';

-- COMMIT; -- if I am using flyway, I should remove this because Flyway automatically wraps each PostgreSQL migration script in its own transaction by default. Leaving manual BEGIN; and COMMIT; statements in the file interferes with Flyway's transaction management—PostgreSQL will warn that a transaction is already in progress, and your COMMIT; will end Flyway's transaction prematurely.

-- IMPORTANT APPLICATION-LEVEL RULES
--
-- 1. Validate that a tenant, property, unit, tenancy, payment and expense
--    belong to the authenticated user's workspace. The simple foreign keys
--    above ensure referenced rows exist, but do not by themselves prove that
--    related rows belong to the same workspace.
--
-- 2. (Done. patched with a unique index) Before creating an ACTIVE tenancy, check that the unit has no other
--    overlapping ACTIVE tenancy. This MVP schema intentionally does not use
--    PostgreSQL exclusion constraints; perform this validation in a
--    transactional service. Consider concurrency protection before launch.
--
-- 3. When allocating a payment, validate that the payment and rent obligation
--    belong to the same tenancy, and that total allocations do not exceed the
--    payment amount or the remaining obligation amount. Do this in a
--    transaction in the application.
--
-- 4. (Done. patched with uppercase letter) Update an obligation's status (unpaid / partial / paid) based on its
--    allocations in the same transaction.
--
-- 5. Use void/reversal records or status changes for corrections; do not
--    physically delete financial history.
