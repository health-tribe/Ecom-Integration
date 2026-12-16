"""Staged direct Story upload orchestration, NOT ROUTED.

Uses injected one-transaction intent issuer and confirmer. Object cleanup is not
attempted after network failure: orphan objects require a controlled S3 janitor.
The caller MUST validate signature/MIME, canonical ID, upload restrictions,
S3 bucket/key ownership and storage policy before calling.
"""
from uuid import UUID

class DirectUploadError(RuntimeError):
    pass

def stage_story_direct_upload(*, uploader_id, bucket, key, content, content_type,
                              create_intent, upload_bytes, confirm_upload,
                              revoke_intent):
    owner=str(UUID(str(uploader_id)))
    if not isinstance(content,(bytes,bytearray)) or not 0<len(content)<=100*1024*1024:
        raise ValueError('Invalid upload size')
    if content_type not in {
        'image/jpeg', 'image/png', 'image/webp', 'image/gif',
        'video/mp4', 'video/quicktime', 'video/webm',
    }:
        raise ValueError('Unsupported Story media type')
    if not isinstance(key,str) or not key or not isinstance(bucket,str) or not bucket:
        raise ValueError('Missing destination')
    # DB first. Never upload a media object without an issued intent.
    intent_id=create_intent(owner,bucket,key,'STORY',content_type,len(content))
    if not intent_id:
        raise DirectUploadError('Could not issue Story intent')
    try:
        upload_bytes(bucket,key,bytes(content),content_type)
        confirmed=confirm_upload(owner,bucket,key,'STORY')
        if confirmed is not True:
            raise DirectUploadError('Story upload verification failed')
        return {'intent_id':str(intent_id),'bucket':bucket,'object_key':key}
    except Exception:
        # Best effort; do not mask original failure or assert deletion from S3.
        try: revoke_intent(intent_id)
        except Exception: pass
        raise
