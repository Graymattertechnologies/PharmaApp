"""Scan, check, approve and reject a supplier bill on a real PostgreSQL.

Needs the same disposable database as test_bugfixes_dec15_postgres.py.
"""

from __future__ import annotations

import copy
import io
from typing import Any

import pytest

from app.modules.purchase_invoice_scanning import bill_router
from app.modules.purchase_invoice_scanning.photo_check import BLURRED
from app.modules.purchase_invoice_scanning.router import _temp_invoices
from tests.test_bill_tally_acceptance import example
from tests.test_bugfixes_dec15_postgres import DSN, World, anyio_backend, world  # noqa: F401

pytestmark = [pytest.mark.skipif(not DSN, reason="BUGFIX_TEST_DSN is not set"), pytest.mark.anyio, pytest.mark.real_sign_in]


@pytest.fixture(autouse=True)
def signed_in(monkeypatch: pytest.MonkeyPatch) -> None:
    """Run the real shop check with whoever World.sign_in() signed in."""
    from app.common import deps, shop_guard
    from app.main import app

    async def current_user(request: Any, credentials: Any) -> dict[str, Any]:
        return app.dependency_overrides[deps.get_current_user]()

    monkeypatch.setattr(shop_guard, "get_current_user", current_user)


def photo(shade: int = 250, blur: float = 0, text: str = "BILL") -> bytes:
    from PIL import Image, ImageDraw, ImageFilter

    image = Image.new("RGB", (1000, 700), (shade,) * 3)
    draw = ImageDraw.Draw(image)
    for row in range(20):
        draw.text((60, 30 + row * 32), f"{text} {row} PARACETAMOL 650 15S 10 2 120.00 84.00 840.00" * 2, fill=(0, 0, 0))
    out = io.BytesIO()
    (image.filter(ImageFilter.GaussianBlur(blur)) if blur else image).save(out, "PNG")
    return out.getvalue()


class Shop:
    """The bill addresses of one shop, with a scan that returns the example."""

    def __init__(self, world: World, monkeypatch: pytest.MonkeyPatch) -> None:  # noqa: F811
        self.world, self.photos = world, 0
        self.base = f"/stores/{world.shop}/purchase-invoices"
        self.form = example({"count": None}).model_dump(mode="json")
        self.doubts: list[dict[str, Any]] = []

        async def fake_scan(path: Any, load_profile: Any) -> dict[str, Any]:
            self.profile = await load_profile(self.form["supplier_gstin"], self.form["supplier_name"])
            return {
                "form": copy.deepcopy(self.form), "doubts": self.doubts, "notes": [], "pages": [{"turned": 0}],
                "places": {"L1|mrp": {"page": 0, "box": [0.1, 0.2, 0.3, 0.4]}, "L1|": {"page": 0, "box": [0, 0.2, 1, 0.4]}},
                "reader": "local", "columns": ["medicine_name", "quantity"], "header_line": "Item Qty",
            }

        monkeypatch.setattr(bill_router, "scan_bill", fake_scan)

    async def upload(self) -> str:
        self.photos += 1
        reply = await self.world.call(
            "POST", f"{self.base}/upload", files={"file": ("bill.png", photo(text=f"{self.world.shop} {self.photos}"), "image/png")}
        )
        assert reply.status_code == 201, reply.text
        return reply.json()["invoice_id"]

    async def scan(self) -> tuple[str, dict[str, Any]]:
        bill = await self.upload()
        reply = await self.world.call("POST", f"{self.base}/{bill}/scan")
        assert reply.status_code == 200, reply.text
        return bill, reply.json()

    async def send(self, method: str, bill: str, action: str, **body: Any) -> Any:
        return await self.world.call(method, f"{self.base}/{bill}/{action}", json=body)

    def counted(self, count: int = 12, **item: Any) -> dict[str, Any]:
        form = copy.deepcopy(self.form)
        form["items"][0].update(count=count, **item)
        return form

    async def stock(self) -> list[Any]:
        return await self.world.conn.fetch(
            "SELECT batch_number, current_quantity::float q, mrp::float mrp, purchase_rate::float rate FROM batches WHERE store_id = $1",
            self.world.shop,
        )


@pytest.fixture
def shop(world: World, monkeypatch: pytest.MonkeyPatch) -> Shop:  # noqa: F811
    return Shop(world, monkeypatch)


