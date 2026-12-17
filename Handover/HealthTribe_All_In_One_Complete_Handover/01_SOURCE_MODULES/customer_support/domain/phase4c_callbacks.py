"""Human Support Channels & Callback Request Domain Models (Python 3.9)."""
from dataclasses import dataclass
from datetime import datetime, time, timedelta, timezone
import re
from typing import Any, Dict, List, Optional, Sequence, Tuple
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
_SLOT_CODE_RE = re.compile(r"^[A-Za-z0-9_-]{2,24}$")

DEFAULT_CALLBACK_TIMEZONE = "Asia/Kolkata"
DEFAULT_CALLBACK_WINDOWS: Tuple[Dict[str, Any], ...] = (
    {
        "slot_code": "09_12",
        "label": "9 AM–12 PM",
        "start_local": "09:00",
        "end_local": "12:00",
        "capacity": 20,
    },
    {
        "slot_code": "12_15",
        "label": "12 PM–3 PM",
        "start_local": "12:00",
        "end_local": "15:00",
        "capacity": 20,
    },
    {
        "slot_code": "15_18",
        "label": "3 PM–6 PM",
        "start_local": "15:00",
        "end_local": "18:00",
        "capacity": 20,
    },
)


def default_callback_operating_hours() -> Dict[str, Any]:
    return {
        "mon": [["09:00", "18:00"]],
        "tue": [["09:00", "18:00"]],
        "wed": [["09:00", "18:00"]],
        "thu": [["09:00", "18:00"]],
        "fri": [["09:00", "18:00"]],
        "sat": [],
        "sun": [],
    }


def validate_callback_windows(
    windows: Sequence[Dict[str, Any]],
) -> Tuple[Dict[str, Any], ...]:
    if not isinstance(windows, (list, tuple)) or not windows:
        raise ValidationError("callback_windows must be a non-empty list of scheduling slots")
    if len(windows) > 3:
        raise ValidationError("At most 3 scheduling callback windows may be configured; Any available is advisory only")
    seen_codes = set()
    normalized: List[Dict[str, Any]] = []
    for item in windows:
        if not isinstance(item, dict):
            raise ValidationError("Each callback window must be an object")
        code = str(item.get("slot_code") or "").strip()
        if not _SLOT_CODE_RE.match(code) or code.upper() in {"ANY", "ANY_AVAILABLE", "ANYTIME"}:
            raise ValidationError(f"Invalid callback slot_code '{code}'")
        if code in seen_codes:
            raise ValidationError(f"Duplicate callback slot_code '{code}'")
        seen_codes.add(code)
        label = validate_non_empty_text(str(item.get("label") or code), "label", max_len=64)
        st = str(item.get("start_local") or "").strip()
        en = str(item.get("end_local") or "").strip()
        if not _HHMM_RE.match(st) or not _HHMM_RE.match(en) or st >= en:
            raise ValidationError(f"Invalid callback window [{st}, {en}] for {code}")
        cap = item.get("capacity", 20)
        if isinstance(cap, bool) or not isinstance(cap, int) or cap < 1 or cap > 500:
            raise ValidationError(f"Callback window '{code}' capacity must be an integer between 1 and 500")
        normalized.append(
            {
                "slot_code": code,
                "label": label,
                "start_local": st,
                "end_local": en,
                "capacity": cap,
            }
        )
    normalized.sort(key=lambda w: (w["start_local"], w["end_local"]))
    for idx in range(len(normalized) - 1):
        if normalized[idx]["end_local"] > normalized[idx + 1]["start_local"]:
            raise ValidationError("Callback windows must not overlap")
    return tuple(normalized)


def _hhmm_to_time(hhmm: str) -> time:
    sh, sm = (int(x) for x in hhmm.split(":"))
    return time(sh, sm)


