"""Redeem a pending rotation challenge with the same restricted OTP DB connection."""
import uuid
from .common import digest, get_connection

def redeem_pending_grant(identity, challenge_id, answer, nonce):
    if not isinstance(answer,str) or not 32<=len(answer)<=256:
        return False
    if not isinstance(nonce,str) or not 32<=len(nonce)<=256:
        return False
    try: challenge_id=str(uuid.UUID(challenge_id))
    except (ValueError,TypeError,AttributeError): return False
    conn=get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("SELECT public.chia_consume_pending_challenge_grant(                    %s::uuid,%s::char(64),%s,%s,%s,%s,%s)",
                    (challenge_id,digest(answer),identity['pool_id'],identity['client_id'],
                     identity['username'],identity['sub'],nonce))
                row=cur.fetchone()
                return bool(row and row[0] is True)
    finally: conn.close()
