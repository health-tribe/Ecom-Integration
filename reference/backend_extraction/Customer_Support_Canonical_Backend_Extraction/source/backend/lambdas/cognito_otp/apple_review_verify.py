"""Single-use review grant redemption. Activated only for dedicated demo subject."""
import os
import uuid
from .common import get_connection, digest

SUB = os.getenv("APPLE_REVIEW_COGNITO_SUB", "71e31d5a-8071-7016-f6d7-13439595ed95")

def redeem_review_grant(identity, challenge_id, answer, nonce):
    if os.getenv("APPLE_REVIEW_LOGIN_ENABLED", "").lower() != "true" or identity.get("sub") != SUB:
        return False
    if not isinstance(answer, str) or not 32 <= len(answer) <= 256:
        return False
    if not isinstance(nonce, str) or not 32 <= len(nonce) <= 256:
        return False
    try:
        challenge_id = str(uuid.UUID(challenge_id))
    except (ValueError, TypeError, AttributeError):
        return False
    conn = get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("""SELECT public.consume_apple_review_grant(
                    %s::uuid,%s::char(64),%s,%s,%s,%s,%s)""",
                    (challenge_id, digest(answer), identity["pool_id"], identity["client_id"],
                     identity["username"], identity["sub"], nonce))
                row = cur.fetchone()
                return bool(row and row[0] is True)
    finally:
        conn.close()