def summarize_operating_envelope(operating_hours: Dict[str, Any]) -> Tuple[List[str], Optional[str], Optional[str]]:
    days_order = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")
    working_days = [d for d in days_order if operating_hours.get(d)]
    starts: List[str] = []
    ends: List[str] = []
    for d in working_days:
        for slot in operating_hours.get(d) or []:
            starts.append(str(slot[0]))
            ends.append(str(slot[1]))
    return working_days, (min(starts) if starts else None), (max(ends) if ends else None)


def is_window_within_configured_hours(
    win_start: datetime,
    win_end: datetime,
    *,
    tz_name: str,
    operating_hours: Dict[str, Any],
    holidays: Tuple[str, ...],
) -> Tuple[bool, Optional[str]]:
    """Verify [win_start, win_end] stays strictly inside one active working day & excludes holidays."""
    if win_start >= win_end:
        return False, "INVALID_RANGE"
    tz = ZoneInfo(tz_name)
    st_loc = (win_start if win_start.tzinfo else win_start.replace(tzinfo=timezone.utc)).astimezone(tz)
    en_loc = (win_end if win_end.tzinfo else win_end.replace(tzinfo=timezone.utc)).astimezone(tz)
    # Must fall within a single local calendar date (or exact midnight end if configured, though 18:00 max)
    if st_loc.date() != en_loc.date():
        return False, "CROSSES_DAY_BOUNDARY"
    d_iso = st_loc.date().isoformat()
    if d_iso in holidays:
        return False, "HOLIDAY"
    day_key = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")[st_loc.weekday()]
    day_intervals = operating_hours.get(day_key) or []
    if not day_intervals:
        return False, "NON_WORKING_DAY"
    st_t = st_loc.time().replace(tzinfo=None)
    en_t = en_loc.time().replace(tzinfo=None)
    for iv in day_intervals:
        iv_s = _hhmm_to_time(str(iv[0]))
        iv_e = _hhmm_to_time(str(iv[1]))
        if iv_s <= st_t and en_t <= iv_e:
            return True, None
    return False, "OUTSIDE_OPERATING_HOURS"


