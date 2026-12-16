from services.moderation_media import validate_media_signature


def test_accepts_existing_story_image_and_video_types():
    assert validate_media_signature(b"\xff\xd8\xfftest", "image/jpeg")[0]
    assert validate_media_signature(b"\x00\x00\x00\x18ftypisom", "video/mp4")[0]
    assert validate_media_signature(b"\x1a\x45\xdf\xa3test", "video/webm")[0]


def test_rejects_mime_signature_mismatch():
    ok, reason = validate_media_signature(b"GIF89a", "video/mp4")
    assert not ok
    assert reason == "File signature does not match MIME type"
