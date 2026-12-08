"""Default Telugu/English text for the three special-order notifications.

These only build the *suggested* text. The pharmacist edits it in the app
before sending, and the final edited text is what gets stored. Tone follows
``customers_refills_prescriptions/templates.py`` (garu / గారు honorific and an
"— {store}" sign-off).

Each medicine gets one full sentence that depends on its status:
  ordered  -> when it is expected (or that the date is still being confirmed)
  delayed  -> an apology, the reason, and the new expected date (if known)
  arrived  -> it has arrived and the pharmacist is checking it
  verified -> it has arrived and is ready to collect
  collected -> already given to the customer; left out of ETA and ready messages
  cancelled -> the customer no longer wants it; left out of every message

NOTE: the Telugu wording should be reviewed by a native speaker before release.
"""

from __future__ import annotations

from collections.abc import Iterable, Mapping
from datetime import date
from typing import Any

TE = "te"
EN = "en"

ORDER_PLACED = "order_placed"
ETA_UPDATE = "eta_update"
READY_TO_COLLECT = "ready_to_collect"

_TEXT = {
    EN: {
        "greeting": "Namaste {salutation},",
        # order placed
        "placed_intro": "Thank you for your order. We have ordered the following medicines for you from our supplier:",
        "placed_outro": (
            "We will let you know when they are expected to arrive at our pharmacy, "
            "and message you again as soon as they are ready to collect."
        ),
        # ETA update
        "eta_intro": "Here is an update on the medicines you ordered with us:",
        "eta_outro": (
            "We will message you again as soon as your medicines are ready to collect. "
            "If you have any questions, please call us or reply to this message."
        ),
        # ready to collect
        "ready_intro": (
            "Good news! These medicines have arrived, have been checked by our pharmacist, "
            "and are ready for you to collect:"
        ),
        "delayed_intro": "Sorry, these medicines are delayed:",
        "pending_intro": "These are still on the way:",
        "ready_outro": "Please visit the pharmacy at your convenience to collect them.",
        "only_delayed_outro": "We will message you again as soon as they arrive.",
        # one sentence per medicine
        "when_0": "today",
        "when_1": "in 1 day",
        "when_n": "in {days} days",
        "when_by": "{relative}, by {date}",
        "expected": "Expected to arrive {when}.",
        "unknown": "We are still confirming the arrival date with our supplier.",
        "delayed": "Sorry, this medicine is delayed",
        "delayed_reason": " ({reason})",
        "delayed_new_date": ". It is now expected {when}.",
        "delayed_no_date": ". We will share the new date with you soon.",
        "arrived": "Has arrived and is being checked by our pharmacist.",
        "verified": "Has arrived and is ready to collect.",
        "note": "Note: {note}",
        "thanks": "Thank you for your patience.",
        "thanks_ready": "Thank you!",
    },
    TE: {
        "greeting": "నమస్తే {salutation},",
        "placed_intro": "మీ ఆర్డర్‌కు ధన్యవాదాలు. మీ కోసం ఈ మందులను మా సరఫరాదారు వద్ద ఆర్డర్ చేశాము:",
        "placed_outro": (
            "అవి మా షాప్‌కు ఎప్పుడు వస్తాయో మీకు తెలియజేస్తాము, "
            "తీసుకెళ్లడానికి సిద్ధం కాగానే మళ్లీ మెసేజ్ చేస్తాము."
        ),
        "eta_intro": "మీరు మా వద్ద ఆర్డర్ చేసిన మందుల తాజా సమాచారం:",
        "eta_outro": (
            "మీ మందులు తీసుకెళ్లడానికి సిద్ధం కాగానే మళ్లీ మెసేజ్ చేస్తాము. "
            "ఏవైనా సందేహాలుంటే మాకు కాల్ చేయండి లేదా ఈ మెసేజ్‌కు రిప్లై ఇవ్వండి."
        ),
        "ready_intro": (
            "శుభవార్త! ఈ మందులు వచ్చాయి, మా ఫార్మసిస్ట్ తనిఖీ చేశారు, "
            "మీరు తీసుకెళ్లడానికి సిద్ధంగా ఉన్నాయి:"
        ),
        "delayed_intro": "క్షమించండి, ఈ మందులు ఆలస్యం అవుతున్నాయి:",
        "pending_intro": "ఇవి ఇంకా రావలసి ఉంది:",
        "ready_outro": "మీకు వీలైనప్పుడు షాప్‌కు వచ్చి తీసుకెళ్లండి.",
        "only_delayed_outro": "అవి రాగానే మళ్లీ మెసేజ్ చేస్తాము.",
        "when_0": "ఈ రోజు",
        "when_1": "1 రోజులో",
        "when_n": "{days} రోజుల్లో",
        "when_by": "{relative}, {date} లోపు",
        "expected": "{when} వస్తుందని అంచనా.",
        "unknown": "రాక తేదీని సరఫరాదారుతో ఇంకా నిర్ధారిస్తున్నాము.",
        "delayed": "క్షమించండి, ఈ మందు ఆలస్యం అవుతోంది",
        "delayed_reason": " ({reason})",
        "delayed_new_date": ". ఇప్పుడు {when} వస్తుందని అంచనా.",
        "delayed_no_date": ". కొత్త తేదీని త్వరలో తెలియజేస్తాము.",
        "arrived": "వచ్చింది, మా ఫార్మసిస్ట్ తనిఖీ చేస్తున్నారు.",
        "verified": "వచ్చింది, తీసుకెళ్లడానికి సిద్ధంగా ఉంది.",
        "note": "గమనిక: {note}",
        "thanks": "మీ ఓపికకు ధన్యవాదాలు.",
        "thanks_ready": "ధన్యవాదాలు!",
    },
}


