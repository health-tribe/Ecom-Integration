"""Mocked behavioral tests for Stage 1D.5B; never invoke AWS or PostgreSQL."""
from datetime import datetime, timedelta, timezone
from unittest.mock import Mock

from services.moderation_media import confirm_presigned_upload
from repositories import moderation

USER = "175801de-8ee1-4dd6-bc1b-be1298fc2ec4"

def intent(**kwargs):
    return {"uploader_user_id": USER, "bucket_name": "board-assets",
            "object_key": "k.jpg", "purpose": "BOARD_POST", "status": "ISSUED",
            "content_type": "image/jpeg", "expires_at": datetime.now(timezone.utc) + timedelta(minutes=2), **kwargs}

def inputs(repo, s3):
    return dict(repository=repo, s3_client=s3, bucket="board-assets", object_key="k.jpg",
                uploader_user_id=USER, purpose="BOARD_POST")

def test_confirm_happy_path():
    repo, s3 = Mock(), Mock()
    repo.get_upload_intent_by_key.return_value = intent()
    repo.mark_presigned_media_uploaded.return_value = True
    s3.head_object.return_value = {"ContentType": "image/jpeg", "ContentLength": 100}
    assert confirm_presigned_upload(**inputs(repo,s3)) == (True,None)
    repo.mark_presigned_media_uploaded.assert_called_once()

def test_reject_wrong_owner_before_head():
    repo,s3=Mock(),Mock()
    record=intent();record["uploader_user_id"]="other"
    repo.get_upload_intent_by_key.return_value=record
    assert confirm_presigned_upload(**inputs(repo,s3))[0] is False
    s3.head_object.assert_not_called()

def test_reject_expired_before_head():
    repo,s3=Mock(),Mock()
    record=intent();record["expires_at"]=datetime.now(timezone.utc)-timedelta(seconds=1)
    repo.get_upload_intent_by_key.return_value=record
    assert confirm_presigned_upload(**inputs(repo,s3))[0] is False
    s3.head_object.assert_not_called()

def test_reject_mime_mismatch_without_update():
    repo,s3=Mock(),Mock()
    repo.get_upload_intent_by_key.return_value=intent()
    s3.head_object.return_value={"ContentType":"image/png","ContentLength":100}
    assert confirm_presigned_upload(**inputs(repo,s3))[0] is False
    repo.mark_presigned_media_uploaded.assert_not_called()

def test_cas_conflict_fails_closed():
    repo,s3=Mock(),Mock()
    repo.get_upload_intent_by_key.return_value=intent()
    repo.mark_presigned_media_uploaded.return_value=False
    s3.head_object.return_value={"ContentType":"image/jpeg","ContentLength":100}
    assert confirm_presigned_upload(**inputs(repo,s3))[0] is False

def test_repository_cas_rolls_back_on_conflict(monkeypatch):
    conn=Mock();cursor=Mock();conn.cursor.return_value.__enter__=Mock(return_value=cursor)
    conn.cursor.return_value.__exit__=Mock(return_value=False)
    cursor.fetchone.return_value=None
    monkeypatch.setattr(moderation,"_get_connection",lambda:conn)
    assert moderation.mark_presigned_media_uploaded(
        bucket_name="board-assets",object_key="k.jpg",uploader_user_id=USER,
        expected_purpose="BOARD_POST",s3_content_type="image/jpeg",s3_byte_size=100) is False
    conn.rollback.assert_called_once()
    conn.commit.assert_not_called()
    conn.close.assert_called_once()


def test_story_intent_issue_binds_all_extended_parameters(monkeypatch):
    conn = Mock(); cursor = Mock()
    conn.cursor.return_value.__enter__ = Mock(return_value=cursor)
    conn.cursor.return_value.__exit__ = Mock(return_value=False)
    cursor.fetchone.return_value = ("11111111-1111-4111-8111-111111111111",)
    monkeypatch.setattr(moderation, "_get_connection", lambda: conn)

    intent_id = moderation.issue_presigned_media_intent(
        uploader_user_id=USER, bucket_name="story-assets", object_key="a.mp4",
        purpose="STORY", content_type="video/mp4", expected_byte_size=100,
        request_id="22222222-2222-4222-8222-222222222222",
    )

    assert intent_id == "11111111-1111-4111-8111-111111111111"
    sql, params = cursor.execute.call_args.args
    assert "ON CONFLICT (uploader_user_id, request_id)" in sql
    assert params == (
        USER, "22222222-2222-4222-8222-222222222222", "story-assets", "a.mp4",
        "STORY", "video/mp4", 100, 300,
    )
    conn.commit.assert_called_once()
