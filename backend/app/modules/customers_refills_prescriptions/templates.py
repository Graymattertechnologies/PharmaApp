from __future__ import annotations

TE = "te"
EN = "en"

REFILL_READY_TEMPLATE_ID = "refill_ready"

# Hindi, Tamil, Malayalam and Kannada: (honorific after the name, message).
_OTHER_LANGUAGES: dict[str, tuple[str, str]] = {
    "hi": ("जी", "नमस्ते {name}, आपकी दवाइयाँ {medicine} तैयार हैं। — {store}"),
    "ta": ("அவர்களே", "வணக்கம் {name}, உங்கள் மருந்துகள் {medicine} தயாராக உள்ளன. — {store}"),
    "ml": ("", "നമസ്കാരം {name}, നിങ്ങളുടെ മരുന്നുകൾ {medicine} തയ്യാറാണ്. — {store}"),
    "kn": ("ಅವರೇ", "ನಮಸ್ಕಾರ {name}, ನಿಮ್ಮ ಔಷಧಿಗಳು {medicine} ಸಿದ್ಧವಾಗಿವೆ. — {store}"),
}


def render_refill_ready(
    language: str,
    *,
    customer_name: str,
    honorific: bool,
    medicine_name: str,
    store_name: str,
) -> str:
    other = _OTHER_LANGUAGES.get(language)
    if other is not None:
        honour, text = other
        salutation = f"{customer_name} {honour}".strip() if honorific and honour else customer_name
        return text.format(name=salutation, medicine=medicine_name, store=store_name)
    if language == EN:
        salutation = f"{customer_name} garu" if honorific else customer_name
        return f"Namaste {salutation}, your {medicine_name} medicines are ready. \u2014 {store_name}"
    salutation = f"{customer_name} \u0c17\u0c3e\u0c30\u0c41" if honorific else customer_name
    return (
        f"\u0c28\u0c2e\u0c38\u0c4d\u0c24\u0c47 {salutation}, \u0c2e\u0c40 {medicine_name} "
        f"\u0c2e\u0c02\u0c26\u0c41\u0c32\u0c41 \u0c38\u0c3f\u0c26\u0c4d\u0c27\u0c02\u0c17\u0c3e "
        f"\u0c09\u0c28\u0c4d\u0c28\u0c3e\u0c2f\u0c3f. \u2014 {store_name}"
    )
