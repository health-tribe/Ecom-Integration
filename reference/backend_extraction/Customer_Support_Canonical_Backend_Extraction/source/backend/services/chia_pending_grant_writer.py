"""Internal ONLY: SQL proof-bound pending grant writer; never callable from HTTP."""
import hashlib
from uuid import UUID

class GrantRejected(RuntimeError): pass

def authorize_grant(*,connection_factory,rotation_id,canonical_user_id,
                    verified_attempt_id,challenge_id,secret_answer):
    ids=[str(UUID(str(v))) for v in
         (rotation_id,canonical_user_id,verified_attempt_id,challenge_id)]
    if not isinstance(secret_answer,str) or not 32<=len(secret_answer)<=256:
        raise GrantRejected('Invalid challenge answer')
    answer_digest=hashlib.sha256(secret_answer.encode('utf-8')).hexdigest()
    conn=connection_factory()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("SELECT public.chia_authorize_pending_challenge(                    %s::uuid,%s::uuid,%s::uuid,%s::uuid,%s::char(64))",
                    (*ids,answer_digest))
                row=cur.fetchone()
                if not row or row[0] is not True:
                    raise GrantRejected('Fresh rotation-bound OTP proof required')
    finally: conn.close()
    return True
