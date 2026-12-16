"""Staged PostgreSQL-local follow cleanup for blocking.

Only safe if follow tables and moderation tables use the SAME authoritative
PostgreSQL database, schema, connection, and transaction. Disabled by default.
The guard on follow writers also needs DB-level serialization before activation.
"""


def remove_follow_edges_in_transaction(cur, user_a: str, user_b: str) -> None:
    """Delete both directed edges from both canonical social graph tables.

    Called using the same cursor/transaction that inserted user_blocks.
    Raises on any failure so the block transaction rolls back.
    """
    for table in ("user_relationships", "user_follows"):
        cur.execute(
            f"""DELETE FROM public.{table}
                WHERE (follower_id=%s::uuid AND following_id=%s::uuid)
                   OR (follower_id=%s::uuid AND following_id=%s::uuid)""",
            (user_a, user_b, user_b, user_a),
        )
