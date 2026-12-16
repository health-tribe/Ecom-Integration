import logging
from datetime import datetime
from typing import Any, List, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel


from auth_deps import get_current_user
from canonical_identity import (
    get_linked_user_ids,
    resolve_canonical_user_id,
)
from database import service_client
from enums import (
    ActionStatus,
    FilterType,
    NotificationType,
    RequestType,
)
from schemas import (
    ActionReq,
    ChallengeItemModel,
    InviteItemModel,
    Notification,
    NotificationCreate,
    PushTokenReq,
    RequestItemModel,
    validate_uuid,
)
from notification_delivery import create_app_notification
from repositories.profiles import profile_table
from repositories.notifications import notification_table
from repositories.buddy_sharing import buddy_sharing_table
from repositories.challenges import challenge_table
from repositories.community_compat import community_table
from repositories.community_compat import batch2_table

logger = logging.getLogger("healthtribe.notifications")
router = APIRouter()


def _action_ids_by_notification(notification_ids: list[str]) -> dict[str, dict[str, str]]:
    action_ids: dict[str, dict[str, str]] = {}
    if not notification_ids:
        return action_ids

    lookups = (
        ("ap_invite_items", "invite_id"),
        ("ap_request_items", "request_id"),
        ("ap_challenge_items", "challenge_id"),
    )
    for table, field in lookups:
        try:
            response = (
                (
                    challenge_table(table)
                    if table == "ap_request_items"
                    else batch2_table(table)
                )
                .select("id, notification_id")
                .in_("notification_id", notification_ids)
                .execute()
            )
        except Exception as error:
            logger.warning("Failed to fetch %s action IDs: %s", table, error)
            continue

        for row in response.data or []:
            notification_id = str(row.get("notification_id") or "")
            item_id = str(row.get("id") or "")
            if notification_id and item_id:
                action_ids.setdefault(notification_id, {})[field] = item_id

    return action_ids


def _notification_from_row(row: dict, action_ids: Optional[dict[str, str]] = None) -> Notification:
    notification_type = row.get("notification_type") or row.get("type")
    action_status = row.get("action_status")
    if not action_status and action_ids:
        action_status = "PENDING"

    created_at = row.get("created_at")
    if isinstance(created_at, str):
        created_at = datetime.fromisoformat(created_at.replace("Z", "+00:00"))

    return Notification(
        id=str(row["id"]),
        user_id=str(row["user_id"]),
        actor_id=str(row["actor_id"]) if row.get("actor_id") else None,
        notification_type=NotificationType(notification_type),
        title=row["title"],
        body=row["body"],
        read=row["read"],
        action_status=ActionStatus(action_status) if action_status else None,
        invite_id=action_ids.get("invite_id") if action_ids else None,
        request_id=action_ids.get("request_id") if action_ids else None,
        challenge_id=action_ids.get("challenge_id") if action_ids else None,
        created_at=created_at,
    )


def _profile_summary(user_id: str) -> dict:
    try:
        response = profile_table() \
            .select("full_name, avatar_url") \
            .eq("id", user_id).limit(1).execute()
        if response.data:
            return response.data[0]
    except Exception as error:
        logger.warning("Failed to fetch profile summary for %s: %s", user_id, error)
    return {}


def _ensure_buddy_request_notifications(user_id: str) -> None:
    try:
        pending = buddy_sharing_table("buddies") \
            .select("id, user_id, buddy_id, status") \
            .in_("buddy_id", get_linked_user_ids(user_id)) \
            .eq("status", "PENDING").execute()
    except Exception as error:
        logger.warning("Failed to fetch pending buddy requests for notifications: %s", error)
        return

    for request in pending.data or []:
        request_id = str(request.get("id") or "")
        requester_id = str(request.get("user_id") or "")
        if not request_id or not requester_id:
            continue

        try:
            existing = challenge_table("ap_request_items") \
                .select("id") \
                .eq("id", request_id).execute()
            if existing.data:
                continue
        except Exception as error:
            logger.warning("Failed to check request notification %s: %s", request_id, error)
            continue

        requester = _profile_summary(requester_id)
        requester_name = requester.get("full_name") or "Someone"
        create_app_notification(
            user_id=user_id,
            actor_id=requester_id,
            notification_type="FRIEND_REQUEST",
            title="New buddy request",
            body=f"{requester_name} sent you a buddy request.",
            action_status="PENDING",
            action_table="ap_request_items",
            action_payload={
                "id": request_id,
                "user_id": user_id,
                "request_type": "FRIEND_REQUEST",
                "title": "New buddy request",
                "body": f"{requester_name} sent you a buddy request.",
                "actor_avatar_uri": requester.get("avatar_url"),
                "status": "PENDING",
            },
            push_data={"request_id": request_id},
            send_push=False,
        )


