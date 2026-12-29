-- Pharmacy store backend schema (PostgreSQL 13+).
-- Run with: python scripts/init_db.py

-- Core document persistence store (M3/M4/M7/M8)
CREATE TABLE IF NOT EXISTS app_documents (
    collection TEXT NOT NULL,
    document_id TEXT NOT NULL,
    payload JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (collection, document_id)
);

CREATE INDEX IF NOT EXISTS app_documents_collection_idx ON app_documents(collection);
CREATE INDEX IF NOT EXISTS app_documents_payload_gin_idx ON app_documents USING GIN(payload);

-- Dedicated Audit Trail Table for Outward Sales Reports
CREATE TABLE IF NOT EXISTS sales_report_audit_log (
    audit_id TEXT PRIMARY KEY,
    report_id TEXT NOT NULL,
    store_id TEXT NOT NULL DEFAULT 'main_store',
    action TEXT NOT NULL,
    performed_by TEXT NOT NULL,
    performed_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    details TEXT,
    previous_state JSONB,
    new_state JSONB
);

CREATE INDEX IF NOT EXISTS sales_report_audit_report_idx ON sales_report_audit_log(report_id);
CREATE INDEX IF NOT EXISTS sales_report_audit_store_idx ON sales_report_audit_log(store_id);
CREATE INDEX IF NOT EXISTS sales_report_audit_performed_at_idx ON sales_report_audit_log(performed_at DESC);

CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    full_name TEXT NOT NULL DEFAULT '',
    email_normalized TEXT UNIQUE,
    phone_e164 TEXT UNIQUE,
    password_hash TEXT,
    role TEXT NOT NULL DEFAULT 'SHOP_OWNER',
    status TEXT NOT NULL DEFAULT 'ACTIVE',
    must_change_password BOOLEAN NOT NULL DEFAULT FALSE,
    owner_store_id UUID,
    language TEXT,
    plan TEXT,
    plan_started_at TIMESTAMPTZ,
    plan_expires_at TIMESTAMPTZ,
    plan_payment_status TEXT,
    profile_image TEXT,
    phone_verified_at TIMESTAMPTZ,
    email_verified_at TIMESTAMPTZ,
    profile_completed_at TIMESTAMPTZ,
    onboarding_completed_at TIMESTAMPTZ,
    last_login_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    store_id UUID,
    refresh_token_hash TEXT NOT NULL UNIQUE,
    token_family_id TEXT NOT NULL,
    device_label TEXT,
    expires_at TIMESTAMPTZ NOT NULL,
    revoked_at TIMESTAMPTZ,
    last_used_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS sessions_user_idx ON sessions (user_id);

