import os
import psycopg2
from dotenv import load_dotenv

load_dotenv()

DIRECT_URL = os.environ.get("DIRECT_URL", "")

def migrate():
    if not DIRECT_URL:
        print("Error: DIRECT_URL is missing in .env file.")
        return

    print("Connecting to Supabase PostgreSQL...")
    conn = psycopg2.connect(DIRECT_URL)
    conn.autocommit = True
    cur = conn.cursor()

    print("Executing database migration...")

    # 1. Add CUSTOM to split_type_enum if not exists
    print("  Checking and updating split_type_enum...")
    cur.execute("""
        DO $$
        BEGIN
            IF NOT EXISTS (
                SELECT 1 FROM pg_type t 
                JOIN pg_enum e ON t.oid = e.enumtypid 
                WHERE t.typname = 'split_type_enum' AND e.enumlabel = 'CUSTOM'
            ) THEN
                ALTER TYPE split_type_enum ADD VALUE 'CUSTOM';
                RAISE NOTICE 'Added CUSTOM to split_type_enum';
            END IF;
        END$$;
    """)

    # 2. Add user_id column to tf_workout_plans if not exists
    print("  Checking and adding user_id column to tf_workout_plans...")
    cur.execute("""
        DO $$
        BEGIN
            IF NOT EXISTS (
                SELECT 1 FROM information_schema.columns 
                WHERE table_name='tf_workout_plans' AND column_name='user_id'
            ) THEN
                ALTER TABLE public.tf_workout_plans 
                ADD COLUMN user_id UUID REFERENCES auth.users(id) ON DELETE CASCADE;
                RAISE NOTICE 'Added user_id column to tf_workout_plans';
            END IF;
        END$$;
    """)

    # 3. Update RLS Policies
    print("  Configuring Row Level Security (RLS) policies...")
    
    # Enable RLS just in case
    cur.execute("ALTER TABLE public.tf_workout_plans ENABLE ROW LEVEL SECURITY;")
    cur.execute("ALTER TABLE public.tf_workout_days ENABLE ROW LEVEL SECURITY;")
    cur.execute("ALTER TABLE public.tf_day_exercises ENABLE ROW LEVEL SECURITY;")

    # Drop legacy/restrictive policies
    cur.execute("DROP POLICY IF EXISTS \"Workout plans are public read\" ON tf_workout_plans;")
    cur.execute("DROP POLICY IF EXISTS \"Admin can manage workout plans\" ON tf_workout_plans;")
    cur.execute("DROP POLICY IF EXISTS \"Workout days are public read\" ON tf_workout_days;")
    cur.execute("DROP POLICY IF EXISTS \"Admin can manage workout days\" ON tf_workout_days;")
    cur.execute("DROP POLICY IF EXISTS \"Day exercises are public read\" ON tf_day_exercises;")
    cur.execute("DROP POLICY IF EXISTS \"Admin can manage day exercises\" ON tf_day_exercises;")

    # Create new permissive policies for user plans + public plans
    # tf_workout_plans
    cur.execute("DROP POLICY IF EXISTS \"Workout plans select policy\" ON tf_workout_plans;")
    cur.execute("CREATE POLICY \"Workout plans select policy\" ON tf_workout_plans FOR SELECT USING (user_id IS NULL OR user_id = auth.uid());")
    
    cur.execute("DROP POLICY IF EXISTS \"Workout plans insert policy\" ON tf_workout_plans;")
    cur.execute("CREATE POLICY \"Workout plans insert policy\" ON tf_workout_plans FOR INSERT WITH CHECK (user_id = auth.uid());")
    
    cur.execute("DROP POLICY IF EXISTS \"Workout plans update policy\" ON tf_workout_plans;")
    cur.execute("CREATE POLICY \"Workout plans update policy\" ON tf_workout_plans FOR UPDATE USING (user_id = auth.uid());")
    
    cur.execute("DROP POLICY IF EXISTS \"Workout plans delete policy\" ON tf_workout_plans;")
    cur.execute("CREATE POLICY \"Workout plans delete policy\" ON tf_workout_plans FOR DELETE USING (user_id = auth.uid());")

    # tf_workout_days
    cur.execute("DROP POLICY IF EXISTS \"Workout days select policy\" ON tf_workout_days;")
    cur.execute("CREATE POLICY \"Workout days select policy\" ON tf_workout_days FOR SELECT USING (EXISTS (SELECT 1 FROM tf_workout_plans p WHERE p.id = plan_id AND (p.user_id IS NULL OR p.user_id = auth.uid())));")
    
    cur.execute("DROP POLICY IF EXISTS \"Workout days modify policy\" ON tf_workout_days;")
    cur.execute("CREATE POLICY \"Workout days modify policy\" ON tf_workout_days FOR ALL USING (EXISTS (SELECT 1 FROM tf_workout_plans p WHERE p.id = plan_id AND p.user_id = auth.uid()));")

    # tf_day_exercises
    cur.execute("DROP POLICY IF EXISTS \"Day exercises select policy\" ON tf_day_exercises;")
    cur.execute("CREATE POLICY \"Day exercises select policy\" ON tf_day_exercises FOR SELECT USING (EXISTS (SELECT 1 FROM tf_workout_days d JOIN tf_workout_plans p ON d.plan_id = p.id WHERE d.id = day_id AND (p.user_id IS NULL OR p.user_id = auth.uid())));")
    
    cur.execute("DROP POLICY IF EXISTS \"Day exercises modify policy\" ON tf_day_exercises;")
    cur.execute("CREATE POLICY \"Day exercises modify policy\" ON tf_day_exercises FOR ALL USING (EXISTS (SELECT 1 FROM tf_workout_days d JOIN tf_workout_plans p ON d.plan_id = p.id WHERE d.id = day_id AND p.user_id = auth.uid()));")

    # tf_exercises
    cur.execute("ALTER TABLE public.tf_exercises ENABLE ROW LEVEL SECURITY;")
    cur.execute("DROP POLICY IF EXISTS \"Exercises insert policy for authenticated users\" ON tf_exercises;")
    cur.execute("CREATE POLICY \"Exercises insert policy for authenticated users\" ON tf_exercises FOR INSERT TO authenticated WITH CHECK (true);")

    print("Migration successfully applied!")
    cur.close()
    conn.close()

if __name__ == "__main__":
    migrate()
