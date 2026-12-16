import logging
import os

import psycopg2

try:
    from env_config import load_backend_env

    load_backend_env()
except ImportError:
    pass

logger = logging.getLogger("healthtribe.database")


def get_database_url() -> str:
    database_url = os.environ.get("DATABASE_URL") or os.environ.get("DIRECT_URL")
    if not database_url:
        raise RuntimeError("DATABASE_URL or DIRECT_URL environment variable is required")
    return database_url


def get_connection():
    """Open a direct PostgreSQL connection via psycopg2."""
    return psycopg2.connect(get_database_url())


class _RemovedSupabaseAuth:
    def __getattr__(self, name: str):
        raise RuntimeError(
            f"Supabase auth ({name}) has been removed; configure local auth."
        )


class _LocalDbStub:
    """Minimal compatibility shim so legacy `supabase`/`service_client` imports use local PostgreSQL."""

    auth = _RemovedSupabaseAuth()

    def table(self, table_name: str):
        if table_name == "profiles":
            from repositories.profiles import profile_table
            return profile_table()
        if table_name == "ap_request_items":
            from repositories.challenges import challenge_table
            return challenge_table(table_name)
        from repositories.community_compat import final_db_table
        return final_db_table(table_name)


url: str = ""
key: str = ""
service_role_key: str = ""
supabase = _LocalDbStub()
service_client = supabase


def create_transient_client():
    """Compatibility shim replacing transient Supabase client creation."""
    return _LocalDbStub()
