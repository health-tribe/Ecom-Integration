"""Deterministic IANA business-calendar math across DST, holidays, and exceptions (Python 3.9)."""
from datetime import date, datetime, time, timedelta, timezone
import re
from typing import Any, Dict, List, Optional, Set, Tuple
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from customer_support.domain.errors import ValidationError


WEEKDAY_KEYS: Tuple[str, ...] = ("mon", "tue", "wed", "thu", "fri", "sat", "sun")
_TIME_RE = re.compile(r"^([01]\d|2[0-3]):([0-5]\d)$|^24:00$")
_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def parse_utc(value: str) -> datetime:
    dt = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def format_utc(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).isoformat(timespec="microseconds")


def validate_iana_timezone(tz_name: str) -> ZoneInfo:
    if not isinstance(tz_name, str) or not tz_name.strip():
        raise ValidationError("Invalid IANA timezone identifier")
    try:
        return ZoneInfo(tz_name.strip())
    except (ZoneInfoNotFoundError, KeyError, ValueError) as exc:
        raise ValidationError("Unknown IANA timezone: " + tz_name) from exc


def _parse_hhmm_minutes(raw: str) -> int:
    if not isinstance(raw, str) or not _TIME_RE.fullmatch(raw):
        raise ValidationError("Invalid HH:MM time string: " + repr(raw))
    hh, mm = raw.split(":")
    return int(hh) * 60 + int(mm)


def _validate_day_intervals(intervals: Any, day_label: str) -> List[Tuple[int, int]]:
    if not isinstance(intervals, (list, tuple)):
        raise ValidationError(f"Working hours for {day_label} must be a list of [start, end]")
    parsed: List[Tuple[int, int]] = []
    for item in intervals:
        if not isinstance(item, (list, tuple)) or len(item) != 2:
            raise ValidationError(f"Invalid interval in {day_label}")
        s_min = _parse_hhmm_minutes(str(item[0]))
        e_min = _parse_hhmm_minutes(str(item[1]))
        if s_min >= e_min:
            raise ValidationError(f"Interval start must be before end in {day_label}")
        parsed.append((s_min, e_min))
    parsed.sort(key=lambda x: x[0])
    for idx in range(1, len(parsed)):
        if parsed[idx][0] < parsed[idx - 1][1]:
            raise ValidationError(f"Overlapping intervals in {day_label}")
    return parsed


def validate_working_hours(working_hours: Dict[str, Any]) -> None:
    if not isinstance(working_hours, dict) or not working_hours:
        raise ValidationError("working_hours dictionary must be provided")
    unknown = set(working_hours.keys()) - set(WEEKDAY_KEYS)
    if unknown:
        raise ValidationError("Unknown weekday keys in working_hours: " + ", ".join(sorted(unknown)))
    has_any_hours = False
    for day_key, intervals in working_hours.items():
        parsed = _validate_day_intervals(intervals, day_key)
        if parsed:
            has_any_hours = True
    if not has_any_hours:
        raise ValidationError("Calendar must have at least one working interval unless continuous 24x7")


def validate_holidays(holidays: Tuple[str, ...]) -> None:
    for item in holidays:
        if not isinstance(item, str) or not _DATE_RE.fullmatch(item):
            raise ValidationError("Invalid ISO holiday date: " + repr(item))
        date.fromisoformat(item)


def validate_calendar_exceptions(exceptions: Tuple[Dict[str, Any], ...]) -> None:
    seen_dates: Set[str] = set()
    for ex in exceptions:
        if not isinstance(ex, dict):
            raise ValidationError("Calendar exception must be an object")
        d_str = str(ex.get("date") or "")
        if not _DATE_RE.fullmatch(d_str):
            raise ValidationError("Invalid exception date: " + d_str)
        date.fromisoformat(d_str)
        if d_str in seen_dates:
            raise ValidationError("Duplicate calendar exception for date: " + d_str)
        seen_dates.add(d_str)
        closed = bool(ex.get("closed", False))
        if not closed:
            _validate_day_intervals(ex.get("working_hours", []), d_str)


def _is_nonexistent_local(day: date, minutes: int, tz: ZoneInfo) -> bool:
    hh, mm = minutes // 60, minutes % 60
    dt0 = datetime(day.year, day.month, day.day, hh, mm, tzinfo=tz, fold=0)
    rt0 = dt0.astimezone(timezone.utc).astimezone(tz)
    return (rt0.year, rt0.month, rt0.day, rt0.hour, rt0.minute) != (
        day.year,
        day.month,
        day.day,
        hh,
        mm,
    )


def _spring_forward_transition_utc(day: date, tz: ZoneInfo) -> Optional[datetime]:
    start_naive = datetime(day.year, day.month, day.day, 0, 0)
    prev_offset = start_naive.replace(tzinfo=tz, fold=0).utcoffset()
    for step in range(1, 24 * 60 + 1):
        probe_utc = start_naive.replace(tzinfo=tz, fold=0).astimezone(timezone.utc) + timedelta(
            minutes=step
        )
        cur_offset = probe_utc.astimezone(tz).utcoffset()
        if prev_offset is not None and cur_offset is not None and cur_offset > prev_offset:
            return probe_utc
    return None


