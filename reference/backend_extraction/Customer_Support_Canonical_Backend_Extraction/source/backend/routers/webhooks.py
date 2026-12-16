import logging
import os
from typing import Any, Optional

from fastapi import APIRouter, HTTPException, Request

from database import service_client
from repositories.community_compat import batch2_table

logger = logging.getLogger("healthtribe.webhooks")

router = APIRouter()


@router.post("/msg91")
async def receive_msg91_webhook(request: Request, token: Optional[str] = None) -> dict[str, Any]:
    """Receive MSG91 delivery/status callbacks.

    Configure MSG91 with:
    /api/webhooks/msg91?token=<MSG91_WEBHOOK_SECRET>
    """
    expected_token = os.environ.get("MSG91_WEBHOOK_SECRET", "").strip()
    if expected_token and token != expected_token:
        raise HTTPException(status_code=403, detail="Invalid webhook token")

    try:
        payload = await request.json()
    except Exception:
        body = await request.body()
        payload = {"raw_body": body.decode("utf-8", errors="replace")}

    request_id = None
    reports = None
    event_record = None
    if isinstance(payload, dict):
        request_id = payload.get("requestId") or payload.get("request_id")
        reports = payload.get("report")
        event_record = _build_msg91_event_record(payload)
    report_count = len(reports) if isinstance(reports, list) else 0

    stored = False
    if event_record:
        stored = _store_msg91_event(event_record)

    logger.info(
        "MSG91 webhook received request_id=%s reports=%s stored=%s payload=%s",
        request_id,
        report_count,
        stored,
        payload,
    )

    return {
        "ok": True,
        "received": True,
        "request_id": request_id,
        "reports": report_count,
        "stored": stored,
    }


def _build_msg91_event_record(payload: dict[str, Any]) -> dict[str, Any]:
    return {
        "uuid": payload.get("UUID"),
        "crqid": payload.get("CRQID"),
        "requested_at": payload.get("requestedAt"),
        "request_id": payload.get("requestId") or payload.get("request_id"),
        "tel_num": payload.get("telNum"),
        "country_name": payload.get("countryName"),
        "status": payload.get("status"),
        "event_name": payload.get("eventName"),
        "event": payload.get("event"),
        "sender_id": payload.get("senderId"),
        "delivery_time": payload.get("deliveryTime"),
        "credit": payload.get("credit"),
        "sms_length": payload.get("smsLength"),
        "pause_reason": payload.get("pauseReason"),
        "voice_retry_count": payload.get("voiceRetryCount"),
        "otp_retry": payload.get("otpRetry"),
        "verified": payload.get("verified"),
        "otp_ver_count": payload.get("otpVerCount"),
        "failure_reason": payload.get("failureReason"),
        "user_ip": payload.get("userIp"),
        "flow_id": payload.get("flowID"),
        "dlt_te_id": payload.get("DLT_TE_ID"),
        "campaign_name": payload.get("campaignName"),
        "telecom_circle": payload.get("telecomCircle"),
        "circle_description": payload.get("circleDescription"),
        "ts": payload.get("ts"),
        "raw_payload": payload,
    }


def _store_msg91_event(event_record: dict[str, Any]) -> bool:
    try:
        batch2_table("msg91_webhook_events").insert(event_record).execute()
        return True
    except Exception as e:
        logger.warning("MSG91 webhook event was not stored: %s", e)
        return False