def compute_callback_schedule_metadata(
    cfg: "HumanSupportChannelConfig",
    now_utc: datetime,
    active_callbacks: Sequence["CallbackRequest"] = (),
    *,
    active_counts: Optional[Tuple[Dict[str, int], Dict[Tuple[str, str], int]]] = None,
    max_working_days: int = 5,
    max_calendar_scan: int = 21,
) -> Dict[str, Any]:
    """Compute authoritative dated callback slots, per-slot remaining capacity, and advisory options."""
    tz = ZoneInfo(cfg.operating_timezone)
    now_aware = now_utc if now_utc.tzinfo else now_utc.replace(tzinfo=timezone.utc)
    now_loc = now_aware.astimezone(tz)
    today_loc = now_loc.date()

    if active_counts is not None:
        slot_id_counts = dict(active_counts[0])
        win_counts = dict(active_counts[1])
    else:
        slot_id_counts = {}
        win_counts = {}
        for cb in active_callbacks:
            if cb.status in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}:
                continue
            eff_sid = cb.scheduled_slot_id or cb.preferred_slot_id
            if eff_sid:
                slot_id_counts[eff_sid] = slot_id_counts.get(eff_sid, 0) + 1
            elif cb.preferred_window_start and cb.preferred_window_end:
                try:
                    ws = datetime.fromisoformat(cb.preferred_window_start.replace("Z", "+00:00")).astimezone(timezone.utc).isoformat()
                    we = datetime.fromisoformat(cb.preferred_window_end.replace("Z", "+00:00")).astimezone(timezone.utc).isoformat()
                    win_counts[(ws, we)] = win_counts.get((ws, we), 0) + 1
                except Exception:
                    pass

    eligible_slots: List[Dict[str, Any]] = []
    any_available_options: List[Dict[str, Any]] = []
    next_working_day_iso: Optional[str] = None
    found_working_days = 0

    for offset in range(max_calendar_scan):
        d_obj = today_loc + timedelta(days=offset)
        d_iso = d_obj.isoformat()
        if d_iso in cfg.holidays:
            continue
        day_key = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")[d_obj.weekday()]
        day_intervals = cfg.operating_hours.get(day_key) or []
        if not day_intervals:
            continue

        day_slots: List[Dict[str, Any]] = []
        day_open_utc: Optional[datetime] = None
        day_close_utc: Optional[datetime] = None
        for win in cfg.callback_windows:
            code = str(win["slot_code"])
            st_loc_str = str(win["start_local"])
            en_loc_str = str(win["end_local"])
            cap = int(win["capacity"])
            st_loc_dt = datetime.combine(d_obj, _hhmm_to_time(st_loc_str), tzinfo=tz)
            en_loc_dt = datetime.combine(d_obj, _hhmm_to_time(en_loc_str), tzinfo=tz)
            st_utc_iso = st_loc_dt.astimezone(timezone.utc).isoformat()
            en_utc_iso = en_loc_dt.astimezone(timezone.utc).isoformat()
            slot_id = f"{d_iso}:{code}"

            in_hours = any(
                _hhmm_to_time(str(iv[0])) <= _hhmm_to_time(st_loc_str)
                and _hhmm_to_time(en_loc_str) <= _hhmm_to_time(str(iv[1]))
                for iv in day_intervals
            )
            if not in_hours:
                continue

            if day_open_utc is None or st_loc_dt < day_open_utc:
                day_open_utc = st_loc_dt
            if day_close_utc is None or en_loc_dt > day_close_utc:
                day_close_utc = en_loc_dt

            booked = slot_id_counts.get(slot_id, 0) + win_counts.get((st_utc_iso, en_utc_iso), 0)
            remaining = max(0, cap - booked)
            not_expired = now_loc < (en_loc_dt - timedelta(minutes=15))
            avail = cfg.enabled and not_expired and remaining > 0
            reason: Optional[str] = None
            if not cfg.enabled:
                reason = "CHANNEL_DISABLED"
            elif not not_expired:
                reason = "WINDOW_EXPIRED"
            elif remaining <= 0:
                reason = "CAPACITY_FULL"

            slot_entry = {
                "slot_id": slot_id,
                "slot_code": code,
                "label": str(win["label"]),
                "date_local": d_iso,
                "start_local": st_loc_str,
                "end_local": en_loc_str,
                "start_iso": st_utc_iso,
                "end_iso": en_utc_iso,
                "capacity": cap,
                "booked_count": booked,
                "remaining_capacity": remaining,
                "available": avail,
                "unavailable_reason": reason,
            }
            day_slots.append(slot_entry)
            eligible_slots.append(slot_entry)

        if day_slots and day_open_utc is not None and day_close_utc is not None:
            any_avail = any(s["available"] for s in day_slots)
            if any_avail and next_working_day_iso is None:
                next_working_day_iso = d_iso
            any_available_options.append(
                {
                    "slot_id": f"{d_iso}:ANY_AVAILABLE",
                    "slot_code": "ANY_AVAILABLE",
                    "label": f"Any available window ({day_open_utc.strftime('%-I %p')}–{day_close_utc.strftime('%-I %p')} IST)".replace("AM", "AM").replace("PM", "PM"),
                    "date_local": d_iso,
                    "start_local": day_open_utc.strftime("%H:%M"),
                    "end_local": day_close_utc.strftime("%H:%M"),
                    "start_iso": day_open_utc.astimezone(timezone.utc).isoformat(),
                    "end_iso": day_close_utc.astimezone(timezone.utc).isoformat(),
                    "available": any_avail,
                    "advisory_only": True,
                    "is_scheduling_slot": False,
                }
            )
            if any_avail:
                found_working_days += 1
                if found_working_days >= max_working_days:
                    break

    working_days, open_t, close_t = summarize_operating_envelope(cfg.operating_hours)
    return {
        "working_days": working_days,
        "opening_time": open_t or "09:00",
        "closing_time": close_t or "18:00",
        "next_working_day_iso": next_working_day_iso,
        "eligible_slots": eligible_slots,
        "any_available_options": any_available_options,
    }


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
    callback_windows: Tuple[Dict[str, Any], ...] = DEFAULT_CALLBACK_WINDOWS
    row_version: int = 1
    updated_by: str = "SYSTEM_DEFAULT"
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_iana_timezone(self.operating_timezone, "operating_timezone")
        validate_operating_hours(self.operating_hours)
        validate_callback_windows(self.callback_windows)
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
    preferred_slot_id: Optional[str] = None
    preferred_slot_code: Optional[str] = None
    scheduled_slot_id: Optional[str] = None
    scheduled_slot_code: Optional[str] = None
    source_surface: str = "CUSTOMER_CARE"
    assigned_team_id: Optional[str] = None
    assignment_reason: Optional[str] = None
    next_action: Optional[str] = None
    last_call_mode: Optional[str] = None
    last_duration_seconds: Optional[int] = None
    last_disposition: Optional[str] = None
    enquiry_closed_without_ticket: bool = False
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
    duration_seconds: Optional[int] = None
    disposition: Optional[str] = None
    next_action: Optional[str] = None
    call_mode: Optional[str] = None
    linked_ticket_id: Optional[str] = None
    assigned_queue_id: Optional[str] = None
    assigned_agent_id: Optional[str] = None
    occurred_at: str = ""