# ========== NOTIFICATIONS ==========

@router.get("/", response_model=List[Notification])
def get_notifications(
    filter: FilterType = FilterType.ALL,
    read: Optional[bool] = None,
    user_id: str = Depends(get_current_user),
):
    """Fetches notifications for the authenticated user."""
    if filter in (FilterType.ALL, FilterType.REQUESTS):
        _ensure_buddy_request_notifications(user_id)

    linked_user_ids = get_linked_user_ids(user_id)

    query = (
        notification_table("ap_notifications")
        .select("*")
        .in_("user_id", linked_user_ids)
    )

    if read is not None:
        query = query.eq("read", read)

    response = query.order("created_at", desc=True).execute()
    rows = response.data or []

    if filter == FilterType.CHALLENGES:
        rows = [
            row for row in rows
            if (row.get("notification_type") or row.get("type")) == "CHALLENGE_INVITE"
        ]
    elif filter == FilterType.INVITES:
        rows = [
            row for row in rows
            if (row.get("notification_type") or row.get("type"))
            in ["CHALLENGE_INVITE", "ACTIVITY_INVITE"]
        ]
    elif filter == FilterType.REQUESTS:
        rows = [
            row for row in rows
            if (row.get("notification_type") or row.get("type")) == "FRIEND_REQUEST"
        ]
    action_ids = _action_ids_by_notification([str(row["id"]) for row in rows])

    return [
        _notification_from_row(row, action_ids.get(str(row["id"]), {}))
        for row in rows
    ]


@router.patch("/{notification_id}/read", response_model=Notification)
def mark_notification_read(
    notification_id: str,
    user_id: str = Depends(get_current_user),
):
    """Marks a notification as read."""
    validate_uuid(notification_id, "notification_id")

    response = notification_table("ap_notifications").select("*").eq("id", notification_id).execute()
    if not response.data:
        raise HTTPException(status_code=404, detail="Notification not found")

    notif = response.data[0]
    if str(notif["user_id"]) not in set(get_linked_user_ids(user_id)):
        raise HTTPException(status_code=403, detail="Forbidden")

    response = notification_table("ap_notifications").update({"read": True}).eq("id", notification_id).execute()
    if not response.data:
        raise HTTPException(status_code=500, detail="Failed to update notification")

    row = response.data[0]
    action_ids = _action_ids_by_notification([str(row["id"])])
    return _notification_from_row(
        row,
        action_ids.get(str(row["id"]), {}),
    )

class NotificationPatchReq(BaseModel):
    action_status: Optional[str] = None
    read: Optional[bool] = None


