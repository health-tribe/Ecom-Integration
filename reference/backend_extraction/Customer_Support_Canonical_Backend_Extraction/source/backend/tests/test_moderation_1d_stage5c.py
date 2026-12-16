"""Mock transaction tests only: no PostgreSQL or AWS calls."""
from unittest.mock import Mock, MagicMock
from uuid import uuid4
import pytest
from services.moderation_atomic_snapshot import publish_community_snapshot_with_media, PublicationConflict

OWNER=str(uuid4())

def make(rows):
    conn=MagicMock(); ctx=conn.cursor.return_value; cur=ctx.__enter__.return_value
    cur.fetchone.side_effect=rows
    s3=Mock();s3.head_object.return_value={"ContentType":"image/jpeg","ContentLength":1234}
    kw=dict(connection_factory=lambda:conn,s3_client=s3,uploader_user_id=OWNER,
            bucket_name="snapshot-assets",object_key="a.jpg",image_url="a.jpg",caption="hey")
    return conn,cur,s3,kw

def test_atomic_happy_path():
    sid=uuid4();conn,cur,s3,kw=make([(uuid4(),),(sid,),(uuid4(),)])
    assert publish_community_snapshot_with_media(**kw)==str(sid)
    assert cur.execute.call_count==3
    conn.commit.assert_called_once();conn.rollback.assert_not_called();conn.close.assert_called_once()

def test_intent_missing_never_inserts_content():
    conn,cur,s3,kw=make([None])
    with pytest.raises(PublicationConflict): publish_community_snapshot_with_media(**kw)
    assert cur.execute.call_count==1
    conn.rollback.assert_called_once();conn.commit.assert_not_called()

def test_attachment_failure_rolls_back_snapshot():
    conn,cur,s3,kw=make([(uuid4(),),(uuid4(),),None])
    with pytest.raises(PublicationConflict): publish_community_snapshot_with_media(**kw)
    assert cur.execute.call_count==3
    conn.rollback.assert_called_once();conn.commit.assert_not_called()

def test_different_image_url_rejected_before_s3_or_db():
    conn,cur,s3,kw=make([]);kw['image_url']='https://example.com/other.jpg'
    with pytest.raises(ValueError): publish_community_snapshot_with_media(**kw)
    s3.head_object.assert_not_called();conn.cursor.assert_not_called()

def test_invalid_s3_metadata_rejected_before_db():
    conn,cur,s3,kw=make([]);s3.head_object.return_value={"ContentType":"text/html","ContentLength":12}
    with pytest.raises(ValueError): publish_community_snapshot_with_media(**kw)
    conn.cursor.assert_not_called()
