import logging
from typing import Any, Optional

from onesignal_service import send_onesignal_push
from repositories.notifications import notification_table

logger = logging.getLogger("healthtribe.notification_delivery")


def create_app_notification(
    *,
    user_id: str,
    notification_type: str,
    title: str,
    body: str,
    actor_id: Optional[str] = None,
    action_status: Optional[str] = None,
    action_table: Optional[str] = None,
    action_payload: Optional[dict[str, Any]] = None,
    push_data: Optional[dict[str, Any]] = None,
    send_push: bool = True,
) -> Optional[dict[str, Any]]:
    data: dict[str, Any] = {
        "user_id": user_id,
        "notification_type": notification_type,
        "title": title,
        "body": body,
    }
    if actor_id:
        data["actor_id"] = actor_id
    if action_status:
        data["action_status"] = action_status

    response = None
    try:
        response = notification_table("ap_notifications").insert(data).execute()
    except Exception as error:
        fallback_data = {
            "user_id": user_id,
            "type": notification_type,
            "title": title,
            "body": body,
        }
        try:
            response = notification_table("ap_notifications").insert(fallback_data).execute()
        except Exception as fallback_error:
            logger.warning(
                "Failed to create app notification for %s: %s; fallback failed: %s",
                user_id,
                error,
                fallback_error,
            )
            return None

    if not response.data:
        logger.warning("No app notification row returned for user %s", user_id)
        return None

    notification = response.data[0]
    notification_id = notification.get("id")
    notification.setdefault("notification_type", notification.get("type", notification_type))
    if action_status and not notification.get("action_status"):
        notification["action_status"] = action_status

    if action_table and action_payload and notification_id:
        payload = {"notification_id": notification_id, **action_payload}
        try:
            if action_table == "ap_request_items":
                from repositories.challenges import challenge_table
                challenge_table(action_table).insert(payload).execute()
            else:
                from repositories.community_compat import final_db_table
                final_db_table(action_table).insert(payload).execute()
        except Exception as error:
            logger.warning(
                "Failed to create %s row for notification %s: %s",
                action_table,
                notification_id,
                error,
            )

    if send_push:
        send_onesignal_push(
            user_id=user_id,
            title=title,
            body=body,
            data={
                "notification_id": str(notification_id or ""),
                "notification_type": notification_type,
                **(push_data or {}),
            },
        )

    return notification