def compute_callback_operational_flags(
    cb: CallbackRequest,
    now_utc: datetime,
    *,
    tz_name: str = DEFAULT_CALLBACK_TIMEZONE,
) -> Dict[str, Any]:
    """Compute overdue/due-today SLA status and derived next action safely."""
    now_norm = now_utc if now_utc.tzinfo is not None else now_utc.replace(tzinfo=timezone.utc)
    is_active = cb.status not in {CallbackStatus.COMPLETED, CallbackStatus.CANCELLED}
    is_overdue = False
    sla_remaining_seconds: Optional[int] = None
    if cb.sla_due_at:
        try:
            due_dt = datetime.fromisoformat(cb.sla_due_at.replace("Z", "+00:00"))
            if due_dt.tzinfo is None:
                due_dt = due_dt.replace(tzinfo=timezone.utc)
            delta_s = int((due_dt - now_norm).total_seconds())
            sla_remaining_seconds = delta_s
            if is_active and delta_s < 0:
                is_overdue = True
        except Exception:
            pass

    tz = ZoneInfo(tz_name or DEFAULT_CALLBACK_TIMEZONE)
    today_local = now_norm.astimezone(tz).date().isoformat()
    is_due_today = False
    for ts in (cb.preferred_window_start, cb.sla_due_at):
        if not ts:
            continue
        try:
            dt = datetime.fromisoformat(ts.replace("Z", "+00:00"))
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
            if is_active and dt.astimezone(tz).date().isoformat() == today_local:
                is_due_today = True
                break
        except Exception:
            pass

    derived_next = cb.next_action
    if not derived_next:
        if not is_active:
            derived_next = "NONE"
        elif cb.is_safety_urgent and not cb.ticket_id:
            derived_next = "ESCALATE_SAFETY"
        elif cb.status in {CallbackStatus.REQUESTED, CallbackStatus.ASSIGNED, CallbackStatus.SCHEDULED}:
            derived_next = "DIAL"
        else:
            derived_next = "FOLLOW_UP_CALL"

    return {
        "is_active": is_active,
        "is_overdue": is_overdue,
        "is_due_today": is_due_today,
        "sla_remaining_seconds": sla_remaining_seconds,
        "derived_next_action": derived_next,
    }