async def test_matched_bill_is_approved_once(shop: Shop):
    bill, view = await shop.scan()
    assert (view["check"]["result"], view["check"]["missing_counts"]) == ("NEEDS_REVIEW", ["L1"])
    assert not view["is_saved"]
    refused = await shop.send("POST", bill, "approve", form=view["form"])
    assert (refused.status_code, refused.json()["detail"]["code"]) == (422, "BILL_NOT_MATCHED")
    assert await shop.stock() == [] and bill in _temp_invoices

    check = await shop.send("POST", bill, "check", form=shop.counted())
    assert check.json()["result"] == "MATCHED"
    done = await shop.send("POST", bill, "approve", form=shop.counted())
    assert done.status_code == 200, done.text
    assert (done.json()["result"], done.json()["quantity_added"]) == ("MATCHED", 12)
    assert [tuple(row) for row in await shop.stock()] == [("EX1", 12.0, 120.0, 84.0)]
    again = await shop.send("POST", bill, "approve", form=shop.counted(99))
    assert again.json()["already_done"] and (await shop.stock())[0]["q"] == 12
    assert (await shop.send("POST", bill, "reject", form=shop.counted(), reason="too late")).status_code == 409

    saved = (await shop.world.call("GET", f"{shop.base}/{bill}/bill")).json()
    assert (saved["status"], saved["check"]["totals"]["grand_total"]) == ("APPROVED", "838.00")
    assert saved["has_check"] is True
    # The bill image is kept with the record.
    assert (await shop.world.call("GET", f"{shop.base}/{bill}/pages/0")).headers["content-type"] == "image/jpeg"
    row = await shop.world.conn.fetchrow("SELECT * FROM purchase_invoices WHERE id = $1", bill)
    assert (float(row["round_off"]), float(row["total_tax"]), row["payment_status"]) == (0.10, 39.90, "CONFIRMED")
    events = (await shop.world.call("GET", f"{shop.base}/{bill}/history")).json()["events"]
    assert [event["action"] for event in events] == ["SCANNED", "COUNTED", "APPROVED", "STOCK_ADDED"]
    assert {event["actor"] for event in events} == {"Bugfix Test"} and all(event["at"] for event in events)


async def test_shortage_is_accepted_with_a_reason_and_the_count_is_added(shop: Shop):
    bill, _ = await shop.scan()
    check = (await shop.send("POST", bill, "check", form=shop.counted(11))).json()
    flag = check["flags"][0]
    assert flag["message"] == "Short by 1 strip (15 tablets)." and flag["place"]["box"] == [0, 0.2, 1, 0.4]
    no_reason = await shop.send("POST", bill, "approve", form=shop.counted(11), accepted=[{"key": flag["key"], "reason": " "}])
    assert no_reason.status_code == 422
    # Accepting a shortage of one does not cover a shortage of two.
    accepted = [{"key": flag["key"], "reason": "Supplier will send a credit note"}]
    assert (await shop.send("POST", bill, "approve", form=shop.counted(10), accepted=accepted)).status_code == 422
    done = await shop.send("POST", bill, "approve", form=shop.counted(11), accepted=accepted)
    assert done.status_code == 200, done.text
    assert (await shop.stock())[0]["q"] == 11
    events = (await shop.world.call("GET", f"{shop.base}/{bill}/history")).json()["events"]
    kept = next(event for event in events if event["action"] == "ACCEPTED")
    assert kept["detail"]["reason"] == "Supplier will send a credit note"


async def test_the_same_bill_is_blocked_only_within_its_financial_year(shop: Shop):
    first, _ = await shop.scan()
    assert (await shop.send("POST", first, "approve", form=shop.counted())).status_code == 200
    second, view = await shop.scan()
    assert view["check"]["duplicate_id"] == first
    flag = next(flag for flag in view["check"]["flags"] if flag["code"] == "DUPLICATE_BILL")
    accepted = [{"key": flag["key"], "reason": "I want it anyway"}]
    assert (await shop.send("POST", second, "approve", form=shop.counted(), accepted=accepted)).status_code == 422
    assert (await shop.send("PUT", second, "bill", form=shop.counted())).status_code == 409
    assert (await shop.stock())[0]["q"] == 12

    next_year = {**shop.counted(), "invoice_date": "2026-03-31"}
    assert (await shop.send("POST", second, "approve", form=next_year)).status_code == 200
    assert (await shop.stock())[0]["q"] == 24


async def test_a_rejected_bill_adds_nothing_and_can_come_back_corrected(shop: Shop):
    bill, _ = await shop.scan()
    reply = await shop.send("POST", bill, "reject", form=shop.counted(), reason="Wrong total on the bill")
    assert reply.status_code == 200, reply.text
    view = (await shop.world.call("GET", f"{shop.base}/{bill}/bill")).json()
    assert (view["status"], view["check"]["result"]) == ("REJECTED", "REJECTED")
    assert (await shop.send("POST", bill, "approve", form=shop.counted())).status_code == 409
    assert await shop.stock() == []
    corrected, view = await shop.scan()
    assert view["check"]["duplicate_id"] is None
    assert (await shop.send("POST", corrected, "approve", form=shop.counted())).status_code == 200