CREATE TABLE IF NOT EXISTS shops (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    shop_name TEXT NOT NULL,
    owner_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    address JSONB NOT NULL DEFAULT '{}'::jsonb,
    phone_e164 TEXT,
    email_normalized TEXT,
    licence_details JSONB,
    payment_settings JSONB NOT NULL DEFAULT '{}'::jsonb,
    status TEXT NOT NULL DEFAULT 'ACTIVE',
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS shops_owner_idx ON shops (owner_user_id);

CREATE TABLE IF NOT EXISTS inventory_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    store_id UUID NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    medicine_name TEXT NOT NULL,
    barcode TEXT NOT NULL,
    batch_number TEXT NOT NULL,
    expiry_date TIMESTAMPTZ,
    quantity INTEGER NOT NULL DEFAULT 0,
    selling_price DOUBLE PRECISION NOT NULL DEFAULT 0,
    reorder_level INTEGER NOT NULL DEFAULT 10,
    created_by UUID,
    archived BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS inventory_store_barcode_batch_idx
    ON inventory_items (store_id, barcode, batch_number);
CREATE INDEX IF NOT EXISTS inventory_store_idx ON inventory_items (store_id);

CREATE TABLE IF NOT EXISTS stock_movements (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    store_id UUID NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    item_id UUID NOT NULL REFERENCES inventory_items(id) ON DELETE CASCADE,
    movement_type TEXT NOT NULL,
    quantity INTEGER NOT NULL,
    reason TEXT,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS customers (
    id VARCHAR(64) PRIMARY KEY,
    store_id VARCHAR(128) NOT NULL,
    name TEXT NOT NULL,
    phone TEXT,
    balance DOUBLE PRECISION NOT NULL DEFAULT 0,
    created_by TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE customers ADD COLUMN IF NOT EXISTS phone TEXT;
ALTER TABLE customers ADD COLUMN IF NOT EXISTS balance DOUBLE PRECISION NOT NULL DEFAULT 0;
ALTER TABLE customers ADD COLUMN IF NOT EXISTS created_by TEXT;
DO $$
BEGIN
    ALTER TABLE customers ALTER COLUMN honorific SET DEFAULT TRUE;
    ALTER TABLE customers ALTER COLUMN whatsapp_same SET DEFAULT FALSE;
    ALTER TABLE customers ALTER COLUMN reminder_language SET DEFAULT 'te';
    ALTER TABLE customers ALTER COLUMN whatsapp_consent SET DEFAULT FALSE;
    ALTER TABLE customers ALTER COLUMN delivers_to_home SET DEFAULT FALSE;
    ALTER TABLE customers ALTER COLUMN opening_udhaar_balance SET DEFAULT 0;
    ALTER TABLE customers ALTER COLUMN archived SET DEFAULT FALSE;
EXCEPTION WHEN OTHERS THEN NULL;
END $$;
CREATE INDEX IF NOT EXISTS customers_store_idx ON customers (store_id);

CREATE TABLE IF NOT EXISTS customer_payments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    store_id UUID NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    customer_id TEXT NOT NULL,
    amount DOUBLE PRECISION NOT NULL,
    note TEXT,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS bills (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    store_id UUID NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    invoice_number TEXT NOT NULL UNIQUE,
    customer_id TEXT,
    customer_name TEXT,
    customer_phone TEXT,
    items JSONB NOT NULL DEFAULT '[]'::jsonb,
    subtotal DOUBLE PRECISION NOT NULL DEFAULT 0,
    discount DOUBLE PRECISION NOT NULL DEFAULT 0,
    tax_percent DOUBLE PRECISION NOT NULL DEFAULT 0,
    tax DOUBLE PRECISION NOT NULL DEFAULT 0,
    total DOUBLE PRECISION NOT NULL DEFAULT 0,
    paid_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
    due_amount DOUBLE PRECISION NOT NULL DEFAULT 0,
    payment_status TEXT NOT NULL DEFAULT 'PAID',
    payment_method TEXT NOT NULL DEFAULT 'CASH',
    notes TEXT,
    batch_number TEXT,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS bills_store_created_idx ON bills (store_id, created_at DESC);

-- Bill payments (from PR #15): every payment against a bill is a ledger row,
-- so part payments and reversals keep their history and the bill's paid/due
-- is always recalculated from the ledger.
ALTER TABLE customer_payments ALTER COLUMN customer_id DROP NOT NULL;
ALTER TABLE customer_payments ADD COLUMN IF NOT EXISTS bill_id UUID;
ALTER TABLE customer_payments ADD COLUMN IF NOT EXISTS mode TEXT NOT NULL DEFAULT 'CASH';
ALTER TABLE customer_payments ADD COLUMN IF NOT EXISTS reference TEXT;
ALTER TABLE customer_payments ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'SUCCESS';
ALTER TABLE customer_payments ADD COLUMN IF NOT EXISTS idempotency_key TEXT;
ALTER TABLE customer_payments ADD COLUMN IF NOT EXISTS reversed_at TIMESTAMPTZ;
ALTER TABLE customer_payments ADD COLUMN IF NOT EXISTS reversal_reason TEXT;
CREATE INDEX IF NOT EXISTS customer_payments_bill_idx ON customer_payments (bill_id, created_at);
CREATE UNIQUE INDEX IF NOT EXISTS customer_payments_idempotency_idx
    ON customer_payments (store_id, idempotency_key) WHERE idempotency_key IS NOT NULL;
ALTER TABLE bills ADD COLUMN IF NOT EXISTS customer_address JSONB NOT NULL DEFAULT '{}'::jsonb;

-- Master catalogue (from PR #15): the shared product list every shop can
-- search and copy medicines from. Loaded from backend/data/master_catalog.csv.
CREATE TABLE IF NOT EXISTS catalog_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    category TEXT NOT NULL,
    name TEXT NOT NULL,
    barcode TEXT,
    default_price DOUBLE PRECISION NOT NULL DEFAULT 0,
    reorder_level INTEGER NOT NULL DEFAULT 10,
    unit TEXT NOT NULL DEFAULT 'pack',
    prescription_required BOOLEAN NOT NULL DEFAULT FALSE,
    notes TEXT NOT NULL DEFAULT '',
    manufacturer TEXT NOT NULL DEFAULT '',
    composition TEXT NOT NULL DEFAULT '',
    dosage_form TEXT NOT NULL DEFAULT '',
    pack TEXT NOT NULL DEFAULT '',
    source TEXT NOT NULL DEFAULT '',
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS catalog_items_barcode_idx
    ON catalog_items (barcode) WHERE barcode IS NOT NULL;
CREATE INDEX IF NOT EXISTS catalog_items_category_idx ON catalog_items (category);
CREATE INDEX IF NOT EXISTS catalog_items_name_idx ON catalog_items (lower(name));
-- Prefix search (lower(name) LIKE 'glycomet%') used when matching bill lines.
CREATE INDEX IF NOT EXISTS catalog_items_name_prefix_idx ON catalog_items (lower(name) text_pattern_ops);
CREATE INDEX IF NOT EXISTS catalog_items_composition_idx ON catalog_items (lower(composition));

CREATE TABLE IF NOT EXISTS barcode_lookup_cache (
    code TEXT PRIMARY KEY,
    payload JSONB NOT NULL DEFAULT '{}'::jsonb,
    fetched_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS barcode_lookup_cache_fetched_idx
    ON barcode_lookup_cache (fetched_at DESC);
-- end of PR #15 billing/catalogue tables

CREATE TABLE IF NOT EXISTS prescriptions (
    id VARCHAR(64) PRIMARY KEY,
    store_id VARCHAR(128) NOT NULL DEFAULT '',
    shop_id TEXT,
    customer_id VARCHAR(64),
    patient_name TEXT,
    patient_phone TEXT,
    medicine_name TEXT,
    quantity INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'pending',
    notes TEXT,
    created_by TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE prescriptions ADD COLUMN IF NOT EXISTS shop_id TEXT;
ALTER TABLE prescriptions ADD COLUMN IF NOT EXISTS patient_name TEXT;
ALTER TABLE prescriptions ADD COLUMN IF NOT EXISTS patient_phone TEXT;
ALTER TABLE prescriptions ADD COLUMN IF NOT EXISTS medicine_name TEXT;
ALTER TABLE prescriptions ADD COLUMN IF NOT EXISTS quantity INTEGER NOT NULL DEFAULT 1;
ALTER TABLE prescriptions ADD COLUMN IF NOT EXISTS created_by TEXT;
DO $$
BEGIN
    ALTER TABLE prescriptions ALTER COLUMN customer_id DROP NOT NULL;
    ALTER TABLE prescriptions ALTER COLUMN photo_upload_enabled SET DEFAULT FALSE;
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

CREATE TABLE IF NOT EXISTS notifications (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    store_id UUID,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    type TEXT NOT NULL DEFAULT 'SYSTEM',
    is_read BOOLEAN NOT NULL DEFAULT FALSE,
    read_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS notifications_user_idx ON notifications (user_id, created_at DESC);
-- What an alert opens (a bill, a ticket, the Low stock page...).
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS link_type TEXT;
ALTER TABLE notifications ADD COLUMN IF NOT EXISTS link_id TEXT;
-- Alert switches: {"enabled": true, "sounds": true, "types": {"bills": false}}
ALTER TABLE users ADD COLUMN IF NOT EXISTS notification_prefs JSONB;
-- Alerts the server already sent by itself, so each one is sent once.
CREATE TABLE IF NOT EXISTS alert_log (
    store_id TEXT NOT NULL,
    alert_key TEXT NOT NULL,
    sent_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (store_id, alert_key)
);
-- Medicines the owner was told are low; removed once the stock recovers.
CREATE TABLE IF NOT EXISTS low_stock_alerts (
    store_id TEXT NOT NULL,
    product_id TEXT NOT NULL,
    low_since TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (store_id, product_id)
);

CREATE TABLE IF NOT EXISTS issues (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    store_id UUID,
    created_by UUID NOT NULL,
    created_by_role TEXT,
    created_by_name TEXT,
    category TEXT NOT NULL DEFAULT 'OTHER',
    title TEXT NOT NULL,
    description TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'OPEN',
    admin_notes TEXT,
    resolution_note TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS email_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    template TEXT NOT NULL,
    recipient_email TEXT NOT NULL DEFAULT '',
    recipient_name TEXT,
    recipient_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    store_id UUID,
    subject TEXT NOT NULL DEFAULT '',
    body_preview TEXT,
    body_text TEXT,
    status TEXT NOT NULL DEFAULT 'PENDING',
    error_message TEXT,
    provider TEXT NOT NULL DEFAULT 'smtp',
    is_action_required BOOLEAN NOT NULL DEFAULT FALSE,
    sent_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS email_logs_recipient_idx ON email_logs (recipient_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS email_logs_store_idx ON email_logs (store_id, created_at DESC);
CREATE INDEX IF NOT EXISTS email_logs_status_idx ON email_logs (status, created_at DESC);

CREATE TABLE IF NOT EXISTS audit_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_user_id UUID,
    actor_role TEXT,
    action TEXT NOT NULL,
    target_type TEXT,
    target_id TEXT,
    store_id UUID,
    result TEXT NOT NULL DEFAULT 'SUCCESS',
    ip_address TEXT,
    request_id TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS audit_actor_idx ON audit_logs (actor_user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS invitations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    store_id UUID,
    email_normalized TEXT,
    phone_e164 TEXT,
    token_hash TEXT NOT NULL,
    role TEXT NOT NULL DEFAULT 'SHOP_OWNER',
    attempts INTEGER NOT NULL DEFAULT 0,
    expires_at TIMESTAMPTZ,
    used_at TIMESTAMPTZ,
    revoked_at TIMESTAMPTZ,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS suppliers (
    id VARCHAR(64) PRIMARY KEY,
    store_id VARCHAR(128) NOT NULL,
    name TEXT NOT NULL,
    contact_name TEXT,
    phone TEXT,
    email TEXT,
    gstin TEXT,
    address JSONB NOT NULL DEFAULT '{}'::jsonb,
    status TEXT NOT NULL DEFAULT 'ACTIVE',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE suppliers ADD COLUMN IF NOT EXISTS status TEXT NOT NULL DEFAULT 'ACTIVE';
CREATE INDEX IF NOT EXISTS suppliers_store_idx ON suppliers (store_id);

CREATE TABLE IF NOT EXISTS purchase_orders (
    id VARCHAR(64) PRIMARY KEY,
    store_id VARCHAR(128) NOT NULL,
    supplier_id VARCHAR(64),
    po_number TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'ORDERED',
    expected_date TEXT,
    notes TEXT,
    total DOUBLE PRECISION NOT NULL DEFAULT 0,
    created_by UUID,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
ALTER TABLE purchase_orders ADD COLUMN IF NOT EXISTS expected_date TEXT;
ALTER TABLE purchase_orders ADD COLUMN IF NOT EXISTS total DOUBLE PRECISION NOT NULL DEFAULT 0;
ALTER TABLE purchase_orders ADD COLUMN IF NOT EXISTS created_by UUID;
CREATE INDEX IF NOT EXISTS purchase_orders_store_idx ON purchase_orders (store_id);

CREATE TABLE IF NOT EXISTS purchase_order_items (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    purchase_order_id VARCHAR(64) NOT NULL,
    medicine_name TEXT NOT NULL,
    barcode TEXT,
    batch_number TEXT,
    quantity INTEGER NOT NULL DEFAULT 0,
    unit_cost DOUBLE PRECISION NOT NULL DEFAULT 0,
    expiry_date TEXT
);

ALTER TABLE stock_movements ADD COLUMN IF NOT EXISTS client_ref TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS stock_movements_client_ref_idx
    ON stock_movements (store_id, client_ref) WHERE client_ref IS NOT NULL;

-- Existing inventory predates the stock ledger; record its current quantity once
-- as the opening balance so movement history reconciles with on-hand stock.
INSERT INTO stock_movements
    (store_id, item_id, movement_type, quantity, reason, created_by, client_ref, created_at)
SELECT
    item.store_id,
    item.id,
    'IN',
    item.quantity,
    'Opening stock baseline reconciled from existing inventory',
    item.created_by,
    'opening-stock:' || item.id::text,
    item.created_at
FROM inventory_items AS item
WHERE item.quantity > 0
  AND NOT EXISTS (
      SELECT 1
      FROM stock_movements AS movement
      WHERE movement.item_id = item.id
  );

-- M13 customer orders: a medicine can be handed over on its own ("collected") while the
-- rest of the order is still on the way, or dropped on its own ("cancelled"). special_order_items is created by the ORM in
-- scripts.init_db, so this only updates the status rule on databases that already have it.
DO $$
BEGIN
  IF to_regclass('special_order_items') IS NOT NULL THEN
    ALTER TABLE special_order_items DROP CONSTRAINT IF EXISTS ck_special_order_items_status;
    ALTER TABLE special_order_items ADD CONSTRAINT ck_special_order_items_status
      CHECK (status IN ('ordered', 'arrived', 'verified', 'delayed', 'collected', 'cancelled'));
  END IF;
END $$;

-- Customer address fields (Module 8). crm_customers is created by the ORM in scripts.init_db, which
-- only creates missing tables, so databases created before these columns existed get them here.
DO $$
BEGIN
  IF to_regclass('crm_customers') IS NOT NULL THEN
    ALTER TABLE crm_customers ADD COLUMN IF NOT EXISTS house_no VARCHAR(80);
    ALTER TABLE crm_customers ADD COLUMN IF NOT EXISTS street_area VARCHAR(160);
    ALTER TABLE crm_customers ADD COLUMN IF NOT EXISTS village_town VARCHAR(120);
    ALTER TABLE crm_customers ADD COLUMN IF NOT EXISTS city VARCHAR(100);
    ALTER TABLE crm_customers ADD COLUMN IF NOT EXISTS pin_code VARCHAR(12);
  END IF;
END $$;

-- One stock list: the batch ledger (batches / stock_transactions / stock_balances) is the only
-- place stock is kept. Every in/out action (New Bill, supplier bills, purchase-order receipts,
-- sales registers, manual adjustments, stock counts) writes here, keyed by the shop's real id.
-- Shop ids are UUIDs (36 chars), so the ledger's 32-char columns are widened to 64.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['batches','stock_transactions','stock_balances','inventory_thresholds','audit_sessions','audit_count_items'] LOOP
    IF to_regclass(t) IS NOT NULL THEN
      EXECUTE format('ALTER TABLE %I ALTER COLUMN store_id TYPE VARCHAR(64)', t);
    END IF;
  END LOOP;
  IF to_regclass('stock_transactions') IS NOT NULL THEN
    ALTER TABLE stock_transactions ALTER COLUMN created_by TYPE VARCHAR(64);
  END IF;
END $$;

-- Per-shop medicine details for the ledger (the ledger itself only stores ids and quantities).
CREATE TABLE IF NOT EXISTS stock_products (
  store_id VARCHAR(64) NOT NULL,
  product_id VARCHAR(32) NOT NULL,
  name VARCHAR(160) NOT NULL,
  barcode VARCHAR(80),
  base_unit VARCHAR(32) NOT NULL DEFAULT 'TABLET',
  selling_price NUMERIC(10, 2) NOT NULL DEFAULT 0,
  archived BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (store_id, product_id)
);
CREATE INDEX IF NOT EXISTS idx_stock_products_name ON stock_products (store_id, lower(name));

-- Today dashboard & reports (M11). Same as alembic 0001/0002, so a database set up
-- with scripts/init_db.py has them too.
CREATE TABLE IF NOT EXISTS dashboard_task_state (
  store_id VARCHAR(64) NOT NULL,
  task_key TEXT NOT NULL,
  status TEXT NOT NULL,
  snoozed_until DATE,
  acted_by TEXT NOT NULL DEFAULT '',
  acted_at TIMESTAMPTZ NOT NULL,
  idempotency_key TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_store_task UNIQUE (store_id, task_key),
  CONSTRAINT uq_store_idempotency UNIQUE (store_id, idempotency_key)
);

CREATE TABLE IF NOT EXISTS daily_store_summaries (
  store_id VARCHAR(64) NOT NULL,
  summary_date DATE NOT NULL,
  total_sales_amount NUMERIC(12, 2) NOT NULL DEFAULT 0,
  total_purchases_amount NUMERIC(12, 2) NOT NULL DEFAULT 0,
  udhaar_collected_amount NUMERIC(12, 2) NOT NULL DEFAULT 0,
  udhaar_issued_amount NUMERIC(12, 2) NOT NULL DEFAULT 0,
  expired_stock_value NUMERIC(12, 2) NOT NULL DEFAULT 0,
  low_stock_sku_count INTEGER NOT NULL DEFAULT 0,
  idempotency_key TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uq_store_summary_date UNIQUE (store_id, summary_date),
  CONSTRAINT uq_store_summary_idempotency UNIQUE (store_id, idempotency_key)
);

-- Support tickets (M12). Same as app/modules/offline_sync_reliability/ticket_store.py.
CREATE SEQUENCE IF NOT EXISTS ticket_number_seq START 1001;
CREATE TABLE IF NOT EXISTS tickets (
    id UUID PRIMARY KEY,
    ticket_number TEXT NOT NULL UNIQUE,
    store_id TEXT NOT NULL,
    created_by_user_id TEXT NOT NULL,
    client_request_id TEXT NOT NULL,
    subject TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    category TEXT NOT NULL DEFAULT 'OTHER',
    priority TEXT NOT NULL DEFAULT 'NORMAL',
    status TEXT NOT NULL DEFAULT 'OPEN',
    related_operation_id TEXT,
    related_module TEXT,
    resolution_note TEXT,
    assigned_to_user_id TEXT,
    last_activity_by TEXT NOT NULL DEFAULT 'USER',
    last_activity_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    resolved_at TIMESTAMPTZ,
    closed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_ticket_client_request UNIQUE (store_id, created_by_user_id, client_request_id)
);
CREATE INDEX IF NOT EXISTS idx_tickets_store_updated ON tickets (store_id, updated_at DESC);
-- When the shop last opened the ticket, for its "new reply" badges.
ALTER TABLE tickets ADD COLUMN IF NOT EXISTS shop_seen_at TIMESTAMPTZ;
CREATE TABLE IF NOT EXISTS ticket_events (
    id UUID PRIMARY KEY,
    ticket_id UUID NOT NULL REFERENCES tickets(id) ON DELETE CASCADE,
    store_id TEXT NOT NULL,
    type TEXT NOT NULL,
    visibility TEXT NOT NULL DEFAULT 'PUBLIC',
    author_role TEXT NOT NULL DEFAULT 'USER',
    author_user_id TEXT,
    author_name TEXT,
    by_viewer BOOLEAN NOT NULL DEFAULT TRUE,
    body TEXT,
    from_status TEXT,
    to_status TEXT,
    attachment_ids TEXT[] NOT NULL DEFAULT '{}',
    meta JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_ticket_events_ticket ON ticket_events (ticket_id, created_at);
CREATE TABLE IF NOT EXISTS ticket_attachments (
    id UUID PRIMARY KEY,
    ticket_id UUID REFERENCES tickets(id) ON DELETE CASCADE,
    store_id TEXT,
    file_name TEXT NOT NULL,
    content_type TEXT NOT NULL,
    size INTEGER NOT NULL,
    data BYTEA NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Plans the Super Admin edits. Same as app/modules/plans/service.py, which also
-- adds the starter plans when the server starts.
CREATE TABLE IF NOT EXISTS subscription_plans (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    price_inr INTEGER NOT NULL DEFAULT 0 CHECK (price_inr >= 0),
    duration_days INTEGER NOT NULL CHECK (duration_days > 0),
    features JSONB NOT NULL DEFAULT '[]'::jsonb,
    max_medicines INTEGER CHECK (max_medicines > 0),
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_subscription_plans_name ON subscription_plans (lower(name));
