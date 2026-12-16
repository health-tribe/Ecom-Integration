"""Verify moderation request-ID conflicts map to HTTP 409."""

from unittest.mock import patch

import pytest
from fastapi import HTTPException

from routers import moderation
from moderation_schemas.moderation import ModerationReportCreate
from services.moderation_transactions import ReportIdempotencyConflict


REPORTER = "11111111-1111-4111-8111-111111111111"
SUBJECT = "22222222-2222-4222-8222-222222222222"
TARGET = "33333333-3333-4333-8333-333333333333"
REQUEST_ID = "55555555-5555-4555-8555-555555555555"


def test_conflicting_request_id_returns_http_409():
    body = ModerationReportCreate(
        target_type="STORY",
        target_id=TARGET,
        category_code="SPAM",
        client_request_id=REQUEST_ID,
    )

    with (
        patch.object(moderation, "_canonical", side_effect=lambda value: value),
        patch.object(moderation, "_subject_for_report", return_value=SUBJECT),
        patch.object(
            moderation.ModerationAccessService,
            "can_view_content",
            return_value=True,
        ),
        patch.object(
            moderation.transactions,
            "record_report",
            side_effect=ReportIdempotencyConflict(
                "client_request_id already used for a different report"
            ),
        ),
    ):
        with pytest.raises(HTTPException) as exc:
            moderation.submit_report(body=body, user_id=REPORTER)

    assert exc.value.status_code == 409
    assert "client_request_id" in str(exc.value.detail)
