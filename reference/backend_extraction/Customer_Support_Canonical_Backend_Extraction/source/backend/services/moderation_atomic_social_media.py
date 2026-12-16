"""Staged transactional Story/Board publisher. NOT ROUTED.

Caller must verify canonical auth, publishing policy, ownership, bucket allowlist,
object signature, and S3 HEAD for every supplied object BEFORE invoking.
A direct PostgreSQL connection is mandatory; no compatibility-table commits.
"""
import json
from uuid import UUID

class PublicationConflict(RuntimeError):
    pass

def _uuid(value):
    return str(UUID(str(value)))

def _objects(keys, max_items):
    if not isinstance(keys, (list, tuple)) or not 1 <= len(keys) <= max_items:
        raise ValueError('Invalid media count')
    if any(not isinstance(k, str) or not k or len(k)>1024 for k in keys):
        raise ValueError('Invalid media key')
    if len(set(keys)) != len(keys):
        raise ValueError('Duplicate media key')
    return list(keys)

def _lock_intents(cur, owner, bucket, keys, purpose):
    # Deterministic lock order avoids deadlocks for multi-image publishing.
    for key in sorted(keys):
        cur.execute("""SELECT id FROM public.moderation_media_upload_intents
            WHERE uploader_user_id=%s::uuid AND bucket_name=%s AND object_key=%s
              AND purpose=%s AND status='UPLOADED' AND expires_at>now()
              AND attached_target_id IS NULL AND attached_target_type IS NULL
            FOR UPDATE""", (owner,bucket,key,purpose))
        if cur.fetchone() is None:
            raise PublicationConflict('Upload intent not available')

def _attach(cur, owner, bucket, keys, purpose, target_type, target_id):
    for key in keys:
        cur.execute("""UPDATE public.moderation_media_upload_intents
          SET status='ATTACHED', attached_target_type=%s,
              attached_target_id=%s::uuid, attached_at=now()
          WHERE uploader_user_id=%s::uuid AND bucket_name=%s AND object_key=%s
            AND purpose=%s AND status='UPLOADED' AND expires_at>now()
            AND attached_target_id IS NULL AND attached_target_type IS NULL
          RETURNING id""", (target_type,target_id,owner,bucket,key,purpose))
        if cur.fetchone() is None:
            raise PublicationConflict('Media attachment conflict')

def publish_story_with_media(*, connection_factory, user_id, bucket_name,
                             object_keys, caption='', audience='friends', location=None,
                             challenge_id=None, idempotency_key=None):
    """Atomic INSERT + all attachments. Only staging DB-supported audiences."""
    owner = _uuid(user_id)
    keys = _objects(object_keys, 5)
    if audience not in {'friends','discover','challenges'}:
        raise ValueError('Unsupported Story audience')
    if not isinstance(caption,str) or len(caption)>50000 or (location is not None and (not isinstance(location,str) or len(location)>120)):
        raise ValueError('Invalid Story metadata')
    if challenge_id is not None:
        challenge_id = _uuid(challenge_id)
    if idempotency_key is not None and (not isinstance(idempotency_key, str) or len(idempotency_key) > 128):
        raise ValueError('Invalid idempotency_key')
    if not bucket_name or not isinstance(bucket_name,str):
        raise ValueError('Invalid bucket')
    conn = connection_factory()
    try:
        with conn.cursor() as cur:
            if idempotency_key:
                cur.execute(
                    """SELECT id::text FROM public.stories
                       WHERE user_id=%s::uuid AND idempotency_key=%s AND deleted_at IS NULL
                       LIMIT 1""",
                    (owner, idempotency_key),
                )
                existing = cur.fetchone()
                if existing:
                    return str(existing[0])
            _lock_intents(cur,owner,bucket_name,keys,'STORY')
            cur.execute("""INSERT INTO public.stories(user_id,caption,audience,image_urls,location,challenge_id,idempotency_key)
              VALUES (%s::uuid,%s,%s,%s::jsonb,%s,%s::uuid,%s) RETURNING id""",
              (owner,caption,audience,json.dumps(keys),location,challenge_id,idempotency_key))
            row=cur.fetchone()
            if not row: raise PublicationConflict('Story insertion failed')
            story_id=str(row[0])
            _attach(cur,owner,bucket_name,keys,'STORY','STORY',story_id)
        conn.commit()
        return story_id
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()

def publish_board_post_with_media(*, connection_factory, user_id, bucket_name,
                                  object_key, title='', caption=''):
    owner=_uuid(user_id)
    keys=_objects([object_key],1)
    if not isinstance(title,str) or len(title)>200 or not isinstance(caption,str) or len(caption)>1000:
        raise ValueError('Invalid Board metadata')
    if not isinstance(bucket_name,str) or not bucket_name:
        raise ValueError('Invalid bucket')
    conn=connection_factory()
    try:
        with conn.cursor() as cur:
            _lock_intents(cur,owner,bucket_name,keys,'BOARD_POST')
            # serialize next display_order for the same owner (advisory transaction lock).
            cur.execute('SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))',(owner,))
            cur.execute("""INSERT INTO public.board_posts(user_id,title,caption,image_url,display_order)
              SELECT %s::uuid,%s,%s,%s,COALESCE(MAX(display_order),0)+1
              FROM public.board_posts WHERE user_id=%s::uuid RETURNING id""",
              (owner,title,caption,object_key,owner))
            row=cur.fetchone()
            if not row: raise PublicationConflict('Board insertion failed')
            post_id=str(row[0])
            _attach(cur,owner,bucket_name,keys,'BOARD_POST','BOARD_POST',post_id)
        conn.commit()
        return post_id
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
