"""
from repositories.community_compat import final_db_table
Public Event RSVPs router.

Powers the residential community RSVP form at /rsvp/celebrate-you on the
learn-hub web app. Open POST/GET endpoints (no auth) for submissions and live
counter; admin-protected endpoints for listing and CSV export.

First event: "Celebrate You" — Mother's Day 2026 (slug: celebrate-you-2026)
Cutoff: 2026-05-10 10:00 IST (= 2026-05-10 04:30 UTC).
"""

import csv
import io
import logging
import re
from datetime import datetime, timezone
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field, field_validator

from database import service_client
from routers.admin import require_admin_role
from repositories.events import (
    list_event_rsvps_for_stats,
    list_event_rsvps_admin,
    list_event_rsvps_csv,
)

logger = logging.getLogger("healthtribe.events")

router = APIRouter()

# ---------------------------------------------------------------------------
# Event registry
#   Each event has a slug (URL-safe), a display name, and a hard cutoff.
#   Adding a new event = add an entry here + use the slug on the public page.
# ---------------------------------------------------------------------------

EVENTS = {
    "celebrate-you-2026": {
        "name": "Celebrate You — Mother's Day 2026",
        "cutoff_utc": datetime(2026, 5, 10, 4, 30, 0, tzinfo=timezone.utc),  # 10:00 IST
        "active": True,
    },
}


def _get_event(slug: str) -> dict:
    event = EVENTS.get(slug)
    if not event or not event.get("active"):
        raise HTTPException(status_code=404, detail="Event not found")
    return event


def _is_past_cutoff(event: dict) -> bool:
    return datetime.now(timezone.utc) >= event["cutoff_utc"]


# ---------------------------------------------------------------------------
# Models
# ---------------------------------------------------------------------------

MOBILE_RE = re.compile(r"^[6-9]\d{9}$")  # India 10-digit, starts 6/7/8/9


class RsvpCreate(BaseModel):
    event_slug: str = Field(..., min_length=1, max_length=80)
    name: str = Field(..., min_length=1, max_length=100)
    mobile: str = Field(..., min_length=10, max_length=20)
    flat_no: str = Field(..., min_length=1, max_length=20)
    members: List[str] = Field(default_factory=list, max_length=8)

    @field_validator("name", "flat_no")
    @classmethod
    def _strip_required(cls, v: str) -> str:
        v = (v or "").strip()
        if not v:
            raise ValueError("must not be empty")
        return v

    @field_validator("mobile")
    @classmethod
    def _validate_mobile(cls, v: str) -> str:
        # Strip everything except digits, drop leading +91 / 91 / 0
        digits = re.sub(r"\D", "", v or "")
        if digits.startswith("91") and len(digits) == 12:
            digits = digits[2:]
        elif digits.startswith("0") and len(digits) == 11:
            digits = digits[1:]
        if not MOBILE_RE.match(digits):
            raise ValueError("must be a valid 10-digit Indian mobile number")
        return digits

    @field_validator("members")
    @classmethod
    def _clean_members(cls, v: List[str]) -> List[str]:
        cleaned = [(m or "").strip() for m in (v or [])]
        return [m for m in cleaned if m][:8]


class RsvpEntry(BaseModel):
    id: str
    event_slug: str
    name: str
    mobile: str
    flat_no: str
    members: List[str]
    created_at: str


class RsvpStats(BaseModel):
    event_slug: str
    rsvp_count: int
    people_count: int
    cutoff_passed: bool
    cutoff_at: str
    recent_name: Optional[str] = None
    recent_flat: Optional[str] = None
    recent_extras: int = 0


# ---------------------------------------------------------------------------
# Public endpoints (no auth)
# ---------------------------------------------------------------------------