@router.patch("/{notification_id}", response_model=Notification)
def patch_notification(
    notification_id: str,
    body: NotificationPatchReq,
    user_id: str = Depends(get_current_user),
):
    """Updates notification read state and/or action_status."""
    validate_uuid(notification_id, "notification_id")

    check = notification_table("ap_notifications").select("user_id").eq("id", notification_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Notification not found")
    if str(check.data[0]["user_id"]) not in set(get_linked_user_ids(user_id)):
        raise HTTPException(status_code=403, detail="Forbidden")

    updates = {}
    if body.action_status is not None:
        updates["action_status"] = body.action_status
    if body.read is not None:
        updates["read"] = body.read

    if updates:
        notification_table("ap_notifications").update(updates).eq("id", notification_id).execute()
        try:
            notification_table("notifications").update(updates).eq("id", notification_id).execute()
        except Exception:
            pass

    response = notification_table("ap_notifications").select("*").eq("id", notification_id).execute()
    row = response.data[0]
    action_ids = _action_ids_by_notification([str(row["id"])])
    return _notification_from_row(row, action_ids.get(str(row["id"]), {}))


@router.post("/", response_model=Notification, status_code=201)
def create_notification(notification: NotificationCreate, user_id: str = Depends(get_current_user)):
    """Utility endpoint to create a notification. Requires auth."""
    row = create_app_notification(
        user_id=notification.user_id,
        actor_id=notification.actor_id,
        notification_type=notification.notification_type.value,
        title=notification.title,
        body=notification.body,
        action_status=notification.action_status.value
        if notification.action_status
        else None,
    )
    if not row:
        raise HTTPException(status_code=500, detail="Failed to create notification")

    return _notification_from_row(row)


@router.delete("/{notification_id}")
def delete_notification(
    notification_id: str,
    user_id: str = Depends(get_current_user),
):
    """Deletes a notification."""
    validate_uuid(notification_id, "notification_id")

    check = notification_table("ap_notifications").select("user_id").eq("id", notification_id).execute()
    if not check.data:
        raise HTTPException(status_code=404, detail="Notification not found")
    if str(check.data[0]["user_id"]) not in set(get_linked_user_ids(user_id)):
        raise HTTPException(
            status_code=403,
            detail="Not authorized to delete this notification",
        )

    notification_table("ap_notifications").delete().eq("id", notification_id).execute()
    return {"status": "deleted", "notification_id": notification_id}


# ========== APP NOTIFICATION ACTIONS ==========
# NOTE: These endpoints are registered under /api prefix (not /api/notifications)
# to preserve legacy URLs: /api/invites/..., /api/requests/..., /api/challenges/..., /api/push/...

actions_router = APIRouter()


def _mark_notification_read(notification_id: str, action_status: Optional[str] = None):
    """Helper to mark a linked notification as read and optionally update action_status (non-critical)."""
    try:
        update_data: dict[str, Any] = {"read": True}
        if action_status:
            update_data["action_status"] = action_status
        notification_table("ap_notifications").update(update_data).eq("id", notification_id).execute()
    except Exception as e:
        try:
            notification_table("ap_notifications").update({"read": True}).eq("id", notification_id).execute()
        except Exception as fallback_error:
            logger.warning(
                "Failed to mark notification %s as read: %s; fallback failed: %s",
                notification_id,
                e,
                fallback_error,
            )


@actions_router.post("/invites/{invite_id}/respond", response_model=InviteItemModel)
def respond_to_invite(
    invite_id: str,
    req: ActionReq,
    user_id: str = Depends(get_current_user),
):
    """Accept or decline an invite item."""
    validate_uuid(invite_id, "invite_id")

    res = batch2_table("ap_invite_items").select("*").eq("id", invite_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Invite not found")

    item = res.data[0]
    if str(item["user_id"]) not in set(get_linked_user_ids(user_id)):
        raise HTTPException(status_code=403, detail="Not authorized to respond to this invite")

    if item["status"] != "PENDING":
        raise HTTPException(status_code=409, detail=f"Invite already {item['status'].lower()}")

    new_status = "ACCEPTED" if req.action == "accept" else "DECLINED"

    updated = batch2_table("ap_invite_items").update({"status": new_status}).eq("id", invite_id).execute()
    if not updated.data:
        raise HTTPException(status_code=500, detail="Failed to update invite")

    if item.get("notification_id"):
        _mark_notification_read(item["notification_id"], action_status=new_status)

    try:
        member_res = community_table("tribe_members") \
            .select("id, tribe_id, status") \
            .eq("id", invite_id) \
            .in_("user_id", get_linked_user_ids(user_id)).execute()
        if member_res.data and member_res.data[0].get("status") == "INVITED":
            tribe_id = member_res.data[0].get("tribe_id")
            if new_status == "ACCEPTED":
                community_table("tribe_members") \
                    .update({"status": "JOINED"}) \
                    .eq("id", invite_id).execute()
                if tribe_id:
                    tribe_res = community_table("tribes") \
                        .select("member_count") \
                        .eq("id", tribe_id).execute()
                    if tribe_res.data:
                        member_count = tribe_res.data[0].get("member_count") or 0
                        community_table("tribes") \
                            .update({"member_count": member_count + 1}) \
                            .eq("id", tribe_id).execute()
            else:
                community_table("tribe_members") \
                    .delete() \
                    .eq("id", invite_id).execute()
    except Exception as e:
        logger.warning("Failed to update tribe membership for invite %s: %s", invite_id, e)

    row = updated.data[0]
    return InviteItemModel(
        id=str(row["id"]),
        notification_id=str(row["notification_id"]) if row.get("notification_id") else None,
        user_id=str(row["user_id"]),
        from_user_id=str(row["from_user_id"]) if row.get("from_user_id") else None,
        user_name=row.get("user_name"),
        user_bio=row.get("user_bio"),
        avatar_uri=row.get("avatar_uri"),
        status=ActionStatus(row["status"]),
        created_at=datetime.fromisoformat(row["created_at"].replace("Z", "+00:00")),
    )


@actions_router.post("/requests/{request_id}/respond", response_model=RequestItemModel)
def respond_to_request(
    request_id: str,
    req: ActionReq,
    user_id: str = Depends(get_current_user),
):
    """Accept or decline a friend/activity request."""
    validate_uuid(request_id, "request_id")

    res = challenge_table("ap_request_items").select("*").eq("id", request_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Request not found")

    item = res.data[0]
    if str(item["user_id"]) not in set(get_linked_user_ids(user_id)):
        raise HTTPException(status_code=403, detail="Not authorized to respond to this request")

    if item["status"] != "PENDING":
        raise HTTPException(status_code=409, detail=f"Request already {item['status'].lower()}")

    new_status = "ACCEPTED" if req.action == "accept" else "DECLINED"

    updated = challenge_table("ap_request_items").update({"status": new_status}).eq("id", request_id).execute()
    if not updated.data:
        raise HTTPException(status_code=500, detail="Failed to update request")

    if item.get("notification_id"):
        _mark_notification_read(item["notification_id"], action_status=new_status)

    row = updated.data[0]
    return RequestItemModel(
        id=str(row["id"]),
        notification_id=str(row["notification_id"]) if row.get("notification_id") else None,
        user_id=str(row["user_id"]),
        request_type=RequestType(row["request_type"]),
        title=row["title"],
        body=row.get("body"),
        actor_avatar_uri=row.get("actor_avatar_uri"),
        status=ActionStatus(row["status"]),
        created_at=datetime.fromisoformat(row["created_at"].replace("Z", "+00:00")),
    )


@actions_router.post("/challenges/{challenge_id}/respond", response_model=ChallengeItemModel)
def respond_to_challenge(
    challenge_id: str,
    req: ActionReq,
    user_id: str = Depends(get_current_user),
):
    """Join (accept) or decline a challenge invite."""
    validate_uuid(challenge_id, "challenge_id")

    res = batch2_table("ap_challenge_items").select("*").eq("id", challenge_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Challenge item not found")

    item = res.data[0]
    if str(item["user_id"]) not in set(get_linked_user_ids(user_id)):
        raise HTTPException(status_code=403, detail="Not authorized to respond to this challenge")

    if item["status"] != "PENDING":
        raise HTTPException(status_code=409, detail=f"Challenge already {item['status'].lower()}")

    new_status = "ACCEPTED" if req.action == "accept" else "DECLINED"

    updated = batch2_table("ap_challenge_items").update({"status": new_status}).eq("id", challenge_id).execute()
    if not updated.data:
        raise HTTPException(status_code=500, detail="Failed to update challenge")

    if item.get("notification_id"):
        _mark_notification_read(item["notification_id"], action_status=new_status)

    row = updated.data[0]
    return ChallengeItemModel(
        id=str(row["id"]),
        notification_id=str(row["notification_id"]) if row.get("notification_id") else None,
        user_id=str(row["user_id"]),
        challenge_id=str(row["challenge_id"]) if row.get("challenge_id") else None,
        inviter_name=row.get("inviter_name"),
        group_name=row.get("group_name"),
        status=ActionStatus(row["status"]),
        created_at=datetime.fromisoformat(row["created_at"].replace("Z", "+00:00")),
    )


@actions_router.get("/challenges/{challenge_id}", response_model=ChallengeItemModel)
def get_challenge_detail(
    challenge_id: str,
    user_id: str = Depends(get_current_user),
):
    """Fetches challenge item detail."""
    validate_uuid(challenge_id, "challenge_id")

    res = batch2_table("ap_challenge_items").select("*").eq("id", challenge_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Challenge item not found")

    row = res.data[0]
    if str(row["user_id"]) not in set(get_linked_user_ids(user_id)):
        raise HTTPException(status_code=403, detail="Not authorized to view this challenge")

    return ChallengeItemModel(
        id=str(row["id"]),
        notification_id=str(row["notification_id"]) if row.get("notification_id") else None,
        user_id=str(row["user_id"]),
        challenge_id=str(row["challenge_id"]) if row.get("challenge_id") else None,
        inviter_name=row.get("inviter_name"),
        group_name=row.get("group_name"),
        status=ActionStatus(row["status"]),
        created_at=datetime.fromisoformat(row["created_at"].replace("Z", "+00:00")),
    )


# ========== PUSH TOKENS ==========

@actions_router.post("/push/register")
def register_push_token(
    req: PushTokenReq,
    user_id: str = Depends(get_current_user),
):
    """Register or migrate a device push token to the canonical user."""
    if not req.token.strip():
        raise HTTPException(
            status_code=400,
            detail="Token cannot be empty",
        )

    canonical_user_id = resolve_canonical_user_id(
        user_id
    )
    linked_user_ids = get_linked_user_ids(
        canonical_user_id
    )

    existing = (
        notification_table("ap_push_tokens")
        .select("id, user_id")
        .in_("user_id", linked_user_ids)
        .eq("token", req.token)
        .execute()
    )

    if existing.data:
        row = existing.data[0]

        notification_table("ap_push_tokens").update({
            "user_id": canonical_user_id,
            "platform": req.platform,
            "updated_at": datetime.utcnow().isoformat(),
        }).eq(
            "id",
            row["id"],
        ).execute()

        return {
            "status": "updated",
            "token": req.token,
        }

    notification_table("ap_push_tokens").insert({
        "user_id": canonical_user_id,
        "token": req.token,
        "platform": req.platform,
    }).execute()

    return {
        "status": "registered",
        "token": req.token,
    }
