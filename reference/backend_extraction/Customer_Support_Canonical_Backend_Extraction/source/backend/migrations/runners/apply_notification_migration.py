import os
from pathlib import Path
import psycopg2
from dotenv import load_dotenv

load_dotenv()

def apply_migration():
    direct_url = os.environ.get("DIRECT_URL")
    if not direct_url:
        print("DIRECT_URL not found in .env")
        return

    try:
        print(f"Connecting to database...")
        # Direct URL usually has the format postgresql://postgres.[project-ref]:[password]@[host]:[port]/postgres
        conn = psycopg2.connect(direct_url)
        cur = conn.cursor()

        migration_path = Path(__file__).resolve().parents[1] / "sql" / "app_notification_actions_migration.sql"
        if not migration_path.exists():
            migration_path = Path("app_notification_actions_migration.sql")
        if not os.path.exists(migration_path):
            print(f"Migration file {migration_path} not found")
            return

        with open(migration_path, "r", encoding="utf-8") as f:
            sql = f.read()

        print(f"Applying migration: {migration_path}")
        cur.execute(sql)
        conn.commit()
        print("Migration applied successfully!")

        cur.close()
        conn.close()
    except Exception as e:
        print(f"Migration failed: {e}")

if __name__ == "__main__":
    apply_migration()
