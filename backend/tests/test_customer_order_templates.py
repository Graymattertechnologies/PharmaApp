from datetime import date

import pytest

from app.modules.customer_order_notifications import templates

ITEMS = [
    {"medicine_name": "Dolo 650", "quantity": 2, "unit": "strip", "status": "verified",
     "eta_days": 0, "expected_date": date(2026, 11, 11), "delay_note": None},
    {"medicine_name": "Thyronorm 50", "quantity": 1, "unit": "bottle", "status": "delayed",
     "eta_days": 5, "expected_date": date(2026, 11, 16), "delay_note": "supplier out of stock"},
    {"medicine_name": "Ecosprin 75", "quantity": 3, "unit": "strip", "status": "ordered",
     "eta_days": None, "expected_date": None, "delay_note": None},
    {"medicine_name": "Telma 40", "quantity": 1, "unit": "strip", "status": "arrived",
     "eta_days": 0, "expected_date": date(2026, 11, 11), "delay_note": None},
]


def _render(kind, language="en", items=ITEMS, **kwargs):
    return templates.render(
        kind, language, customer_name="Lakshmi", honorific=True,
        items=items, store_name="Sri Sai Medicals", **kwargs,
    )


def test_order_placed_lists_names_quantities_note_and_next_steps():
    text = _render("order_placed", note="Will be cold-chain packed")
    assert text.startswith("Namaste Lakshmi garu,")
    assert "Thank you for your order. We have ordered the following medicines" in text
    assert "- Dolo 650 × 2 strip" in text
    assert "- Thyronorm 50 × 1 bottle" in text
    assert "message you again as soon as they are ready to collect" in text
    assert "Note: Will be cold-chain packed" in text
    assert text.endswith("Thank you for your patience.\n— Sri Sai Medicals")


def test_eta_update_gives_one_sentence_per_medicine_by_status():
    text = _render("eta_update")
    assert "Here is an update on the medicines you ordered with us:" in text
    assert "- Dolo 650 × 2 strip: Has arrived and is ready to collect." in text  # verified
    assert ("- Thyronorm 50 × 1 bottle: Sorry, this medicine is delayed (supplier out of stock). "
            "It is now expected in 5 days, by 16-11-2026.") in text
    assert "- Ecosprin 75 × 3 strip: We are still confirming the arrival date with our supplier." in text
    assert "- Telma 40 × 1 strip: Has arrived and is being checked by our pharmacist." in text
    assert "If you have any questions, please call us or reply to this message." in text


def test_eta_update_with_only_one_delayed_medicine():
    no_date = {"medicine_name": "Ecosprin 75", "quantity": 3, "unit": "strip", "status": "delayed",
               "eta_days": None, "expected_date": None, "delay_note": "vehicle issue"}
    text = _render("eta_update", items=[no_date])
    assert ("- Ecosprin 75 × 3 strip: Sorry, this medicine is delayed (vehicle issue). "
            "We will share the new date with you soon.") in text
    with_date = dict(no_date, eta_days=2, expected_date="2026-11-14")
    assert "It is now expected in 2 days, by 14-11-2026." in _render("eta_update", items=[with_date])
    te = _render("eta_update", language="te", items=[with_date])
    assert "క్షమించండి, ఈ మందు ఆలస్యం అవుతోంది (vehicle issue)" in te
    assert "2 రోజుల్లో, 14-11-2026 లోపు" in te


def test_expected_today_and_one_day():
    base = {"medicine_name": "Dolo 650", "quantity": 1, "unit": "strip", "status": "ordered", "delay_note": None}
    assert "Expected to arrive today." in _render("eta_update", items=[dict(base, eta_days=0, expected_date=None)])
    tomorrow = _render("eta_update", items=[dict(base, eta_days=1, expected_date="2026-11-12")])
    assert "Expected to arrive in 1 day, by 12-11-2026." in tomorrow


def test_ready_to_collect_splits_ready_delayed_and_pending():
    text = _render("ready_to_collect")
    ready_part, rest = text.split("Sorry, these medicines are delayed:")
    assert "Good news! These medicines have arrived, have been checked by our pharmacist" in ready_part
    assert "- Dolo 650 × 2 strip" in ready_part
    assert "Thyronorm" not in ready_part
    assert "- Thyronorm 50 × 1 bottle: Sorry, this medicine is delayed (supplier out of stock)." in rest
    assert "These are still on the way:" in rest
    assert "- Ecosprin 75 × 3 strip: We are still confirming" in rest
    assert "- Telma 40 × 1 strip: Has arrived and is being checked by our pharmacist." in rest
    assert "Please visit the pharmacy at your convenience to collect them." in rest
    assert text.endswith("Thank you!\n— Sri Sai Medicals")


def test_telugu_uses_garu_honorific_and_sign_off():
    text = _render("order_placed", language="te")
    assert text.startswith("నమస్తే Lakshmi గారు,")
    assert "- Dolo 650 × 2 strip" in text
    assert text.endswith("మీ ఓపికకు ధన్యవాదాలు.\n— Sri Sai Medicals")


def test_no_honorific_uses_plain_name():
    text = templates.render_order_placed(
        "en", customer_name="Ravi", honorific=False, items=ITEMS[:1], store_name="S",
    )
    assert text.startswith("Namaste Ravi,")


def test_iso_string_dates_are_accepted():
    item = dict(ITEMS[1], expected_date="2026-11-16")
    text = templates.render_eta_update("en", customer_name="A", honorific=False, items=[item], store_name="S")
    assert "by 16-11-2026" in text


def test_unknown_kind_raises():
    with pytest.raises(ValueError):
        _render("something_else")
