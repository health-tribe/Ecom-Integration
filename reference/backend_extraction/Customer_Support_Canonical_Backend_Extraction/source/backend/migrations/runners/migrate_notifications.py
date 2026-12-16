import os
import psycopg2
from dotenv import load_dotenv

load_dotenv()

SUPABASE_URL = os.environ.get("SUPABASE_URL", "")
PROJECT_REF = SUPABASE_URL.replace("https://", "").replace(".supabase.co", "")
DB_PASSWORD = os.environ.get("SUPABASE_DB_PASSWORD", "")

def get_connection():
    if not DB_PASSWORD:
        raise ValueError("Missing SUPABASE_DB_PASSWORD in .env")
    conn_str = f"postgresql://postgres.{PROJECT_REF}:{DB_PASSWORD}@aws-0-ap-south-1.pooler.supabase.com:6543/postgres"
    return psycopg2.connect(conn_str)

def migrate():
    print("Connecting to Supabase PostgreSQL...")
    conn = get_connection()
    conn.autocommit = True
    cur = conn.cursor()

    print("Checking if actor_id column exists in notifications...")
    cur.execute("""
        SELECT column_name 
        FROM information_schema.columns 
        WHERE table_name='notifications' AND column_name='actor_id';
    """)
    if cur.fetchone():
        print("Column actor_id already exists.")
    else:
        print("Adding actor_id column to notifications...")
        cur.execute("ALTER TABLE public.notifications ADD COLUMN actor_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL;")
        print("Done.")

    cur.close()
    conn.close()

if __name__ == "__main__":
    migrate()