def _local_point_to_utc(day: date, minutes: int, tz: ZoneInfo, *, fold: int = 0) -> datetime:
    if minutes >= 1440:
        next_day = day + timedelta(days=1)
        return datetime(
            next_day.year, next_day.month, next_day.day, 0, 0, tzinfo=tz, fold=0
        ).astimezone(timezone.utc)
    if _is_nonexistent_local(day, minutes, tz):
        # Nonexistent local time (spring-forward gap): clamp deterministically to exact transition UTC instant.
        transition_utc = _spring_forward_transition_utc(day, tz)
        if transition_utc is not None:
            return transition_utc
    return datetime(
        day.year, day.month, day.day, minutes // 60, minutes % 60, tzinfo=tz, fold=fold
    ).astimezone(timezone.utc)


def _day_utc_intervals(
    local_day: date,
    tz: ZoneInfo,
    working_hours: Dict[str, List[Tuple[str, str]]],
    holiday_set: Set[str],
    exception_map: Dict[str, Dict[str, Any]],
) -> List[Tuple[datetime, datetime]]:
    day_iso = local_day.isoformat()
    if day_iso in exception_map:
        ex = exception_map[day_iso]
        if bool(ex.get("closed", False)):
            return []
        raw_intervals = ex.get("working_hours", [])
    elif day_iso in holiday_set:
        return []
    else:
        raw_intervals = working_hours.get(WEEKDAY_KEYS[local_day.weekday()], [])

    out: List[Tuple[datetime, datetime]] = []
    for start_str, end_str in sorted(raw_intervals, key=lambda x: _parse_hhmm_minutes(x[0])):
        s_min = _parse_hhmm_minutes(start_str)
        e_min = _parse_hhmm_minutes(end_str)
        s_utc = _local_point_to_utc(local_day, s_min, tz, fold=0)
        e_utc = _local_point_to_utc(local_day, e_min, tz, fold=1)
        if e_utc > s_utc:
            out.append((s_utc, e_utc))
    return out


def elapsed_business_seconds(
    start_utc: datetime,
    end_utc: datetime,
    *,
    timezone_name: str,
    working_hours: Dict[str, List[Tuple[str, str]]],
    holidays: Tuple[str, ...] = (),
    exceptions: Tuple[Dict[str, Any], ...] = (),
    continuous_clock: bool = False,
) -> int:
    """Compute elapsed SLA seconds between UTC timestamps using calendar rules."""
    s = start_utc.astimezone(timezone.utc)
    e = end_utc.astimezone(timezone.utc)
    if e <= s:
        return 0
    if continuous_clock:
        return int((e - s).total_seconds())

    tz = validate_iana_timezone(timezone_name)
    holiday_set = set(holidays)
    exception_map = {str(ex["date"]): ex for ex in exceptions}

    cur_day = s.astimezone(tz).date() - timedelta(days=1)
    last_day = e.astimezone(tz).date() + timedelta(days=1)
    total = 0
    while cur_day <= last_day:
        for iv_start, iv_end in _day_utc_intervals(
            cur_day, tz, working_hours, holiday_set, exception_map
        ):
            clip_s = max(s, iv_start)
            clip_e = min(e, iv_end)
            if clip_e > clip_s:
                total += int((clip_e - clip_s).total_seconds())
        cur_day += timedelta(days=1)
    return total


def compute_deadline_utc(
    start_utc: datetime,
    remaining_seconds: int,
    *,
    timezone_name: str,
    working_hours: Dict[str, List[Tuple[str, str]]],
    holidays: Tuple[str, ...] = (),
    exceptions: Tuple[Dict[str, Any], ...] = (),
    continuous_clock: bool = False,
) -> datetime:
    """Project deterministic UTC deadline from start_utc + remaining SLA seconds."""
    s = start_utc.astimezone(timezone.utc)
    if remaining_seconds <= 0:
        return s
    if continuous_clock:
        return s + timedelta(seconds=remaining_seconds)

    tz = validate_iana_timezone(timezone_name)
    holiday_set = set(holidays)
    exception_map = {str(ex["date"]): ex for ex in exceptions}

    rem = remaining_seconds
    cur_day = s.astimezone(tz).date() - timedelta(days=1)
    # Guard against empty/all-holiday calendar loop (> 5 years without working hours).
    for _ in range(365 * 5):
        for iv_start, iv_end in _day_utc_intervals(
            cur_day, tz, working_hours, holiday_set, exception_map
        ):
            if iv_end <= s:
                continue
            eff_start = max(s, iv_start)
            avail = int((iv_end - eff_start).total_seconds())
            if avail >= rem:
                return eff_start + timedelta(seconds=rem)
            rem -= avail
        cur_day += timedelta(days=1)

    raise ValidationError("Calendar contains insufficient working hours within 5-year horizon")
