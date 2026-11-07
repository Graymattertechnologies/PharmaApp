-- Pharmacy App Modular Monolith Database Schema (PostgreSQL)
-- Module 8: Outward Sales Report Scanning and Authoritative Inventory Batches

-- Core document persistence store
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
-- Preserves complete immutable audit history for all creations, line edits, status changes, and logical deletions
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

