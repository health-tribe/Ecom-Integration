"""Human Support Channels & Callback Request Domain Models (Python 3.9)."""
from dataclasses import dataclass
from datetime import datetime, time, timezone
import re
from typing import Any, Dict, Optional, Tuple
from zoneinfo import ZoneInfo

from customer_support.domain.enums import (
    CallbackAttemptOutcome,
    CallbackStatus,
    DomainCategory,
    HumanChannelType,
    Priority,
)
from customer_support.domain.errors import ValidationError
from customer_support.domain.models import validate_non_empty_text, validate_safe_id


_RAW_PHONE_RE = re.compile(r"^\+?\d[\d\s\-()]{6,18}\d$")
_HHMM_RE = re.compile(r"^(?:[01]\d|2[0-3]):[0-5]\d$")


def validate_canonical_contact_ref(contact_ref: str) -> str:
    """Reject raw telephone numbers so canonical verified identity refs protect customer PII."""
    cleaned = validate_safe_id(contact_ref, "contact_ref")
    if len(cleaned) > 128 or _RAW_PHONE_RE.match(cleaned):
        raise ValidationError(
            "contact_ref must be a canonical verified contact reference (<=128 chars), not a raw phone number"
        )
    return cleaned


def mask_contact_display(raw_or_masked: str) -> str:
    """Return a privacy-safe masked phone representation showing at most last 4 digits."""
    s = (raw_or_masked or "").strip()
    if not s:
        return "******"
    digits = [ch for ch in s if ch.isdigit()]
    if len(digits) >= 4:
        return "******" + "".join(digits[-4:])
    return "******"


def validate_iana_timezone(tz_name: str, field_name: str = "timezone") -> str:
    cleaned = (tz_name or "").strip()
    if not cleaned:
        raise ValidationError(f"{field_name} is required")
    try:
        ZoneInfo(cleaned)
    except Exception as exc:
        raise ValidationError(f"Invalid IANA timezone '{cleaned}'") from exc
    return cleaned


def validate_operating_hours(hours: Dict[str, Any]) -> Dict[str, Any]:
    if not isinstance(hours, dict):
        raise ValidationError("operating_hours must be an object keyed by day mon..sun")
    valid_days = {"mon", "tue", "wed", "thu", "fri", "sat", "sun"}
    out: Dict[str, Any] = {}
    for k, slots in hours.items():
        day = k.strip().lower()
        if day not in valid_days:
            raise ValidationError(f"Invalid operating day '{k}'")
        if not isinstance(slots, list):
            raise ValidationError(f"Operating hours for '{day}' must be a list of [start, end]")
        norm_slots = []
        for slot in slots:
            if not isinstance(slot, (list, tuple)) or len(slot) != 2:
                raise ValidationError(f"Operating slot for '{day}' must be [HH:MM, HH:MM]")
            st, en = slot[0].strip(), slot[1].strip()
            if not _HHMM_RE.match(st) or not _HHMM_RE.match(en) or st >= en:
                raise ValidationError(f"Invalid operating slot [{st}, {en}] on {day}")
            norm_slots.append([st, en])
        out[day] = norm_slots
    return out


def is_within_operating_hours(
    now_utc: datetime,
    *,
    tz_name: str,
    operating_hours: Dict[str, Any],
    holidays: Tuple[str, ...],
) -> bool:
    """Evaluate exact local time window using configured IANA timezone & holiday list."""
    tz = ZoneInfo(tz_name)
    local_dt = (now_utc if now_utc.tzinfo else now_utc.replace(tzinfo=timezone.utc)).astimezone(tz)
    date_str = local_dt.date().isoformat()
    if date_str in holidays:
        return False
    day_key = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")[local_dt.weekday()]
    slots = operating_hours.get(day_key) or []
    cur_t = local_dt.time().replace(tzinfo=None)
    for slot in slots:
        sh, sm = (int(x) for x in str(slot[0]).split(":"))
        eh, em = (int(x) for x in str(slot[1]).split(":"))
        if time(sh, sm) <= cur_t < time(eh, em):
            return True
    return False


@dataclass(frozen=True)
class HumanSupportChannelConfig:
    channel_type: HumanChannelType
    enabled: bool
    operating_timezone: str
    operating_hours: Dict[str, Any]
    holidays: Tuple[str, ...]
    sla_target_seconds: int
    max_attempts: int
    row_version: int = 1
    updated_by: str = "SYSTEM_DEFAULT"
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_iana_timezone(self.operating_timezone, "operating_timezone")
        validate_operating_hours(self.operating_hours)
        if self.sla_target_seconds < 60:
            raise ValidationError("sla_target_seconds must be >= 60")
        if self.max_attempts < 1 or self.max_attempts > 10:
            raise ValidationError("max_attempts must be between 1 and 10")


@dataclass(frozen=True)
class CallbackRequest:
    id: str
    callback_number: str
    customer_id: str
    session_epoch: str
    contact_ref: str
    contact_masked: str
    status: CallbackStatus
    ticket_id: Optional[str]
    chat_session_id: Optional[str]
    domain_category: DomainCategory
    priority: Priority
    is_safety_urgent: bool
    preferred_window_start: Optional[str]
    preferred_window_end: Optional[str]
    customer_timezone: str
    issue_summary: Optional[str]
    explicit_consent_confirmed: bool
    assigned_queue_id: Optional[str]
    assigned_agent_id: Optional[str]
    attempt_count: int
    last_attempt_outcome: Optional[str]
    sla_due_at: Optional[str]
    idempotency_key: str
    payload_hash: str
    row_version: int = 1
    created_at: str = ""
    updated_at: str = ""
    completed_at: Optional[str] = None
    cancelled_at: Optional[str] = None
    cancel_reason: Optional[str] = None

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "callback_id")
        validate_safe_id(self.customer_id, "customer_id")
        validate_canonical_contact_ref(self.contact_ref)
        validate_iana_timezone(self.customer_timezone, "customer_timezone")
        validate_safe_id(self.idempotency_key, "idempotency_key")
        if self.issue_summary is not None:
            validate_non_empty_text(self.issue_summary, "issue_summary", max_len=1000)


@dataclass(frozen=True)
class CallbackHistoryEntry:
    id: str
    callback_id: str
    event_type: str
    actor_id: Optional[str]
    actor_role: str
    from_status: Optional[str]
    to_status: str
    attempt_number: Optional[int] = None
    attempt_outcome: Optional[CallbackAttemptOutcome] = None
    preferred_window_start: Optional[str] = None
    preferred_window_end: Optional[str] = None
    notes_sanitized: Optional[str] = None
    occurred_at: str = ""
