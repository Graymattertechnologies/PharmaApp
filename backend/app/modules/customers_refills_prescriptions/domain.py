from __future__ import annotations

import re
from calendar import monthrange
from datetime import date, datetime, time, timedelta, timezone

TE = "te"
EN = "en"
LANGUAGES = (EN, "hi", "ta", TE, "ml", "kn")
DEFAULT_LANGUAGE = TE

REMIND_ON_DUE_DAY = 0
REMIND_THREE_DAYS_BEFORE = 3
REMIND_OFFSETS = (REMIND_ON_DUE_DAY, REMIND_THREE_DAYS_BEFORE)

REPEAT_PRESETS = (15, 30, 60)
MIN_REPEAT_DAYS = 1
MAX_REPEAT_DAYS = 365

READ_ROLES = ("owner", "manager", "staff")
WRITE_ROLES = ("owner", "manager")

IST = timezone(timedelta(hours=5, minutes=30), name="IST")
REMINDER_HOUR_LOCAL = 10

STATUS_ACTIVE = "active"
STATUS_STOPPED = "stopped"
STATUS_DELIVERED = "delivered"

_MOBILE_RE = re.compile(r"^[6-9]\d{9}$")


def normalize_mobile(raw: str | None) -> str | None:
    if raw is None:
        return None
    digits = re.sub(r"\D", "", raw)
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    return digits or None


def is_valid_mobile(mobile: str | None) -> bool:
    return mobile is None or bool(_MOBILE_RE.match(mobile))


def mask_mobile(mobile: str | None) -> str | None:
    if not mobile:
        return None
    return f"{mobile[:2]}\u2022\u2022\u2022 \u2022\u2022{mobile[-3:]}"


def add_days(start: date, days: int) -> date:
    return start + timedelta(days=days)


def add_months_clamped(start: date, months: int) -> date:
    month_index = start.month - 1 + months
    year = start.year + month_index // 12
    month = month_index % 12 + 1
    last_day = monthrange(year, month)[1]
    return date(year, month, min(start.day, last_day))


def first_next_due(first_due: date, repeat_days: int) -> date:
    return add_days(first_due, repeat_days)


def advance_due(current_due: date, repeat_days: int) -> date:
    return add_days(current_due, repeat_days)


def _ten_am_local(target: date) -> datetime:
    return datetime.combine(target, time(hour=REMINDER_HOUR_LOCAL), tzinfo=IST)


def first_send_at(due_date: date, remind_offset: int, now: datetime) -> datetime:
    candidate = (_ten_am_local(due_date) - timedelta(days=remind_offset)).astimezone(timezone.utc)
    if candidate > now:
        return candidate
    fallback = _ten_am_local(now.astimezone(IST).date()).astimezone(timezone.utc)
    while fallback <= now:
        fallback += timedelta(days=1)
    return fallback


def next_daily_send_at(last_send_at: datetime) -> datetime:
    return last_send_at + timedelta(days=1)


def due_bucket(next_due: date, today: date) -> str:
    if next_due < today:
        return "late"
    if next_due == today:
        return "today"
    if next_due <= add_days(today, 7):
        return "this_week"
    return "upcoming"
