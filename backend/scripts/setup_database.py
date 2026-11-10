"""Initialize or migrate the PostgreSQL persistence schema for the Pharmacy API."""

import asyncio
import os
from pathlib import Path
import asyncpg


async def main() -> None:
    dsn = os.getenv("POSTGRES_DSN", "")
    if not dsn:
        raise SystemExit(
            "POSTGRES_DSN is required, for example "
            "postgresql://postgres:postgres@localhost:5432/pharmacy_store_dev"
        )
    
    schema_file = Path(__file__).resolve().parent.parent / "schema.sql"
    if schema_file.exists():
        schema_sql = schema_file.read_text(encoding="utf-8")
    else:
        schema_sql = """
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
        """

    connection = await asyncpg.connect(dsn)
    try:
        await connection.execute(schema_sql)
        print("PostgreSQL schema successfully initialized from schema.sql")
    finally:
        await connection.close()


if __name__ == "__main__":
    asyncio.run(main())