@router.post("/rsvp", response_model=RsvpEntry, status_code=201)
def submit_rsvp(body: RsvpCreate, request: Request):
    """Public endpoint — no auth required. Creates an RSVP entry."""
    event = _get_event(body.event_slug)
    if _is_past_cutoff(event):
        raise HTTPException(status_code=410, detail="RSVPs are closed for this event")

    # Lightweight duplicate guard: same flat + mobile within last 60s = ignore
    try:
        recent = (
            final_db_table("event_rsvps")
            .select("id, name, flat_no, mobile, members, created_at, event_slug")
            .eq("event_slug", body.event_slug)
            .eq("mobile", body.mobile)
            .eq("flat_no", body.flat_no.upper())
            .order("created_at", desc=True)
            .limit(1)
            .execute()
        )
        if recent.data:
            last = recent.data[0]
            last_ts = datetime.fromisoformat(last["created_at"].replace("Z", "+00:00"))
            if (datetime.now(timezone.utc) - last_ts).total_seconds() < 60:
                return RsvpEntry(
                    id=str(last["id"]),
                    event_slug=last["event_slug"],
                    name=last["name"],
                    mobile=last["mobile"],
                    flat_no=last["flat_no"],
                    members=last.get("members") or [],
                    created_at=last["created_at"],
                )
    except HTTPException:
        raise
    except Exception as e:
        logger.warning("Duplicate guard lookup failed: %s", e)

    payload = {
        "event_slug": body.event_slug,
        "name": body.name,
        "mobile": body.mobile,
        "flat_no": body.flat_no.upper(),
        "members": body.members,
        "user_agent": (request.headers.get("user-agent") or "")[:500],
        "ip_address": (request.client.host if request.client else None),
    }

    try:
        res = final_db_table("event_rsvps").insert(payload).execute()
    except Exception as e:
        logger.error("Insert event RSVP error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to submit RSVP")

    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to submit RSVP")

    row = res.data[0]
    return RsvpEntry(
        id=str(row["id"]),
        event_slug=row["event_slug"],
        name=row["name"],
        mobile=row["mobile"],
        flat_no=row["flat_no"],
        members=row.get("members") or [],
        created_at=row["created_at"],
    )


@router.get("/rsvp/stats", response_model=RsvpStats)
def get_rsvp_stats(event_slug: str = "celebrate-you-2026"):
    """Public counter endpoint. Returns count + most-recent name/flat (no PII like mobile)."""
    event = _get_event(event_slug)

    try:
        rows = list_event_rsvps_for_stats(event_slug)
    except Exception as e:
        logger.error("Fetch event RSVP stats error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch RSVP stats")

    rsvp_count = len(rows)
    people_count = sum(1 + len(row.get("members") or []) for row in rows)
    recent = rows[0] if rows else None

    return RsvpStats(
        event_slug=event_slug,
        rsvp_count=rsvp_count,
        people_count=people_count,
        cutoff_passed=_is_past_cutoff(event),
        cutoff_at=event["cutoff_utc"].isoformat().replace("+00:00", "Z"),
        recent_name=(recent or {}).get("name"),
        recent_flat=(recent or {}).get("flat_no"),
    )

# ---------------------------------------------------------------------------
# Admin endpoints (require admin role)
# ---------------------------------------------------------------------------

@router.get("/admin/rsvps")
def admin_list_rsvps(
    event_slug: str = "celebrate-you-2026",
    user_id: str = Depends(require_admin_role),
):
    """Admin-only ? full list of RSVPs incl. mobile + IP for the given event."""
    event = _get_event(event_slug)

    try:
        rows = list_event_rsvps_admin(event_slug)
    except Exception as e:
        logger.error("Admin list event RSVPs error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to fetch RSVPs")

    people_count = sum(1 + len(row.get("members") or []) for row in rows)

    return {
        "event_slug": event_slug,
        "event_name": event["name"],
        "cutoff_at": event["cutoff_utc"].isoformat().replace("+00:00", "Z"),
        "cutoff_passed": _is_past_cutoff(event),
        "rsvp_count": len(rows),
        "people_count": people_count,
        "rsvps": rows,
    }


@router.get("/admin/rsvps/csv")
def admin_export_rsvps_csv(
    event_slug: str = "celebrate-you-2026",
    user_id: str = Depends(require_admin_role),
):
    """Admin-only CSV export of all RSVPs for the given event."""
    _get_event(event_slug)

    try:
        rows = list_event_rsvps_csv(event_slug)
    except Exception as e:
        logger.error("Admin CSV event RSVPs error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to export RSVPs")

    buf = io.StringIO()
    writer = csv.writer(buf)

    writer.writerow([
        "Name",
        "Mobile",
        "Flat",
        "Members",
        "People Count",
        "Submitted At",
        "IP Address",
        "User Agent",
    ])

    for row in rows:
        members = row.get("members") or []
        writer.writerow([
            row.get("name", ""),
            row.get("mobile", ""),
            row.get("flat_no", ""),
            ", ".join(members),
            1 + len(members),
            row.get("created_at", ""),
            row.get("ip_address", ""),
            row.get("user_agent", ""),
        ])

    csv_bytes = buf.getvalue().encode("utf-8-sig")
    filename = f"rsvps-{event_slug}-{datetime.utcnow().strftime('%Y%m%d')}.csv"

    return StreamingResponse(
        iter([csv_bytes]),
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


@router.delete("/admin/rsvps/{rsvp_id}")
def admin_delete_rsvp(rsvp_id: str, user_id: str = Depends(require_admin_role)):
    """Admin-only — delete a single RSVP entry."""
    try:
        final_db_table("event_rsvps").delete().eq("id", rsvp_id).execute()
    except Exception as e:
        logger.error("Admin delete event RSVP error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to delete RSVP")
    return {"deleted": True, "id": rsvp_id}
