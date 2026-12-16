"""Isolated endpoint tests for atomic Follow and Accept behavior."""

import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

import pytest
from fastapi import HTTPException

from tests.test_relationship_status_endpoint import (
    TARGET,
    VIEWER,
    RelationshipEndpointTests,
    module,
)
from services import social_relationship_transactions as tx


@pytest.fixture
def route_context():
    context = RelationshipEndpointTests()
    context.setUp()
    try:
        yield context
    finally:
        context.doCleanups()


@pytest.mark.parametrize("relationship_created", [True, False])
def test_follow_notification_only_for_new_relationship(
    route_context, relationship_created
):
    result = {
        "follower_id": VIEWER,
        "following_id": TARGET,
        "status": "ACCEPTED",
        "relationship_created": relationship_created,
    }

    with patch.object(tx, "follow_atomic", return_value=result), \
         patch.object(module, "profile_table") as profiles, \
         patch.object(module, "create_app_notification") as notify, \
         patch.object(module, "_invalidate_social_projections", new_callable=AsyncMock) as invalidate, \
         patch.object(module, "_invalidate_user_cache", new_callable=AsyncMock):

        profiles.return_value.select.return_value.eq.return_value.execute.return_value.data = [
            {"full_name": "Test User"}
        ]

        response = asyncio.run(
            module.follow_user(
                route_context.request, TARGET, None, {"id": VIEWER}
            )
        )

        assert response["success"] is True
        assert response["status"] == "ACCEPTED"
        assert notify.call_count == int(relationship_created)
        invalidate.assert_awaited_once()


def test_blocked_follow_returns_403_without_notification(route_context):
    with patch.object(
        tx, "follow_atomic",
        side_effect=tx.SocialRelationshipBlocked("Follow relationship unavailable"),
    ), patch.object(module, "create_app_notification") as notify, patch.object(
        module, "_invalidate_social_projections", new_callable=AsyncMock
    ) as invalidate:

        with pytest.raises(HTTPException) as raised:
            asyncio.run(
                module.follow_user(
                    route_context.request, TARGET, None, {"id": VIEWER}
                )
            )

        assert raised.value.status_code == 403
        notify.assert_not_called()
        invalidate.assert_not_awaited()


@pytest.mark.parametrize("accepted_now", [True, False])
def test_accept_notification_only_for_new_acceptance(route_context, accepted_now):
    result = {
        "follower_id": VIEWER,
        "following_id": TARGET,
        "status": "ACCEPTED",
        "accepted_now": accepted_now,
    }

    with patch.object(tx, "accept_follow_atomic", return_value=result), \
         patch.object(module, "notification_table") as notification_table, \
         patch.object(module, "profile_table") as profiles, \
         patch.object(module, "get_linked_user_ids", side_effect=lambda uid: [uid]), \
         patch.object(module, "create_app_notification") as notify, \
         patch.object(module, "_invalidate_social_projections", new_callable=AsyncMock) as invalidate, \
         patch.object(module, "_invalidate_user_cache", new_callable=AsyncMock):

        profiles.return_value.select.return_value.eq.return_value.execute.return_value.data = [
            {"full_name": "Test User"}
        ]

        response = asyncio.run(
            module.accept_follow_request(
                route_context.request, VIEWER, {"id": TARGET}
            )
        )

        assert response["success"] is True
        assert response["status"] == "ACCEPTED"
        assert notify.call_count == int(accepted_now)
        assert notification_table.call_count == int(accepted_now)
        invalidate.assert_awaited_once()


@pytest.mark.parametrize(
    "route_name,service_name,expected_message",
    [
        ("unfollow_user", "unfollow_atomic", "Successfully unfollowed user"),
        ("decline_follow_request", "decline_follow_atomic", "Follow request declined"),
        ("remove_follower", "remove_follower_atomic", "Follower removed"),
    ],
)
def test_atomic_deletion_routes_commit_before_invalidation(
    route_context, route_name, service_name, expected_message
):
    result = {
        "follower_id": VIEWER,
        "following_id": TARGET,
        "status": "DECLINED",
    }
    sequence = []

    def committed_operation(*args):
        sequence.append("committed")
        return result

    async def invalidate(*args, **kwargs):
        sequence.append("invalidated")

    with patch.object(
        tx, service_name, side_effect=committed_operation
    ) as operation, patch.object(
        module, "_invalidate_social_projections",
        side_effect=invalidate
    ) as invalidate_mock, patch.object(
        module, "_invalidate_user_cache",
        new_callable=AsyncMock
    ), patch.object(
        module, "notification_table"
    ), patch.object(
        module, "get_linked_user_ids",
        side_effect=lambda uid: [uid]
    ):
        route = getattr(module, route_name)

        if route_name == "decline_follow_request":
            response = asyncio.run(
                route(route_context.request, VIEWER, {"id": TARGET})
            )
            operation.assert_called_once_with(TARGET, VIEWER)
        elif route_name == "remove_follower":
            response = asyncio.run(
                route(route_context.request, VIEWER, {"id": TARGET})
            )
            operation.assert_called_once_with(TARGET, VIEWER)
        else:
            response = asyncio.run(
                route(route_context.request, TARGET, {"id": VIEWER})
            )
            operation.assert_called_once_with(VIEWER, TARGET)

        assert response["success"] is True
        assert response["message"] == expected_message
        assert sequence == ["committed", "invalidated"]
        invalidate_mock.assert_awaited_once()


@pytest.mark.parametrize(
    "route_name,service_name",
    [
        ("unfollow_user", "unfollow_atomic"),
        ("decline_follow_request", "decline_follow_atomic"),
        ("remove_follower", "remove_follower_atomic"),
    ],
)
def test_atomic_deletion_failure_does_not_invalidate(
    route_context, route_name, service_name
):
    with patch.object(
        tx,
        service_name,
        side_effect=RuntimeError("simulated transaction failure"),
    ), patch.object(
        module, "_invalidate_social_projections",
        new_callable=AsyncMock
    ) as invalidate, patch.object(
        module, "_invalidate_user_cache",
        new_callable=AsyncMock
    ) as invalidate_user, patch.object(
        module, "notification_table"
    ) as notifications:
        route = getattr(module, route_name)
        actor = TARGET if route_name != "unfollow_user" else VIEWER
        other = VIEWER if route_name != "unfollow_user" else TARGET

        with pytest.raises(HTTPException) as raised:
            asyncio.run(
                route(route_context.request, other, {"id": actor})
            )

        assert raised.value.status_code == 500
        invalidate.assert_not_awaited()
        invalidate_user.assert_not_awaited()
        notifications.assert_not_called()