async def test_draft_keeps_the_scan_value_beside_the_correction(shop: Shop):
    shop.doubts = [{"line_id": "L1", "field": "mrp", "message": "Check the MRP against the bill."}]
    bill, view = await shop.scan()
    assert view["check"]["flags"][0]["place"]["box"] == [0.1, 0.2, 0.3, 0.4]
    saved = await shop.send("PUT", bill, "bill", form=shop.counted(mrp=125))
    assert saved.status_code == 200, saved.text
    view = saved.json()
    assert (view["scan_form"]["items"][0]["mrp"], view["form"]["items"][0]["mrp"]) == (120, 125)
    # Changing the value settles the doubt.
    assert view["check"]["result"] == "MATCHED" and view["is_saved"]
    refused = await shop.world.call("POST", f"{shop.base}/{bill}/post-inventory")
    assert refused.status_code in (400, 409) and await shop.stock() == []
    assert (await shop.send("POST", bill, "approve", form=view["form"])).status_code == 200
    events = (await shop.world.call("GET", f"{shop.base}/{bill}/history")).json()["events"]
    change = next(event for event in events if event["action"] == "CHANGED")
    assert change["detail"] == {"item": "Example Tablet", "field": "mrp", "from": 120.0, "to": 125.0}

    # The next bill compares its MRP with this one, and remembers the layout.
    shop.form["invoice_number"] = "E-2"
    _, view = await shop.scan()
    assert "MRP changed from ₹125.00 to ₹120.00" in str(view["check"]["flags"])
    assert shop.profile["columns"] == ["medicine_name", "quantity"] and shop.profile["quantity_basis"] == "received"


async def test_rows_sharing_a_batch_are_both_added(shop: Shop):
    form = shop.counted(10, free_quantity=0)
    form["items"].append({**form["items"][0], "line_id": "L2", "quantity": 0, "free_quantity": 2, "count": 2, "amount": 0})
    bill, _ = await shop.scan()
    flags = (await shop.send("POST", bill, "check", form=form)).json()["flags"]
    accepted = [{"key": flag["key"], "reason": "Free strips on their own row"} for flag in flags]
    done = await shop.send("POST", bill, "approve", form=form, accepted=accepted)
    assert done.status_code == 200, done.text
    assert (await shop.stock())[0]["q"] == 12


async def test_expired_medicine_is_never_added(shop: Shop):
    bill, _ = await shop.scan()
    form = shop.counted(12, expiry_date="2024-01")
    flag = (await shop.send("POST", bill, "check", form=form)).json()["flags"][0]
    accepted = [{"key": flag["key"], "reason": "Take it anyway"}]
    assert (await shop.send("POST", bill, "approve", form=form, accepted=accepted)).status_code == 422
    form["items"][0]["count"] = 0
    flags = (await shop.send("POST", bill, "check", form=form)).json()["flags"]
    accepted = [{"key": flag["key"], "reason": "Returned to supplier"} for flag in flags]
    done = await shop.send("POST", bill, "approve", form=form, accepted=accepted)
    assert (done.status_code, done.json()["quantity_added"], await shop.stock()) == (200, 0, [])


async def test_shop_settings_change_the_checks(shop: Shop):
    address = f"{shop.base}/bill-check-settings"
    settings = (await shop.world.call("GET", address)).json()
    assert settings == {"line_tolerance": 0.01, "total_tolerance": 0.05, "rounding_min": -0.49, "rounding_max": 0.5, "near_expiry_days": 90}
    assert (await shop.world.call("PUT", address, json={**settings, "near_expiry_days": 900})).status_code == 200
    bill, _ = await shop.scan()
    assert "expires soon" in (await shop.send("POST", bill, "check", form=shop.counted())).json()["flags"][0]["message"]
    assert (await shop.world.call("PUT", address, json={**settings, "near_expiry_days": -1})).status_code == 422
    shop.world.sign_in(shop.world.other_owner)
    assert (await shop.world.call("GET", address)).status_code == 403
    assert (await shop.world.call("GET", f"{shop.base}/{bill}/bill")).status_code == 403


async def test_blurred_photo_is_refused_and_nothing_is_saved(world: World):  # noqa: F811
    base = f"/stores/{world.shop}/purchase-invoices"
    reply = await world.call("POST", f"{base}/upload", files={"file": ("b.png", photo(blur=4, text=world.shop), "image/png")})
    bill = reply.json()["invoice_id"]
    refused = await world.call("POST", f"{base}/{bill}/scan")
    assert (refused.status_code, refused.json()["detail"]) == (422, {"code": "RETAKE_PHOTO", "message": BLURRED})
    assert await world.conn.fetchval("SELECT COUNT(*) FROM purchase_invoices WHERE store_id = $1", world.shop) == 0
    dark = await world.call("POST", f"{base}/upload", files={"file": ("d.png", photo(shade=30, text=world.shop), "image/png")})
    refused = await world.call("POST", f"{base}/{dark.json()['invoice_id']}/scan")
    assert "too dark" in refused.json()["detail"]["message"]


async def test_pages_are_joined_up_to_the_limit(shop: Shop):
    bill = await shop.upload()
    for number in range(2, 11):
        added = await shop.world.call("POST", f"{shop.base}/{bill}/pages", files={"file": ("p.png", photo(text=str(number)), "image/png")})
        assert added.json()["pages"] == number, added.text
    page = await shop.world.call("GET", f"{shop.base}/{bill}/pages/9")
    assert page.status_code == 200 and page.content[:2] == b"\xff\xd8"
    over = await shop.world.call("POST", f"{shop.base}/{bill}/pages", files={"file": ("p.png", photo(), "image/png")})
    assert over.json()["detail"]["code"] == "TOO_MANY_PAGES"
    assert (await shop.world.call("GET", f"{shop.base}/{bill}/pages/10")).status_code == 404
