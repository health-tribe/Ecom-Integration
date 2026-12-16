"""Staged direct-PostgreSQL Snapshot publication with atomic media attachment.

NOT ROUTED. Caller must authorize publishing, S3 bucket/key and audience access.
Only COMMUNITY snapshots are supported. No existing endpoint changes.
"""
from uuid import UUID


class PublicationConflict(Exception):
    pass


def _uuid(value):
    return str(UUID(str(value)))


def publish_community_snapshot_with_media(*, connection_factory, s3_client,
                                           uploader_user_id, bucket_name,
                                           object_key, image_url, caption=""):
    """One DB transaction for Snapshot insert and UPLOADED -> ATTACHED CAS.

    Requires caller-supplied trusted bucket/key and a previously confirmed upload.
    For this staged API, image_url must equal the verified storage key, avoiding
    acceptance of arbitrary external URLs or a different media object.
    """
    owner = _uuid(uploader_user_id)
    if not isinstance(object_key, str) or not object_key or image_url != object_key:
        raise ValueError("Image reference must equal verified upload object key")
    if not isinstance(bucket_name, str) or not bucket_name:
        raise ValueError("Bucket is required")
    if not isinstance(caption, str) or len(caption) > 500:
        raise ValueError("Invalid Snapshot caption")

    # Network verification happens before opening a database transaction.
    head = s3_client.head_object(Bucket=bucket_name, Key=object_key)
    actual_type = head.get("ContentType", "").split(";", 1)[0].strip().lower()
    actual_size = head.get("ContentLength")
    if actual_type != "image/jpeg" or not isinstance(actual_size, int) or actual_size <= 0 or actual_size > 10 * 1024 * 1024:
        raise ValueError("S3 object metadata invalid")

    conn = connection_factory()
    try:
        with conn.cursor() as cur:
            # Lock media intent first, rejecting expired, reused and mismatched uploads.
            cur.execute("""
                SELECT id FROM public.moderation_media_upload_intents
                WHERE bucket_name=%s AND object_key=%s
                  AND uploader_user_id=%s::uuid AND purpose='SNAPSHOT'
                  AND status='UPLOADED' AND expires_at>now()
                  AND content_type=%s
                  AND (expected_byte_size IS NULL OR expected_byte_size=%s)
                  AND attached_target_id IS NULL AND attached_target_type IS NULL
                FOR UPDATE
            """, (bucket_name,object_key,owner,actual_type,actual_size))
            if cur.fetchone() is None:
                raise PublicationConflict("Upload intent is unavailable or mismatched")
            cur.execute("""
                INSERT INTO public.snapshots(author_id,image_url,caption,target)
                VALUES (%s::uuid,%s,%s,'COMMUNITY') RETURNING id
            """, (owner,image_url,caption))
            row = cur.fetchone()
            if row is None:
                raise PublicationConflict("Snapshot insertion returned no ID")
            snapshot_id = str(row[0])
            cur.execute("""
                UPDATE public.moderation_media_upload_intents
                SET status='ATTACHED', attached_target_type='SNAPSHOT',
                    attached_target_id=%s::uuid, attached_at=now()
                WHERE bucket_name=%s AND object_key=%s
                  AND uploader_user_id=%s::uuid AND purpose='SNAPSHOT'
                  AND status='UPLOADED' AND expires_at>now()
                  AND attached_target_id IS NULL AND attached_target_type IS NULL
                RETURNING id
            """, (snapshot_id,bucket_name,object_key,owner))
            if cur.fetchone() is None:
                raise PublicationConflict("Attachment was claimed concurrently")
        conn.commit()
        return snapshot_id
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
