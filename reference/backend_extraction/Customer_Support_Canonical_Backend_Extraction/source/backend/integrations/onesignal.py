import logging
from typing import Any, Optional

import httpx

from env_config import first_env
from repositories.notifications import notification_table

logger = logging.getLogger("healthtribe.onesignal")

ONESIGNAL_API_URL = "https://api.onesignal.com/notifications?c=push"


def _onesignal_app_id() -> str:
    return first_env("ONESIGNAL_APP_ID", "ONE_SIGNAL_APP_ID") or ""


def _onesignal_api_key() -> str:
    return (
        first_env(
            "ONESIGNAL_REST_API_KEY",
            "ONESIGNAL_APP_API_KEY",
            "ONE_SIGNAL_REST_API_KEY",
        )
        or ""
    )


def _authorization_header(api_key: str) -> str:
    if api_key.startswith(("Key ", "Basic ", "Bearer ")):
        return api_key
    return f"Key {api_key}"


def _onesignal_ids_for_user(user_id: str) -> list[str]:
    try:
        response = (
            notification_table("ap_push_tokens")
            .select("token")
            .eq("user_id", user_id)
            .execute()
        )
    except Exception as error:
        logger.warning("Failed to fetch OneSignal IDs for %s: %s", user_id, error)
        return []

    ids: list[str] = []
    seen: set[str] = set()
    for row in response.data or []:
        token = str(row.get("token") or "").strip()
        if token and token not in seen:
            seen.add(token)
            ids.append(token)
    return ids


def send_onesignal_push(
    *,
    user_id: str,
    title: str,
    body: str,
    data: Optional[dict[str, Any]] = None,
) -> bool:
    app_id = _onesignal_app_id().strip()
    api_key = _onesignal_api_key().strip()
    if not app_id or not api_key:
        logger.info("OneSignal push skipped: missing ONESIGNAL_APP_ID or API key")
        return False

    aliases: dict[str, list[str]] = {"external_id": [user_id]}
    onesignal_ids = _onesignal_ids_for_user(user_id)
    if onesignal_ids:
        aliases["onesignal_id"] = onesignal_ids

    payload: dict[str, Any] = {
        "app_id": app_id,
        "headings": {"en": title},
        "contents": {"en": body or title},
        "include_aliases": aliases,
        "target_channel": "push",
    }
    if data:
        payload["custom_data"] = data

    try:
        response = httpx.post(
            ONESIGNAL_API_URL,
            headers={
                "Authorization": _authorization_header(api_key),
                "Content-Type": "application/json",
            },
            json=payload,
            timeout=10,
        )
        if response.status_code >= 400:
            logger.warning(
                "OneSignal push failed for %s: %s %s",
                user_id,
                response.status_code,
                response.text[:500],
            )
            return False
        return True
    except Exception as error:
        logger.warning("OneSignal push failed for %s: %s", user_id, error)
        return False
