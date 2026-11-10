-- Migration 001: Create app_documents and sales_report_audit_log tables
-- Applied for Outward Sales Report Scanning & Modular Monolith architecture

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

