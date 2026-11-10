import asyncio
import os
import sys

# Ensure backend root is on sys.path
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

if sys.platform == "win32":
    asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())

import psycopg


async def inspect():
    db_url = "postgresql://postgres:sravani@localhost:5432/pharmacy_db"
    conn = await psycopg.AsyncConnection.connect(db_url)
    async with conn.cursor() as cur:
        await cur.execute("""
            SELECT table_name 
            FROM information_schema.tables 
            WHERE table_schema = 'public' 
            ORDER BY table_name;
        """)
        tables = [row[0] for row in await cur.fetchall()]
        print("=== TABLES IN PUBLIC SCHEMA ===")
        print(tables)

        for t in tables:
            print(f"\n--- Table: {t} ---")
            await cur.execute(f'SELECT COUNT(*) FROM "{t}"')
            cnt = (await cur.fetchone())[0]
            print(f"Row count: {cnt}")

            await cur.execute("""
                SELECT column_name, data_type, is_nullable, column_default
                FROM information_schema.columns
                WHERE table_name = %s
                ORDER BY ordinal_position;
            """, [t])
            cols = await cur.fetchall()
            for c in cols:
                print(f"  {c[0]} ({c[1]}, nullable={c[2]}, default={c[3]})")

            # Foreign keys
            await cur.execute("""
                SELECT
                    kcu.column_name, 
                    ccu.table_name AS foreign_table_name,
                    ccu.column_name AS foreign_column_name 
                FROM 
                    information_schema.table_constraints AS tc 
                    JOIN information_schema.key_column_usage AS kcu
                      ON tc.constraint_name = kcu.constraint_name
                      AND tc.table_schema = kcu.table_schema
                    JOIN information_schema.constraint_column_usage AS ccu
                      ON ccu.constraint_name = tc.constraint_name
                      AND ccu.table_schema = tc.table_schema
                WHERE tc.constraint_type = 'FOREIGN KEY' AND tc.table_name=%s;
            """, [t])
            fks = await cur.fetchall()
            if fks:
                print("  Foreign Keys:")
                for fk in fks:
                    print(f"    {fk[0]} -> {fk[1]}({fk[2]})")

    await conn.close()


if __name__ == "__main__":
    asyncio.run(inspect())
