"""Isolated contract tests for atomic Block and Unblock routes."""

import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

import pytest
from fastapi import HTTPException

from routers import moderation
from services import social_relationship_transactions as tx


ACTOR = "a49fade1-b206-421a-933f-90056ed8ab11"
TARGET = "10f6dffb-ea6c-4322-bc4b-5adfd82d627d"


@pytest.fixture
def mock_request():
    return SimpleNamespace(
        app=SimpleNamespace(
            state=SimpleNamespace(ht_cache=object())
        )
    )


@pytest.mark.parametrize(
    "enabled,route_name,operation_name",
    [
        (True, "block_user", "block_atomic"),
        (False, "unblock_user", "unblock_atomic"),
    ],
)
def test_block_routes_commit_before_invalidation(
    mock_request, enabled, route_name, operation_name
):
    sequence = []

    def committed_operation(actor, target):
        sequence.append("committed")
        return {"user_id": target, "active": enabled}

    async def invalidate(*args, **kwargs):
        sequence.append("invalidated")

    with patch.object(
        tx, operation_name, side_effect=committed_operation
    ) as operation, patch.object(
        moderation,
        "_after_relationship_change",
        side_effect=invalidate,
    ) as invalidate_mock:

        route = getattr(moderation, route_name)
        result = asyncio.run(route(mock_request, TARGET, ACTOR))

    operation.assert_called_once_with(ACTOR, TARGET)
    invalidate_mock.assert_awaited_once()
    assert sequence == ["committed", "invalidated"]
    assert result == {"user_id": TARGET, "active": enabled}


@pytest.mark.parametrize(
    "route_name,operation_name",
    [
        ("block_user", "block_atomic"),
        ("unblock_user", "unblock_atomic"),
    ],
)
def test_block_routes_failure_does_not_invalidate(
    mock_request, route_name, operation_name
):
    with patch.object(
        tx,
        operation_name,
        side_effect=RuntimeError("simulated transaction failure"),
    ), patch.object(
        moderation,
        "_after_relationship_change",
        new_callable=AsyncMock,
    ) as invalidate:

        route = getattr(moderation, route_name)

        with pytest.raises(RuntimeError, match="transaction failure"):
            asyncio.run(route(mock_request, TARGET, ACTOR))

        invalidate.assert_not_awaited()


@pytest.mark.parametrize(
    "error,expected_status",
    [
        (tx.SocialRelationshipNotFound("Canonical profile not found"), 404),
        (tx.SocialRelationshipError("Cannot target yourself"), 400),
        (tx.SocialRelationshipError("Identity mapping unavailable"), 409),
    ],
)
def test_block_error_mapping(mock_request, error, expected_status):
    with patch.object(
        tx, "block_atomic", side_effect=error
    ), patch.object(
        moderation,
        "_after_relationship_change",
        new_callable=AsyncMock,
    ) as invalidate:

        with pytest.raises(HTTPException) as raised:
            asyncio.run(moderation.block_user(mock_request, TARGET, ACTOR))

        assert raised.value.status_code == expected_status
        invalidate.assert_not_awaited()
