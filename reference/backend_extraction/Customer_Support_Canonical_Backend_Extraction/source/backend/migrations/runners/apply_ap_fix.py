import os
import psycopg2
from dotenv import load_dotenv

load_dotenv()

DIRECT_URL = os.environ.get("DIRECT_URL", "")

def migrate():
    if not DIRECT_URL:
        print("Missing DIRECT_URL in .env")
        return

    print("Connecting to Supabase PostgreSQL...")
    conn = psycopg2.connect(DIRECT_URL)
    conn.autocommit = True
    cur = conn.cursor()

    print("Fixing ap_notifications table schema...")

    # 1. Add actor_id column if it doesn't exist
    cur.execute("""
        DO $$
        BEGIN
            IF NOT EXISTS (
                SELECT 1 FROM information_schema.columns 
                WHERE table_name='ap_notifications' AND column_name='actor_id'
            ) THEN
                ALTER TABLE public.ap_notifications ADD COLUMN actor_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL;
                RAISE NOTICE 'Added actor_id column to ap_notifications';
            END IF;
        END$$;
    """)

    # 2. Add notification_type column if it doesn't exist (to match main.py's expected name)
    # OR rename 'type' to 'notification_type'
    cur.execute("""
        DO $$
        BEGIN
            IF EXISTS (
                SELECT 1 FROM information_schema.columns 
                WHERE table_name='ap_notifications' AND column_name='type'
            ) AND NOT EXISTS (
                SELECT 1 FROM information_schema.columns 
                WHERE table_name='ap_notifications' AND column_name='notification_type'
            ) THEN
                ALTER TABLE public.ap_notifications RENAME COLUMN type TO notification_type;
                RAISE NOTICE 'Renamed type to notification_type in ap_notifications';
            END IF;
        END$$;
    """)

    # 3. Ensure 'id' has a default
    cur.execute("ALTER TABLE public.ap_notifications ALTER COLUMN id SET DEFAULT gen_random_uuid();")
    print("  Ensured id has gen_random_uuid() default.")

    print("Done.")
    cur.close()
    conn.close()

if __name__ == "__main__":
    migrate()