def _strings(language: str) -> dict[str, str]:
    return _TEXT[EN] if language == EN else _TEXT[TE]


def _salutation(language: str, customer_name: str, honorific: bool) -> str:
    if not honorific:
        return customer_name
    return f"{customer_name} garu" if language == EN else f"{customer_name} గారు"


def _format_date(value: date | str | None) -> str | None:
    if value is None:
        return None
    if isinstance(value, str):
        value = date.fromisoformat(value[:10])
    return value.strftime("%d-%m-%Y")


def _name(item: Mapping[str, Any]) -> str:
    return f"{item['medicine_name']} × {item['quantity']} {item['unit']}"


def _item_line(item: Mapping[str, Any]) -> str:
    return f"- {_name(item)}"


def _when(strings: dict[str, str], item: Mapping[str, Any]) -> str | None:
    """'today' / 'in 2 days, by 14-11-2026', or None when no ETA is set."""
    days = item.get("eta_days")
    if days is None:
        return None
    if days == 0:
        return strings["when_0"]
    relative = strings["when_1"] if days == 1 else strings["when_n"].format(days=days)
    expected = _format_date(item.get("expected_date"))
    return strings["when_by"].format(relative=relative, date=expected) if expected else relative


def _medicine_sentence(strings: dict[str, str], item: Mapping[str, Any]) -> str:
    """'- Ecosprin 75 × 3 strip: sorry, this medicine is delayed (vehicle issue). It is now expected ...'"""
    status = item.get("status")
    when = _when(strings, item)
    if status == "verified":
        sentence = strings["verified"]
    elif status == "arrived":
        sentence = strings["arrived"]
    elif status == "delayed":
        sentence = strings["delayed"]
        if item.get("delay_note"):
            sentence += strings["delayed_reason"].format(reason=item["delay_note"])
        sentence += strings["delayed_new_date"].format(when=when) if when else strings["delayed_no_date"]
    else:
        sentence = strings["expected"].format(when=when) if when else strings["unknown"]
    return f"- {_name(item)}: {sentence}"


def _finish(lines: list[str], strings: dict[str, str], note: str | None, store_name: str, thanks: str) -> str:
    if note:
        lines.extend(["", strings["note"].format(note=note)])
    lines.extend(["", strings[thanks], f"— {store_name}"])
    return "\n".join(lines)


def render_order_placed(
    language: str,
    *,
    customer_name: str,
    honorific: bool,
    items: Iterable[Mapping[str, Any]],
    store_name: str,
    note: str | None = None,
) -> str:
    strings = _strings(language)
    lines = [
        strings["greeting"].format(salutation=_salutation(language, customer_name, honorific)),
        "",
        strings["placed_intro"],
        *(_item_line(item) for item in items if item.get("status") != "cancelled"),
        "",
        strings["placed_outro"],
    ]
    return _finish(lines, strings, note, store_name, "thanks")


def render_eta_update(
    language: str,
    *,
    customer_name: str,
    honorific: bool,
    items: Iterable[Mapping[str, Any]],
    store_name: str,
    note: str | None = None,
) -> str:
    strings = _strings(language)
    lines = [
        strings["greeting"].format(salutation=_salutation(language, customer_name, honorific)),
        "",
        strings["eta_intro"],
        *(
            _medicine_sentence(strings, item)
            for item in items
            if item.get("status") not in ("collected", "cancelled")
        ),
        "",
        strings["eta_outro"],
    ]
    return _finish(lines, strings, note, store_name, "thanks")


def render_ready_to_collect(
    language: str,
    *,
    customer_name: str,
    honorific: bool,
    items: Iterable[Mapping[str, Any]],
    store_name: str,
    note: str | None = None,
) -> str:
    strings = _strings(language)
    items = list(items)
    ready = [item for item in items if item.get("status") == "verified"]
    delayed = [item for item in items if item.get("status") == "delayed"]
    pending = [item for item in items if item.get("status") in ("ordered", "arrived")]

    lines = [strings["greeting"].format(salutation=_salutation(language, customer_name, honorific))]
    if ready:
        lines.extend(["", strings["ready_intro"]])
        lines.extend(_item_line(item) for item in ready)
    if delayed:
        lines.extend(["", strings["delayed_intro"]])
        lines.extend(_medicine_sentence(strings, item) for item in delayed)
    if pending:
        lines.extend(["", strings["pending_intro"]])
        lines.extend(_medicine_sentence(strings, item) for item in pending)
    lines.extend(["", strings["ready_outro"] if ready else strings["only_delayed_outro"]])
    return _finish(lines, strings, note, store_name, "thanks_ready" if ready else "thanks")


_RENDERERS = {
    ORDER_PLACED: render_order_placed,
    ETA_UPDATE: render_eta_update,
    READY_TO_COLLECT: render_ready_to_collect,
}


def render(
    kind: str,
    language: str,
    *,
    customer_name: str,
    honorific: bool,
    items: Iterable[Mapping[str, Any]],
    store_name: str,
    note: str | None = None,
) -> str:
    try:
        renderer = _RENDERERS[kind]
    except KeyError as exc:
        raise ValueError(f"Unknown message kind: {kind}") from exc
    return renderer(
        language,
        customer_name=customer_name,
        honorific=honorific,
        items=items,
        store_name=store_name,
        note=note,
    )
