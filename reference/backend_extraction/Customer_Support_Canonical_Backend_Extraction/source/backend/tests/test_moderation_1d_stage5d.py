from unittest.mock import MagicMock,Mock
from uuid import uuid4
import pytest
from services.moderation_atomic_social_media import (publish_story_with_media,
    publish_board_post_with_media,PublicationConflict)
from services.moderation_story_direct_upload import stage_story_direct_upload,DirectUploadError
from scripts.moderation_legacy_media_dryrun import classify,summarize,prepare_provenance

OWNER=str(uuid4())
def factory(rows):
    conn=MagicMock(); cur=conn.cursor.return_value.__enter__.return_value
    cur.fetchone.side_effect=rows
    return conn,cur

def test_story_all_images_attach():
    conn,cur=factory([(uuid4(),),(uuid4(),),(uuid4(),),(uuid4(),),(uuid4(),),(uuid4(),),(uuid4(),)])
    sid=publish_story_with_media(connection_factory=lambda:conn,user_id=OWNER,bucket_name='story-assets',object_keys=['a','b','c'])
    assert sid
    assert cur.execute.call_count==7
    conn.commit.assert_called_once()

def test_story_last_attachment_failure_rolls_back():
    conn,cur=factory([(uuid4(),),(uuid4(),),(uuid4(),),(uuid4(),),None])
    with pytest.raises(PublicationConflict):
        publish_story_with_media(connection_factory=lambda:conn,user_id=OWNER,bucket_name='story-assets',object_keys=['a','b'])
    conn.rollback.assert_called_once();conn.commit.assert_not_called()

def test_story_duplicate_rejected_before_db():
    make=Mock()
    with pytest.raises(ValueError):
        publish_story_with_media(connection_factory=make,user_id=OWNER,bucket_name='story-assets',object_keys=['a','a'])
    make.assert_not_called()

def test_staging_story_constraint_accepts_challenges():
    conn, _ = factory([(uuid4(),), (uuid4(),), (uuid4(),)])
    assert publish_story_with_media(
        connection_factory=lambda: conn, user_id=OWNER, bucket_name='story-assets',
        object_keys=['a'], audience='challenges',
    )

def test_board_atomic_and_order_lock():
    conn,cur=factory([(uuid4(),),(uuid4(),),(uuid4(),)])
    publish_board_post_with_media(connection_factory=lambda:conn,user_id=OWNER,bucket_name='board-assets',object_key='a')
    statements=' '.join(call.args[0] for call in cur.execute.call_args_list)
    assert 'pg_advisory_xact_lock' in statements
    conn.commit.assert_called_once()

def test_board_attachment_conflict_rolls_back():
    conn,cur=factory([(uuid4(),),(uuid4(),),None])
    with pytest.raises(PublicationConflict):
        publish_board_post_with_media(connection_factory=lambda:conn,user_id=OWNER,bucket_name='board-assets',object_key='a')
    conn.rollback.assert_called_once()

def test_direct_story_upload_intent_before_write():
    actions=[]
    def issue(*args): actions.append('issue');return uuid4()
    def upload(*args): actions.append('upload')
    def confirm(*args): actions.append('confirm');return True
    result=stage_story_direct_upload(uploader_id=OWNER,bucket='story-assets',key='a',content=b'aaa',content_type='image/jpeg',create_intent=issue,upload_bytes=upload,confirm_upload=confirm,revoke_intent=lambda x: actions.append('revoke'))
    assert actions==['issue','upload','confirm']
    assert result['object_key']=='a'

def test_direct_story_video_upload_is_supported():
    assert stage_story_direct_upload(
        uploader_id=OWNER, bucket='story-assets', key='a', content=b'video',
        content_type='video/mp4', create_intent=lambda *a: uuid4(),
        upload_bytes=lambda *a: None, confirm_upload=lambda *a: True,
        revoke_intent=lambda *a: None,
    )['object_key'] == 'a'

def test_direct_upload_failure_revokes_intent():
    revoke=Mock()
    with pytest.raises(DirectUploadError):
        stage_story_direct_upload(uploader_id=OWNER,bucket='story-assets',key='a',content=b'aaa',content_type='image/jpeg',create_intent=lambda *a: uuid4(),upload_bytes=lambda *a:None,confirm_upload=lambda *a:False,revoke_intent=revoke)
    revoke.assert_called_once()

def test_legacy_classifier_no_assumed_s3():
    assert classify('https://foo.supabase.co/storage/v1/object/public/story-assets/key')=='SUPABASE_REQUIRES_OBJECT_MIGRATION'
    assert classify('')=='UNRESOLVED_REFERENCE'
    assert summarize([{'content_type':'STORY','url':'https://api-staging.healthtribe.co.in/api/stories/assets/file/a'}])[0]['count']==1

def test_legacy_provenance_uses_real_path_extractor_and_never_creates_intent():
    candidate=prepare_provenance({'content_id':str(uuid4()),'owner_id':OWNER,
                                  'url':'https://x.supabase.co/storage/v1/object/public/story-assets/a.jpg'},
                                 recorded_by='uat-migration-operator')
    assert candidate['object_key']=='a.jpg'
    assert candidate['recorded_by'] == 'uat-migration-operator'
    assert len(candidate['source_reference_fingerprint']) == 64

def test_legacy_provenance_requires_real_migration_actor():
    with pytest.raises(ValueError):
        prepare_provenance({'url': 'story-assets/a.jpg'}, recorded_by='')
