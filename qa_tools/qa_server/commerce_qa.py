from __future__ import annotations

from decimal import Decimal
import hashlib
import hmac
import json
import os
import struct
import time
import uuid
import zlib
from pathlib import Path
from typing import Any, Callable, Optional

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.responses import FileResponse

MEDIA_DIR = Path(__file__).resolve().parent / "media"
COMMERCE_ASSETS_DIR = Path(__file__).resolve().parent.parent / "assets" / "images" / "commerce"


def _resolve_state_path() -> Path:
    override = (os.environ.get("HT_QA_COMMERCE_STATE_PATH") or "").strip()
    return Path(override) if override else Path(__file__).resolve().parent / "qa_commerce_state.json"


STATE_PATH = _resolve_state_path()
RAZORPAY_QA_KEY_ID = "rzp_test_healthtribe_qa"
SHOPIFY_QA_WEBHOOK_SECRET = os.environ.get(
    "HT_QA_SHOPIFY_WEBHOOK_SECRET",
    "ht-qa-shopify-webhook-secret",
)

QA_ADMIN_TOKEN_ROLES: dict[str, tuple[str, frozenset[str]]] = {
    "ops-token-1": ("OPERATIONS_ADMIN", frozenset()),
    "super-token-1": ("SUPER_ADMIN", frozenset()),
    "fin-token-1": ("FINANCE_ADMIN", frozenset()),
    "care-token-1": ("CUSTOMER_CARE", frozenset()),
    "sup-token-1": ("SUPPORT_SUPERVISOR", frozenset()),
    "partner-token-1": ("PARTNER_ADMIN", frozenset({"partner-1"})),
    "partner-forme-token-1": ("PARTNER_ADMIN", frozenset({"partner-forme"})),
}
ADMIN_QA_TOKENS = set(QA_ADMIN_TOKEN_ROLES.keys())

DEFAULT_PAYMENT_METHODS = [
    {"id": "upi", "label": "UPI", "detail": "Google Pay / PhonePe / BHIM UPI"},
    {"id": "card", "label": "Card", "detail": "Visa / Mastercard / RuPay"},
    {"id": "netbanking", "label": "NetBanking", "detail": "HDFC / ICICI / SBI / Axis"},
    {"id": "wallet", "label": "Wallet", "detail": "HealthTribe Supported Wallets"},
]


def _now_iso() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def _write_png_badge(
    path: Path,
    top_rgb: tuple[int, int, int],
    bottom_rgb: tuple[int, int, int],
    accent_rgb: tuple[int, int, int],
    size: int = 240,
) -> None:
    """Create a minimal gradient product-placeholder PNG without external deps."""
    if path.exists():
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    rows = []
    cx = cy = size / 2.0
    radius_outer = size * 0.32
    radius_inner = size * 0.16
    for y in range(size):
        t = y / max(1, size - 1)
        bg = [int(top_rgb[i] * (1.0 - t) + bottom_rgb[i] * t) for i in range(3)]
        row = bytearray([0])
        for x in range(size):
            dx = x - cx
            dy = y - cy
            dist = (dx * dx + dy * dy) ** 0.5
            if dist <= radius_inner:
                px = (255, 255, 255)
            elif dist <= radius_outer:
                px = accent_rgb
            else:
                px = (bg[0], bg[1], bg[2])
            row.extend(px)
        rows.append(bytes(row))

    def _chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack("!I", len(data)) + tag + data + struct.pack("!I", crc)

    raw = b"".join(rows)
    ihdr = struct.pack("!IIBBBBB", size, size, 8, 2, 0, 0, 0)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + _chunk(b"IHDR", ihdr)
        + _chunk(b"IDAT", zlib.compress(raw, level=6))
        + _chunk(b"IEND", b"")
    )
    path.write_bytes(png)


def _ensure_qa_media() -> None:
    _write_png_badge(
        MEDIA_DIR / "omega3-algae.png",
        top_rgb=(17, 75, 95),
        bottom_rgb=(26, 117, 159),
        accent_rgb=(118, 200, 147),
    )
    _write_png_badge(
        MEDIA_DIR / "magnesium-glycinate.png",
        top_rgb=(61, 52, 139),
        bottom_rgb=(118, 120, 237),
        accent_rgb=(247, 184, 1),
    )
    _write_png_badge(
        MEDIA_DIR / "matcha-tin.png",
        top_rgb=(45, 106, 79),
        bottom_rgb=(82, 183, 136),
        accent_rgb=(216, 243, 220),
    )


def _catalog_definitions() -> list[dict[str, Any]]:
    return [
        {
            "id": "prod-cocoa-protein-500g",
            "name": "Cocoa Plant Protein Powder",
            "brand_id": "brand-healthtribe",
            "brand_name": "HealthTribe Nutrition",
            "partner_id": "partner-1",
            "subtitle": "500g Pack • 24g Plant Protein • Real Dutch Cocoa",
            "description": (
                "Clean vegan protein formulated from organic yellow pea and sprouted brown rice, "
                "blended with alkalized Dutch cocoa and digestive enzymes for smooth recovery without bloating."
            ),
            "media": ["/qa-media/cocoa-plant-protein-500g.jpg"],
            "low_stock_threshold": 5,
            "coin_redemption_enabled": True,
            "skus": [
                {
                    "listing_id": "listing-cocoa-500g",
                    "sku_id": "sku-cocoa-500g",
                    "sku_code": "HT-CPP-500G",
                    "variant_name": "500g Pack (15 Servings)",
                    "selling_price_paise": 129900,
                    "mrp_paise": 169900,
                    "available_stock": 24,
                    "stock_display_status": "IN_STOCK",
                    "max_redeemable_gold_coins": 50,
                    "coin_benefit_paise": 5000,
                    "effective_price_paise": 124900,
                    "purchase_reward": {
                        "reward_type": "GOLD",
                        "estimated_coins": 25,
                        "summary_label": "Earn 25 Gold Coins",
                    },
                    "configured_sku_attributes": [
                        {"label": "Net Weight", "value": "500", "unit": "g"},
                        {"label": "Protein / Serving", "value": "24", "unit": "g"},
                        {"label": "Flavour", "value": "Dutch Cocoa", "unit": ""},
                    ],
                },
                {
                    "listing_id": "listing-cocoa-1kg",
                    "sku_id": "sku-cocoa-1kg",
                    "sku_code": "HT-CPP-1KG",
                    "variant_name": "1kg Tub (30 Servings)",
                    "selling_price_paise": 229900,
                    "mrp_paise": 299900,
                    "available_stock": 15,
                    "stock_display_status": "IN_STOCK",
                    "max_redeemable_gold_coins": 100,
                    "coin_benefit_paise": 10000,
                    "effective_price_paise": 219900,
                    "purchase_reward": {
                        "reward_type": "GOLD",
                        "estimated_coins": 50,
                        "summary_label": "Earn 50 Gold Coins",
                    },
                    "configured_sku_attributes": [
                        {"label": "Net Weight", "value": "1000", "unit": "g"},
                        {"label": "Protein / Serving", "value": "24", "unit": "g"},
                        {"label": "Flavour", "value": "Dutch Cocoa", "unit": ""},
                    ],
                },
            ],
            "configured_sections": [
                {
                    "section_label": "Key Benefits",
                    "items": [
                        {
                            "label": "Highlights",
                            "data_type": "LIST",
                            "is_custom": False,
                            "value": [
                                "24g complete amino-acid plant protein per 33g scoop",
                                "Zero refined sugar, dairy-free, and gut-friendly digestive enzymes",
                                "Rich raw Dutch cocoa taste — mixes effortlessly in water or oat milk",
                            ],
                        }
                    ],
                },
                {
                    "section_label": "How to Use",
                    "items": [
                        {
                            "label": "Suggested Serving",
                            "data_type": "TEXTAREA",
                            "value": "Mix 1 level scoop (33g) with 250 ml chilled water or almond milk within 30 minutes post-workout.",
                        }
                    ],
                },
            ],
            "applicable_offers": [
                {
                    "id": "coupon-protein10",
                    "code": "PROTEIN10",
                    "title": "Extra 10% Off with PROTEIN10",
                    "subtitle": "Valid on Cocoa Plant Protein & wellness essentials",
                    "application_mode": "COUPON",
                    "summary_label": "10% OFF",
                    "stackable_with_coins": True,
                    "funding_source": "HEALTH_TRIBE",
                }
            ],
        },
        {
            "id": "prod-omega3-60",
            "name": "Vegan Algal Omega-3 Capsules",
            "brand_id": "brand-healthtribe",
            "brand_name": "HealthTribe Nutrition",
            "partner_id": "partner-1",
            "subtitle": "60 Softgels • 500mg EPA + DHA",
            "description": "Sustainably fermented microalgae DHA+EPA softgels without fishy aftertaste.",
            "media": ["/qa-media/omega3-algae.png"],
            "low_stock_threshold": 5,
            "coin_redemption_enabled": True,
            "skus": [
                {
                    "listing_id": "listing-omega3-60",
                    "sku_id": "sku-omega3-60",
                    "sku_code": "HT-OMG-60",
                    "variant_name": "60 Softgels",
                    "selling_price_paise": 79900,
                    "mrp_paise": 99900,
                    "available_stock": 30,
                    "stock_display_status": "IN_STOCK",
                    "max_redeemable_gold_coins": 40,
                    "coin_benefit_paise": 4000,
                    "effective_price_paise": 75900,
                    "purchase_reward": {
                        "reward_type": "GOLD",
                        "estimated_coins": 15,
                        "summary_label": "Earn 15 Gold Coins",
                    },
                    "configured_sku_attributes": [
                        {"label": "Count", "value": "60 Softgels", "unit": ""},
                        {"label": "EPA + DHA", "value": "500", "unit": "mg"},
                    ],
                }
            ],
            "configured_sections": [
                {
                    "section_label": "Key Benefits",
                    "items": [
                        {
                            "label": "Highlights",
                            "data_type": "LIST",
                            "is_custom": False,
                            "value": [
                                "100% plant-based marine microalgae source",
                                "Supports heart, brain, and joint recovery",
                            ],
                        }
                    ],
                }
            ],
            "applicable_offers": [],
        },
        {
            "id": "prod-magnesium-90",
            "name": "Magnesium Glycinate Complex",
            "brand_id": "brand-healthtribe",
            "brand_name": "HealthTribe Rest",
            "partner_id": "partner-1",
            "subtitle": "90 Tablets • High-Absorption Chelated Sleep & Recovery",
            "description": "Gentle chelated magnesium glycinate for deep sleep quality and muscle relaxation.",
            "media": ["/qa-media/magnesium-glycinate.png"],
            "low_stock_threshold": 5,
            "coin_redemption_enabled": True,
            "skus": [
                {
                    "listing_id": "listing-mag-90",
                    "sku_id": "sku-mag-90",
                    "sku_code": "HT-MAG-90",
                    "variant_name": "90 Tablets",
                    "selling_price_paise": 64900,
                    "mrp_paise": 84900,
                    "available_stock": 40,
                    "stock_display_status": "IN_STOCK",
                    "max_redeemable_gold_coins": 30,
                    "coin_benefit_paise": 3000,
                    "effective_price_paise": 61900,
                    "purchase_reward": {
                        "reward_type": "GOLD",
                        "estimated_coins": 12,
                        "summary_label": "Earn 12 Gold Coins",
                    },
                    "configured_sku_attributes": [
                        {"label": "Count", "value": "90 Tablets", "unit": ""},
                        {"label": "Elemental Magnesium", "value": "200", "unit": "mg"},
                    ],
                }
            ],
            "configured_sections": [],
            "applicable_offers": [],
        },
        {
            "id": "prod-matcha-100",
            "name": "Ceremonial Organic Matcha",
            "brand_id": "brand-healthtribe",
            "brand_name": "HealthTribe Botanicals",
            "partner_id": "partner-1",
            "subtitle": "100g Tin • First-Harvest Shade-Grown Uji Matcha",
            "description": "Stone-ground ceremonial grade green tea rich in L-theanine and catechins.",
            "media": ["/qa-media/matcha-tin.png"],
            "low_stock_threshold": 5,
            "coin_redemption_enabled": True,
            "skus": [
                {
                    "listing_id": "listing-matcha-100",
                    "sku_id": "sku-matcha-100",
                    "sku_code": "HT-MAT-100",
                    "variant_name": "100g Airtight Tin",
                    "selling_price_paise": 89900,
                    "mrp_paise": 119900,
                    "available_stock": 18,
                    "stock_display_status": "IN_STOCK",
                    "max_redeemable_gold_coins": 40,
                    "coin_benefit_paise": 4000,
                    "effective_price_paise": 85900,
                    "purchase_reward": {
                        "reward_type": "GOLD",
                        "estimated_coins": 18,
                        "summary_label": "Earn 18 Gold Coins",
                    },
                    "configured_sku_attributes": [
                        {"label": "Net Weight", "value": "100", "unit": "g"},
                        {"label": "Origin", "value": "Uji, Kyoto", "unit": ""},
                    ],
                }
            ],
            "configured_sections": [],
            "applicable_offers": [],
        },
    ]


def _base_url(request: Request) -> str:
    host = (request.headers.get("host") or "").strip() or "192.168.1.16:8765"
    scheme = (request.headers.get("x-forwarded-proto") or "").strip() or request.url.scheme or "http"
    return f"{scheme}://{host}"


def _format_address_display(addr: dict[str, Any]) -> str:
    parts = [
        addr.get("house"),
        addr.get("street"),
        addr.get("landmark"),
        addr.get("locality"),
        addr.get("city"),
        addr.get("state"),
        addr.get("pin_code"),
    ]
    return ", ".join(str(p).strip() for p in parts if p and str(p).strip())


def _default_user_state(user: dict[str, Any]) -> dict[str, Any]:
    addr_id = f"addr-default-{user['user_id']}"
    default_addr = {
        "id": addr_id,
        "full_name": user.get("display_name") or "HealthTribe QA Member",
        "mobile": "9876543210",
        "house": "42, Greenview Enclave",
        "street": "80 Feet Road, 4th Block",
        "landmark": "Near Sony Signal",
        "pin_code": "560034",
        "locality": "Koramangala",
        "city": "Bengaluru",
        "state": "Karnataka",
        "type": "HOME",
        "is_default": True,
    }
    default_addr["formatted_display"] = _format_address_display(default_addr)
    return {
        "gold_balance": 250,
        "silver_balance": 5000,
        "cart": [],  # [{id, product_id, listing_id, sku_id, quantity, use_gold_coins, gc_selected_at}]
        "gc_seq": 0,
        "coupon_code": None,
        "selected_payment_method": "upi",
        "addresses": [default_addr],
        "selected_address_id": addr_id,
        "checkouts": {},
        "checkouts_by_key": {},
        "active_checkout_id": None,
        "orders": [],
    }


def _load_all_state(state_path: Optional[Path] = None) -> dict[str, Any]:
    path = Path(state_path) if state_path else _resolve_state_path()
    if not path.exists():
        return {
            "users": {},
            "stock_overrides": {},
            "processed_webhook_ids": [],
            "rewarded_order_ids": [],
            "reserved_order_ids": [],
            "refunded_order_ids": [],
            "refund_commands": {},
        }
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise RuntimeError(f"Corrupt QA commerce persistence file: {path}") from exc
    if not isinstance(data, dict):
        raise RuntimeError(f"Invalid QA commerce persistence root type in {path}")
    data.setdefault("users", {})
    data.setdefault("stock_overrides", {})
    data.setdefault("processed_webhook_ids", [])
    data.setdefault("rewarded_order_ids", [])
    data.setdefault("reserved_order_ids", [])
    data.setdefault("refunded_order_ids", [])
    data.setdefault("refund_commands", {})
    return data


def _write_state_file(path: Path, data: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
    os.replace(tmp, path)


def _save_all_state(data: dict[str, Any], state_path: Optional[Path] = None) -> None:
    _write_state_file(Path(state_path) if state_path else _resolve_state_path(), data)


def register_qa_commerce_routes(
    app: FastAPI,
    resolve_qa_user: Callable[[Optional[str]], dict[str, Any]],
    *,
    state_path: Optional[Path] = None,
) -> None:
    """Attach isolated QA commerce, offers, cart, tax, and simulated Razorpay routes."""
    for _env_key in ("HT_ENV", "APP_ENV", "FLAVOR", "ENVIRONMENT"):
        _val = (os.environ.get(_env_key) or "").strip().lower()
        if _val in {"prod", "production", "staging", "stage"}:
            raise RuntimeError(f"QA commerce routes forbidden in {_env_key}={_val!r}")

    effective_state_path = Path(state_path) if state_path else _resolve_state_path()

    def _save_all_state(data: dict[str, Any]) -> None:  # noqa: F811
        _write_state_file(effective_state_path, data)

    _ensure_qa_media()
    def _active_catalog() -> tuple[list[dict[str, Any]], dict[str, dict[str, Any]], dict[tuple[str, str], tuple[dict[str, Any], dict[str, Any]]], dict[str, tuple[dict[str, Any], dict[str, Any]]]]:
        from seed_forme_demo import load_forme_demo

        items: list[dict[str, Any]] = []
        stock_overrides = state_store.get("stock_overrides", {})
        for raw_prod in _catalog_definitions():
            prod = dict(raw_prod)
            prod["skus"] = [
                {
                    **s,
                    "available_stock": int(stock_overrides.get(s["sku_id"], s["available_stock"])),
                }
                for s in raw_prod["skus"]
            ]
            items.append(prod)
        forme = load_forme_demo()
        if forme and isinstance(forme.get("products"), list):
            forme_brand = forme.get("brand") or {}
            forme_partner_id = str(forme_brand.get("partner_id") or "partner-forme")
            forme_brand_id = str(forme_brand.get("id") or "DEMO_FORME")
            existing_ids = {p["id"] for p in items}
            for fp in forme["products"]:
                if fp.get("id") not in existing_ids:
                    prod = dict(fp)
                    prod["partner_id"] = prod.get("partner_id") or forme_partner_id
                    prod["brand_id"] = prod.get("brand_id") or forme_brand_id
                    prod["skus"] = [
                        {
                            **s,
                            "available_stock": int(stock_overrides.get(s["sku_id"], s["available_stock"])),
                        }
                        for s in fp["skus"]
                    ]
                    items.append(prod)
                    existing_ids.add(fp["id"])
        by_id = {p["id"]: p for p in items}
        s_lookup: dict[tuple[str, str], tuple[dict[str, Any], dict[str, Any]]] = {}
        l_lookup: dict[str, tuple[dict[str, Any], dict[str, Any]]] = {}
        for prod in items:
            for sku in prod["skus"]:
                s_lookup[(sku["listing_id"], sku["sku_id"])] = (prod, sku)
                l_lookup[sku["listing_id"]] = (prod, sku)
        return items, by_id, s_lookup, l_lookup

    state_store = _load_all_state(effective_state_path)

    def _sync_wallet_to_support_refs(uid: str, user_state: dict[str, Any]) -> None:
        refs = getattr(app.state, "qa_support_refs", None)
        if not refs:
            return
        gold = int(user_state.get("gold_balance", 250))
        silver = int(user_state.get("silver_balance", 0))
        total_silver = gold * 1000 + silver
        chat_rew = refs.get("chat_rew")
        rew_br = refs.get("rew_br")
        ident = refs.get("ident")
        if ident is not None:
            from customer_support.domain.enums import EntityType

            ident.register_entity(uid, EntityType.WALLET, uid)
            ident.register_entity(uid, EntityType.WALLET, f"wallet-{uid}")
            ident.register_entity(uid, EntityType.WALLET, f"wallet-qa-{uid}")
            for chg_id in (
                "chg-qa-steps-1",
                "chg-qa-nutrition-1",
                "chg-qa-sleep-1",
                "local_run_your_way",
                "chal-1",
            ):
                ident.register_entity(uid, EntityType.CHALLENGE, chg_id)
        if chat_rew is not None:
            chat_rew.register_wallet(uid, balance=str(total_silver), currency="SILVER")
            chat_rew.register_challenge(uid, "chg-qa-steps-1", status="IN_PROGRESS", progress_pct=40)
            chat_rew.register_challenge(uid, "chg-qa-nutrition-1", status="IN_PROGRESS", progress_pct=60)
            chat_rew.register_challenge(uid, "local_run_your_way", status="IN_PROGRESS", progress_pct=30)
        if rew_br is not None:
            rew_br.register_wallet(uid, balance=str(total_silver), currency="SILVER")

    def _sync_checkout_payment_to_support_refs(
        uid: str, chk: dict[str, Any], *, status_override: Optional[str] = None
    ) -> None:
        refs = getattr(app.state, "qa_support_refs", None)
        if not refs:
            return
        pay_id = chk.get("payment_order_id")
        if not pay_id:
            return
        from customer_support.domain.enums import EntityType

        ident = refs.get("ident")
        pay_br = refs.get("pay_br")
        if ident is not None:
            ident.register_entity(uid, EntityType.PAYMENT, str(pay_id))
        if pay_br is not None:
            total_rupees = f"{int(chk.get('payable_paise', 0)) / 100:.2f}"
            pay_br.register_payment(
                uid,
                payment_id=str(pay_id),
                order_id=chk.get("order_id"),
                status=status_override or str(chk.get("payment_status") or "REQUIRES_PAYMENT"),
                amount=total_rupees,
                remaining_refundable="0.00",
                currency="INR",
            )

    def _build_shipment_bridge_payloads(order_obj: dict[str, Any]) -> list[dict[str, Any]]:
        shipments_out: list[dict[str, Any]] = []
        for s in order_obj.get("shipments") or []:
            cur = next((t for t in (s.get("timeline") or []) if t.get("state") == "CURRENT"), None)
            trk = s.get("tracking_number")
            carrier = s.get("carrier")
            shipments_out.append(
                {
                    "shipment_id": s.get("id"),
                    "label": s.get("label"),
                    "carrier": carrier,
                    "courier_name": carrier,
                    "tracking_number": trk,
                    "awb_number": trk,
                    "tracking_url": f"https://qa-tracking.local/{trk}" if trk else None,
                    "status": (cur or {}).get("code") or order_obj.get("status"),
                    "item_summary": s.get("item_summary"),
                    "partial_fulfilment": order_obj.get("status") == "PARTIALLY_SHIPPED",
                    "updated_at": order_obj.get("updated_at"),
                }
            )
        return shipments_out

    def _sync_order_to_support_refs(uid: str, order_obj: dict[str, Any]) -> None:
        refs = getattr(app.state, "qa_support_refs", None)
        if not refs:
            return
        from customer_support.domain.enums import EntityType

        ident = refs["ident"]
        orders = refs["orders"]
        cat_attr = refs["cat_attr"]
        partners = refs["partners"]
        ship = refs["ship"]
        pay_br = refs["pay_br"]
        fulfil = refs.get("fulfil")

        oid = order_obj["id"]
        pay_id = str(order_obj.get("payment_ref") or f"pay-{oid}")
        ident.register_entity(uid, EntityType.ORDER, oid)
        ident.register_entity(uid, EntityType.PAYMENT, pay_id)

        items = list(order_obj.get("items") or [])
        line_partners: list[str] = []
        order_lines: list[dict[str, Any]] = []
        for idx, it in enumerate(items):
            line_id = str(it.get("id") or f"oi-{idx + 1}")
            pid = str(
                it.get("partner_id")
                or ("partner-forme" if "forme" in str(it.get("product_id", "")).lower() else "partner-1")
            )
            bid = str(
                it.get("brand_id")
                or ("DEMO_FORME" if pid == "partner-forme" else "brand-healthtribe")
            )
            bname = str(
                it.get("brand_name")
                or ("FORME Nutrition" if pid == "partner-forme" else "HealthTribe Nutrition")
            )
            line_partners.append(pid)
            ident.register_entity(uid, EntityType.ORDER_LINE, line_id)
            order_lines.append(
                {
                    "line_id": line_id,
                    "sku": it.get("sku_id") or it.get("sku_code") or it.get("listing_id") or "SKU-QA",
                    "sku_id": it.get("sku_id"),
                    "sku_code": it.get("sku_code"),
                    "product_id": it.get("product_id"),
                    "product_name": it.get("title"),
                    "brand_id": bid,
                    "brand_name": bname,
                    "qty": int(it.get("quantity", 1)),
                    "unit_price_paise": int(it.get("unit_price_paise", 0)),
                    "partner_id": pid,
                }
            )

        distinct_partners = sorted(set(line_partners))
        is_multi_partner = len(distinct_partners) > 1
        single_partner_id = (
            order_obj.get("partner_id")
            if (not is_multi_partner and order_obj.get("partner_id"))
            else (distinct_partners[0] if len(distinct_partners) == 1 else None)
        )

        provider = str(order_obj.get("fulfilment_provider") or "SHOPIFY")
        paid_paise = int(order_obj.get("paid_paise", 0))
        refunded_paise = int(order_obj.get("refunded_paise", 0))
        rem_paise = max(0, paid_paise - refunded_paise)
        total_rupees = f"{paid_paise / 100:.2f}"
        refunded_rupees = f"{refunded_paise / 100:.2f}"
        rem_rupees = f"{rem_paise / 100:.2f}"
        refund_status = (
            "REFUNDED"
            if (rem_paise == 0 and paid_paise > 0)
            else ("PARTIALLY_REFUNDED" if refunded_paise > 0 else "NOT_APPLICABLE")
        )

        orders.register_order(
            uid,
            oid,
            order_reference=order_obj.get("number") or oid,
            total_paid=total_rupees,
            total_refunded=refunded_rupees,
            remaining_refundable=rem_rupees,
            currency="INR",
            placed_at=order_obj.get("placed_at") or _now_iso(),
            lines=order_lines,
        )
        orders._orders[(uid, oid)]["order_number"] = order_obj.get("number") or order_obj.get("order_number") or oid
        orders._orders[(uid, oid)]["status"] = order_obj.get("status", "CONFIRMED")
        orders._orders[(uid, oid)]["updated_at"] = order_obj.get("updated_at") or _now_iso()
        orders._orders[(uid, oid)]["partner_id"] = single_partner_id
        orders._orders[(uid, oid)]["partner_ids"] = distinct_partners
        orders._orders[(uid, oid)]["is_multi_partner"] = is_multi_partner
        orders._orders[(uid, oid)]["payment_id"] = pay_id
        orders._orders[(uid, oid)]["refund_status"] = order_obj.get("refund_status") or refund_status

        shipments_out = _build_shipment_bridge_payloads(order_obj)
        ship_id = shipments_out[0]["shipment_id"] if shipments_out else None

        if not is_multi_partner:
            pid = single_partner_id or "partner-1"
            first_line = order_lines[0] if order_lines else {}
            partners.register_order_attribution(
                oid,
                partner_id=pid,
                provider=provider,
                connection_id=f"qa-conn-{pid}",
            )
            ship.register_shipments(pid, oid, shipments_out)
            cat_attr.register_attribution(
                EntityType.ORDER,
                oid,
                brand_id=first_line.get("brand_id") or ("DEMO_FORME" if pid == "partner-forme" else "brand-healthtribe"),
                brand_name=first_line.get("brand_name") or ("FORME Nutrition" if pid == "partner-forme" else "HealthTribe Nutrition"),
                product_id=first_line.get("product_id"),
                product_name=first_line.get("product_name"),
                sku_id=first_line.get("sku_id") or first_line.get("sku_code"),
                batch_number="BATCH-QA-2026",
                partner_id=pid,
                fulfilment_provider=provider,
                shipment_id=ship_id,
            )
            if fulfil is not None:
                fulfil.register_units(
                    oid,
                    [
                        {
                            "unit_id": f"fu-{oid}-{pid}",
                            "partner_id": pid,
                            "line_ids": tuple(l["line_id"] for l in order_lines),
                        }
                    ],
                )
        else:
            partners._attributions.pop((oid, None), None)
            cat_attr._records.pop((EntityType.ORDER.value, oid, None), None)
            ship.register_shipments("PLATFORM", oid, shipments_out)
            units: list[dict[str, Any]] = []
            for pid in distinct_partners:
                p_lines = [l for l in order_lines if l["partner_id"] == pid]
                partners.register_order_attribution(
                    oid,
                    partner_id=pid,
                    provider=provider,
                    connection_id=f"qa-conn-{pid}",
                    fulfilment_unit_id=f"fu-{oid}-{pid}",
                )
                ship.register_shipments(pid, oid, shipments_out)
                units.append(
                    {
                        "unit_id": f"fu-{oid}-{pid}",
                        "partner_id": pid,
                        "line_ids": tuple(l["line_id"] for l in p_lines),
                    }
                )
            if fulfil is not None:
                fulfil.register_units(oid, units)
            for l in order_lines:
                rec = {
                    "brand_id": l["brand_id"],
                    "brand_name": l["brand_name"],
                    "product_id": l["product_id"],
                    "product_name": l["product_name"],
                    "sku_id": l["sku_id"] or l["sku_code"],
                    "batch_number": "BATCH-QA-2026",
                    "partner_id": l["partner_id"],
                    "fulfilment_provider": provider,
                    "shipment_id": ship_id,
                }
                cat_attr._records[(EntityType.ORDER.value, oid, l["line_id"])] = dict(rec)
                cat_attr._records[(EntityType.ORDER_LINE.value, l["line_id"], None)] = dict(rec)

        pay_br.register_payment(
            uid,
            payment_id=pay_id,
            order_id=oid,
            status=(
                "REFUNDED"
                if (rem_paise == 0 and paid_paise > 0)
                else ("PARTIALLY_REFUNDED" if refunded_paise > 0 else "CAPTURED")
            ),
            amount=total_rupees,
            remaining_refundable=rem_rupees,
            currency="INR",
        )

    def _on_support_refund_executed(ev: dict[str, Any]) -> None:
        command_key = str(ev.get("command_key") or "").strip()
        if not command_key:
            return
        refund_cmds = state_store.setdefault("refund_commands", {})
        if command_key in refund_cmds:
            return
        target_order_id = ev.get("order_id")
        target_payment_id = str(ev.get("payment_id") or "")
        amt_rupees = str(ev.get("amount") or "0.00")
        refund_paise = int(Decimal(amt_rupees) * 100)
        now = _now_iso()
        res = ev.get("result") or {}

        for uid, ustate in (state_store.get("users") or {}).items():
            for ord_obj in ustate.get("orders") or []:
                matches_order = target_order_id and ord_obj.get("id") == target_order_id
                matches_pay = target_payment_id and ord_obj.get("payment_ref") == target_payment_id
                if matches_order or matches_pay:
                    paid_paise = int(ord_obj.get("paid_paise", 0))
                    prev_refunded = int(ord_obj.get("refunded_paise", 0))
                    new_refunded = min(paid_paise, prev_refunded + refund_paise)
                    rem_paise = max(0, paid_paise - new_refunded)
                    ord_obj["refunded_paise"] = new_refunded
                    ord_obj["remaining_refundable_paise"] = rem_paise
                    ord_obj["payment_status"] = "REFUNDED" if rem_paise == 0 else "PARTIALLY_REFUNDED"
                    ord_obj["refund_status"] = "REFUNDED" if rem_paise == 0 else "PARTIALLY_REFUNDED"
                    ord_obj["updated_at"] = now
                    if rem_paise == 0 and paid_paise > 0:
                        ord_obj["status"] = "REFUNDED"
                        ord_obj["status_label"] = "Refunded"
                    ord_obj.setdefault("refunds", []).append(
                        {
                            "command_key": command_key,
                            "payment_id": target_payment_id,
                            "amount_paise": refund_paise,
                            "amount_rupees": amt_rupees,
                            "currency": str(ev.get("currency") or "INR"),
                            "external_ref": res.get("external_ref"),
                            "operation_id": res.get("operation_id"),
                            "created_at": now,
                        }
                    )
                    refund_cmds[command_key] = {
                        "order_id": ord_obj["id"],
                        "payment_id": target_payment_id,
                        "amount_paise": refund_paise,
                        "status": "SUCCEEDED",
                        "external_ref": res.get("external_ref"),
                        "operation_id": res.get("operation_id"),
                        "created_at": now,
                    }
                    _sync_order_to_support_refs(uid, ord_obj)
                    _save_all_state(state_store)
                    return

    def _hydrate_persisted_state_to_support() -> None:
        refs = getattr(app.state, "qa_support_refs", None)
        if refs and refs.get("pay_br") is not None:
            pay_br = refs["pay_br"]
            if hasattr(pay_br, "on_refund_executed"):
                pay_br.on_refund_executed = _on_support_refund_executed
            for cmd_key, cmd_rec in (state_store.get("refund_commands") or {}).items():
                if hasattr(pay_br, "_executed_by_command"):
                    pay_br._executed_by_command[cmd_key] = {
                        "command_key": cmd_key,
                        "status": cmd_rec.get("status", "SUCCEEDED"),
                        "external_ref": cmd_rec.get("external_ref"),
                        "operation_id": cmd_rec.get("operation_id"),
                        "amount": f"{int(cmd_rec.get('amount_paise', 0)) / 100:.2f}",
                        "currency": "INR",
                    }
        for uid, ustate in (state_store.get("users") or {}).items():
            _sync_wallet_to_support_refs(uid, ustate)
            for chk in (ustate.get("checkouts") or {}).values():
                _sync_checkout_payment_to_support_refs(uid, chk)
            for ord_obj in ustate.get("orders") or []:
                _sync_order_to_support_refs(uid, ord_obj)
        for default_uid in ("cust-demo-1", "cust-demo-2"):
            if default_uid not in (state_store.get("users") or {}):
                _sync_wallet_to_support_refs(default_uid, {"gold_balance": 250, "silver_balance": 0})

    def _get_user_state(user: dict[str, Any]) -> dict[str, Any]:
        uid = user["user_id"]
        users = state_store.setdefault("users", {})
        if uid not in users:
            users[uid] = _default_user_state(user)
            _save_all_state(state_store)
            _sync_wallet_to_support_refs(uid, users[uid])
            for ord_obj in users[uid].get("orders") or []:
                _sync_order_to_support_refs(uid, ord_obj)
        return users[uid]

    def _build_cart_payload(user_state: dict[str, Any], base: str) -> dict[str, Any]:
        _, catalog_by_id, _, _ = _active_catalog()
        gold_balance = int(user_state.get("gold_balance", 250))
        remaining_gc = max(0, gold_balance)
        items_out: list[dict[str, Any]] = []
        subtotal_paise = 0
        mrp_total_paise = 0
        gc_redeemed_total = 0
        coin_discount_paise = 0
        est_gold_reward = 0
        est_silver_reward = 0

        raw_cart = list(user_state.get("cart", []))
        resolved_entries: list[tuple[int, dict[str, Any], dict[str, Any], dict[str, Any], int]] = []
        for idx, entry in enumerate(raw_cart):
            prod = catalog_by_id.get(entry["product_id"])
            if not prod:
                continue
            sku = next((s for s in prod["skus"] if s["listing_id"] == entry["listing_id"]), None)
            if not sku:
                continue
            qty = max(1, int(entry.get("quantity", 1)))
            resolved_entries.append((idx, entry, prod, sku, qty))

        # Prioritize most recently enabled use_gold_coins items when allocating finite Gold Coin balance
        gc_allocations: dict[str, int] = {}
        enabled = [
            row for row in resolved_entries
            if row[1].get("use_gold_coins") and int(row[3].get("max_redeemable_gold_coins", 0)) * row[4] > 0
        ]
        enabled.sort(key=lambda r: (int(r[1].get("gc_selected_at", 0)), -r[0]), reverse=True)
        for _idx, entry, _prod, sku, qty in enabled:
            cap = int(sku.get("max_redeemable_gold_coins", 0)) * qty
            alloc = min(cap, remaining_gc) if remaining_gc > 0 else 0
            gc_allocations[entry["id"]] = alloc
            remaining_gc -= alloc

        for _idx, entry, prod, sku, qty in resolved_entries:
            unit_price = int(sku["selling_price_paise"])
            unit_mrp = int(sku["mrp_paise"])
            subtotal_paise += unit_price * qty
            mrp_total_paise += unit_mrp * qty

            max_gc_for_line = int(sku.get("max_redeemable_gold_coins", 0)) * qty
            redeemed_gc = gc_allocations.get(entry["id"], 0)
            gc_applied = redeemed_gc * 100
            gc_redeemed_total += redeemed_gc
            coin_discount_paise += gc_applied

            if max_gc_for_line <= 0:
                gc_reason = "Not eligible on this SKU"
            elif redeemed_gc == 0 and gold_balance <= 0:
                gc_reason = "No Gold Coins left in wallet"
            elif redeemed_gc == 0 and remaining_gc <= 0:
                gc_reason = f"Wallet limit ({gold_balance} GC) already applied in cart"
            else:
                gc_reason = None

            reward = sku.get("purchase_reward") or {}
            reward_coins = int(reward.get("estimated_coins", 0)) * qty
            reward_type = reward.get("reward_type", "NONE")
            if reward_type == "GOLD":
                est_gold_reward += reward_coins
            elif reward_type == "SILVER":
                est_silver_reward += reward_coins

            brand_id = prod.get("brand_id") or (
                "DEMO_FORME" if "forme" in prod["id"].lower() else "brand-healthtribe"
            )
            partner_id = prod.get("partner_id") or "partner-1"

            items_out.append(
                {
                    "id": entry["id"],
                    "listing_id": sku["listing_id"],
                    "sku_id": sku["sku_id"],
                    "sku_code": sku["sku_code"],
                    "product_id": prod["id"],
                    "product_name": prod["name"],
                    "brand_id": brand_id,
                    "brand_name": prod.get("brand_name", "HealthTribe Nutrition"),
                    "partner_id": partner_id,
                    "variant_name": sku["variant_name"],
                    "primary_media_url": f"{base}{prod['media'][0]}",
                    "quantity": qty,
                    "available_stock": int(sku["available_stock"]),
                    "selling_price_paise": unit_price,
                    "mrp_paise": unit_mrp,
                    "redeemable_gc": max_gc_for_line,
                    "redeemed_gc": redeemed_gc,
                    "gc_applied_paise": gc_applied,
                    "gc_reason": gc_reason,
                    "purchase_reward": {
                        "reward_type": reward_type,
                        "estimated_coins": reward_coins,
                        "summary_label": f"Earn {reward_coins} Gold Coins",
                    },
                }
            )

        mrp_savings = max(0, mrp_total_paise - subtotal_paise)
        coupon_code = user_state.get("coupon_code")
        coupon_applied = coupon_code == "PROTEIN10" and subtotal_paise > 0
        coupon_discount = round(subtotal_paise * 0.10) if coupon_applied else 0

        taxable_paise = max(0, subtotal_paise - coupon_discount - coin_discount_paise)
        gst_paise = round(taxable_paise * 0.18) if items_out else 0
        shipping_paise = 0 if (not items_out or taxable_paise >= 99900) else 4900
        payable_paise = taxable_paise + gst_paise + shipping_paise if items_out else 0
        gross_savings = mrp_savings + coupon_discount + coin_discount_paise

        bill: list[dict[str, Any]] = []
        if items_out:
            bill.append({"label": "Item total", "paise": subtotal_paise})
            if coupon_discount > 0:
                bill.append({"label": f"Coupon ({coupon_code})", "paise": -coupon_discount})
            if coin_discount_paise > 0:
                bill.append({"label": f"Gold Coins ({gc_redeemed_total} GC)", "paise": -coin_discount_paise})
            bill.append({"label": "GST & Taxes (18%)", "paise": gst_paise})
            bill.append(
                {
                    "label": "Delivery fee",
                    "paise": shipping_paise,
                    "original_paise": 4900 if shipping_paise == 0 else None,
                }
            )

        savings: list[dict[str, Any]] = []
        if mrp_savings > 0:
            savings.append({"label": "Discount on MRP", "paise": mrp_savings})
        if coupon_discount > 0:
            savings.append({"label": f"Coupon {coupon_code}", "paise": coupon_discount})
        if coin_discount_paise > 0:
            savings.append({"label": "Gold Coins redeemed", "paise": coin_discount_paise})
        if items_out and shipping_paise == 0:
            savings.append({"label": "Free Delivery unlocked", "paise": 4900})

        coupons = [
            {
                "id": "PROTEIN10",
                "title": "PROTEIN10 — 10% Off Order",
                "subtitle": "Save 10% on Cocoa Plant Protein & wellness cart",
                "kind": "coupon",
                "eligible": bool(items_out),
                "selected": coupon_applied,
                "reason": None if items_out else "Add an item to apply",
            }
        ]

        hash_input = json.dumps(
            {
                "items": [(i["listing_id"], i["quantity"], i["redeemed_gc"]) for i in items_out],
                "coupon": coupon_code,
                "payable": payable_paise,
            },
            sort_keys=True,
        )
        quote_hash = hashlib.sha256(hash_input.encode("utf-8")).hexdigest()[:16]

        return {
            "currency_config_version": 1,
            "items": items_out,
            "subtotal_paise": subtotal_paise,
            "payable_paise": payable_paise,
            "mrp_savings_paise": mrp_savings,
            "gross_savings_paise": gross_savings,
            "coupon_code": coupon_code,
            "coupon_discount_paise": coupon_discount,
            "coin_discount_paise": coin_discount_paise,
            "tax_paise": gst_paise,
            "bill": bill,
            "savings": savings,
            "available_coupons": coupons,
            "automatic_offers": [],
            "notices": [
                "Includes 18% GST breakdown in bill summary. Orders >= ₹999 qualify for Free Delivery."
            ] if items_out else [],
            "can_enter_coupon": True,
            "can_checkout": bool(items_out),
            "all_eligible": True,
            "wallet_coin_eligible": True,
            "wallet_gold_balance": gold_balance,
            "silver_per_gold": 1000,
            "paise_per_gold": 100,
            "gc_redeemed": gc_redeemed_total,
            "estimated_rewards": {
                "gold_coins": est_gold_reward,
                "silver_coins": est_silver_reward,
            },
            "payment_methods": DEFAULT_PAYMENT_METHODS,
            "payment_method_id": user_state.get("selected_payment_method") or "upi",
            "quote_hash": quote_hash,
        }

    @app.get("/qa-media/{filename}")
    async def serve_qa_media(filename: str):
        safe_name = os.path.basename(filename)
        for base_dir in (MEDIA_DIR, COMMERCE_ASSETS_DIR):
            target = (base_dir / safe_name).resolve()
            if target.exists() and target.parent == base_dir.resolve():
                media_type = "image/webp" if safe_name.lower().endswith(".webp") else None
                return FileResponse(target, media_type=media_type)
        raise HTTPException(status_code=404, detail="Media file not found")

    @app.get("/api/offers/active")
    async def qa_active_offers(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        # Allow both pre-login & logged-in Discover fetch cleanly
        if authorization:
            try:
                resolve_qa_user(authorization)
            except HTTPException:
                pass
        from seed_forme_demo import load_forme_demo

        catalog, catalog_by_id, _, _ = _active_catalog()
        base = _base_url(request)
        offer_img = f"{base}/qa-media/cocoa-protein-offer.png"
        prod_img = f"{base}/qa-media/cocoa-plant-protein-500g.jpg"
        eligible_by_id: dict[str, dict[str, Any]] = {}
        eligible_products: list[dict[str, Any]] = []
        for prod in catalog:
            prices = [int(s["selling_price_paise"]) for s in prod["skus"]]
            mrps = [int(s["mrp_paise"]) for s in prod["skus"]]
            stock = sum(int(s["available_stock"]) for s in prod["skus"])
            entry = {
                "id": prod["id"],
                "slug": prod["id"],
                "name": prod["name"],
                "subtitle": prod["subtitle"],
                "brand_name": prod["brand_name"],
                "category_name": prod.get("category_name") or "Nutrition",
                "min_selling_price_paise": min(prices),
                "min_mrp_paise": min(mrps),
                "total_available_stock": stock,
                "primary_media_url": f"{base}{prod['media'][0]}",
                "is_coin_redeemable": True,
                "max_coin_discount_bps": 1000,
            }
            eligible_products.append(entry)
            eligible_by_id[prod["id"]] = entry

        offers: list[dict[str, Any]] = []
        forme = load_forme_demo()
        if forme and isinstance(forme.get("campaigns"), list):
            for camp in forme["campaigns"]:
                target_id = camp.get("target_product_id")
                if target_id not in catalog_by_id:
                    continue
                linked_ids = [pid for pid in camp.get("linked_product_ids", []) if pid in eligible_by_id]
                offers.append(
                    {
                        "id": camp["id"],
                        "campaign_code": camp.get("campaign_code", camp["id"]),
                        "is_active": True,
                        "title": camp["title"],
                        "subtitle": camp["subtitle"],
                        "brand": camp["brand"],
                        "product_image_url": f"{base}{camp['banner_path']}?v=1x1",
                        "gallery_images": [
                            f"{base}{camp['banner_path']}?v=1x1",
                            f"{base}{camp['product_path']}",
                        ],
                        "currency_symbol": "₹",
                        "offer_price": camp["offer_price"],
                        "original_price": camp["original_price"],
                        "discount_label": camp["discount_label"],
                        "cta_text": camp["cta_text"],
                        "qty_options": [1, 2, 3],
                        "target_type": camp.get("target_type", "product"),
                        "target_product_id": target_id,
                        "linked_product_ids": linked_ids or [target_id],
                        "eligible_products": [eligible_by_id[pid] for pid in (linked_ids or [target_id])],
                        "is_publicly_visible": True,
                        "starts_at": "2026-01-01T00:00:00Z",
                        "ends_at": "2030-01-01T00:00:00Z",
                    }
                )

        offers.append(
            {
                "id": "offer-cocoa-protein-qa",
                "is_active": True,
                "title": "Cocoa Plant Protein Powder",
                "subtitle": "24g Plant Protein • Code PROTEIN10 for 10% Extra Off",
                "brand": "HealthTribe Nutrition",
                "product_image_url": offer_img,
                "gallery_images": [offer_img, prod_img],
                "currency_symbol": "₹",
                "offer_price": 1299,
                "original_price": 1699,
                "discount_label": "24% OFF",
                "qty_options": [1, 2, 3],
                "target_type": "collection",
                "target_product_id": "prod-cocoa-protein-500g",
                "linked_product_ids": [p["id"] for p in catalog],
                "eligible_products": eligible_products,
                "is_publicly_visible": True,
                "starts_at": "2026-01-01T00:00:00Z",
                "ends_at": "2030-01-01T00:00:00Z",
            }
        )
        return {"offers": offers}

    @app.get("/api/wallet/balance")
    async def qa_wallet_balance(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        return {
            "wallet_storage_version": "DENOMINATION_SPLIT",
            "silver_per_gold": 1000,
            "paise_per_gold": 100,
            "gold_balance": int(st.get("gold_balance", 250)),
            "silver_balance": int(st.get("silver_balance", 5000)),
        }

    @app.get("/api/commerce/products")
    async def qa_commerce_products(
        request: Request,
        q: Optional[str] = None,
        brand_id: Optional[str] = None,
        category_id: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        if authorization:
            resolve_qa_user(authorization)
        catalog, _, _, _ = _active_catalog()
        base = _base_url(request)
        q_clean = (q or "").strip().lower()
        q_tokens = [t for t in q_clean.split() if t]
        brand_clean = (brand_id or "").strip().lower()
        cat_clean = (category_id or "").strip().lower()
        items = []
        for prod in catalog:
            searchable = " ".join(
                [
                    prod.get("id", ""),
                    prod.get("product_code", ""),
                    prod["name"],
                    prod.get("brand_id", ""),
                    prod["brand_name"],
                    prod.get("category_code", ""),
                    prod.get("category_name", ""),
                    prod.get("subcategory", ""),
                    prod["subtitle"],
                    prod["description"],
                    " ".join(
                        f"{s.get('sku_code', '')} {s.get('variant_name', '')}"
                        for s in prod["skus"]
                    ),
                ]
            ).lower()
            if q_tokens and not (q_clean in searchable or all(t in searchable for t in q_tokens)):
                continue
            if brand_clean and brand_clean not in f"{prod.get('brand_id', '')} {prod['brand_name']}".lower():
                continue
            if cat_clean and cat_clean not in f"{prod.get('category_code', '')} {prod.get('category_name', '')} {prod.get('subcategory', '')}".lower():
                continue
            prices = [int(s["selling_price_paise"]) for s in prod["skus"]]
            mrps = [int(s["mrp_paise"]) for s in prod["skus"]]
            stock = sum(int(s["available_stock"]) for s in prod["skus"])
            gallery = [
                f"{base}{m}?v=1x1" if m.endswith("campaign.webp") else f"{base}{m}"
                for m in prod["media"]
            ]
            items.append(
                {
                    "id": prod["id"],
                    "product_code": prod.get("product_code", prod["id"]),
                    "name": prod["name"],
                    "brand_id": prod.get("brand_id"),
                    "brand_name": prod["brand_name"],
                    "partner_id": prod.get("partner_id"),
                    "category_code": prod.get("category_code"),
                    "category_name": prod.get("category_name"),
                    "subcategory": prod.get("subcategory"),
                    "subtitle": prod["subtitle"],
                    "primary_media_url": gallery[0],
                    "gallery_images": gallery,
                    "min_selling_price_paise": min(prices),
                    "min_mrp_paise": min(mrps),
                    "total_available_stock": stock,
                }
            )
        return {"items": items}

    @app.get("/api/commerce/products/{product_id}")
    async def qa_commerce_product_detail(
        product_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        if authorization:
            resolve_qa_user(authorization)
        _, catalog_by_id, _, _ = _active_catalog()
        prod = catalog_by_id.get(product_id)
        if not prod:
            raise HTTPException(status_code=404, detail="Product not found")
        base = _base_url(request)
        return {
            "product": {
                "id": prod["id"],
                "name": prod["name"],
                "brand_id": prod.get("brand_id"),
                "brand_name": prod["brand_name"],
                "partner_id": prod.get("partner_id"),
                "description": prod["description"],
                "low_stock_threshold": prod["low_stock_threshold"],
                "coin_redemption_enabled": prod["coin_redemption_enabled"],
                "configured_sections": prod["configured_sections"],
                "applicable_offers": prod["applicable_offers"],
            },
            "media": [
                {
                    "url": (
                        f"{base}{url}?v=1x1"
                        if url.endswith("campaign.webp")
                        else f"{base}{url}"
                    ),
                    "display_order": idx,
                }
                for idx, url in enumerate(prod["media"])
            ],
            "skus": prod["skus"],
        }

    @app.get("/api/commerce/cart")
    async def qa_get_cart(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        return _build_cart_payload(st, _base_url(request))

    @app.post("/api/commerce/cart/items")
    async def qa_add_cart_item(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        body = await request.json()
        listing_id = str(body.get("listing_id") or "").strip()
        sku_id = str(body.get("sku_id") or "").strip()
        qty = max(1, int(body.get("quantity") or 1))

        _, _, sku_lookup, listing_lookup = _active_catalog()
        pair = sku_lookup.get((listing_id, sku_id)) or listing_lookup.get(listing_id)
        if not pair:
            raise HTTPException(status_code=404, detail="Product SKU not found")
        prod, sku = pair

        existing = next((c for c in st["cart"] if c["listing_id"] == sku["listing_id"]), None)
        if existing:
            existing["quantity"] = min(int(sku["available_stock"]), existing["quantity"] + qty)
        else:
            st["cart"].append(
                {
                    "id": f"ci-{uuid.uuid4().hex[:10]}",
                    "product_id": prod["id"],
                    "listing_id": sku["listing_id"],
                    "sku_id": sku["sku_id"],
                    "quantity": min(int(sku["available_stock"]), qty),
                    "use_gold_coins": False,
                }
            )
        _save_all_state(state_store)
        return _build_cart_payload(st, _base_url(request))

    @app.patch("/api/commerce/cart/items/{item_id}")
    async def qa_update_cart_item(
        item_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        body = await request.json()
        item = next((c for c in st["cart"] if c["id"] == item_id), None)
        if not item:
            raise HTTPException(status_code=404, detail="Cart item not found")
        _, _, _, listing_lookup = _active_catalog()
        pair = listing_lookup.get(item["listing_id"])
        max_stock = int(pair[1]["available_stock"]) if pair else 99
        if "quantity" in body and body["quantity"] is not None:
            new_qty = int(body["quantity"])
            if new_qty <= 0:
                st["cart"] = [c for c in st["cart"] if c["id"] != item_id]
            else:
                item["quantity"] = min(max_stock, new_qty)
        if "use_gold_coins" in body and body["use_gold_coins"] is not None:
            enabled_flag = bool(body["use_gold_coins"])
            item["use_gold_coins"] = enabled_flag
            if enabled_flag:
                st["gc_seq"] = int(st.get("gc_seq", 0)) + 1
                item["gc_selected_at"] = st["gc_seq"]
        _save_all_state(state_store)
        return _build_cart_payload(st, _base_url(request))

    @app.post("/api/commerce/cart/payment-method")
    async def qa_select_payment_method(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        body = await request.json()
        method_id = str(body.get("payment_method_id") or "").strip().lower()
        valid_ids = {m["id"] for m in DEFAULT_PAYMENT_METHODS}
        if method_id not in valid_ids:
            raise HTTPException(status_code=400, detail="Unsupported payment method")
        st["selected_payment_method"] = method_id
        _save_all_state(state_store)
        return _build_cart_payload(st, _base_url(request))

    @app.delete("/api/commerce/cart/items/{item_id}")
    async def qa_delete_cart_item(
        item_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        st["cart"] = [c for c in st["cart"] if c["id"] != item_id]
        _save_all_state(state_store)
        return _build_cart_payload(st, _base_url(request))

    @app.post("/api/commerce/cart/coupon")
    async def qa_apply_coupon(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        body = await request.json()
        code = str(body.get("code") or "").strip().upper()
        if code != "PROTEIN10":
            raise HTTPException(
                status_code=400,
                detail="Invalid coupon code. Try PROTEIN10 for 10% off.",
            )
        st["coupon_code"] = code
        _save_all_state(state_store)
        return _build_cart_payload(st, _base_url(request))

    @app.delete("/api/commerce/cart/coupon")
    async def qa_remove_coupon(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        st["coupon_code"] = None
        _save_all_state(state_store)
        return _build_cart_payload(st, _base_url(request))

    @app.get("/api/commerce/addresses")
    async def qa_list_addresses(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        return {
            "addresses": st.get("addresses", []),
            "selected_id": st.get("selected_address_id"),
        }

    @app.post("/api/commerce/addresses")
    async def qa_create_address(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        body = await request.json()
        addr_id = f"addr-{uuid.uuid4().hex[:8]}"
        is_default = bool(body.get("is_default", not st["addresses"]))
        if is_default:
            for existing in st["addresses"]:
                existing["is_default"] = False
        new_addr = {
            "id": addr_id,
            "full_name": str(body.get("full_name") or user.get("display_name") or "").strip(),
            "mobile": str(body.get("mobile") or "").strip(),
            "house": str(body.get("house") or "").strip(),
            "street": str(body.get("street") or "").strip(),
            "landmark": str(body.get("landmark") or "").strip() or None,
            "pin_code": str(body.get("pin_code") or "").strip(),
            "locality": str(body.get("locality") or "").strip() or None,
            "city": str(body.get("city") or "").strip(),
            "state": str(body.get("state") or "").strip(),
            "type": str(body.get("type") or "HOME").upper(),
            "is_default": is_default,
        }
        new_addr["formatted_display"] = _format_address_display(new_addr)
        st["addresses"].append(new_addr)
        st["selected_address_id"] = addr_id
        _save_all_state(state_store)
        return {"address": new_addr, "selected_id": st["selected_address_id"]}

    @app.put("/api/commerce/addresses/{address_id}")
    async def qa_update_address(
        address_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        body = await request.json()
        target = next((a for a in st["addresses"] if a["id"] == address_id), None)
        if not target:
            raise HTTPException(status_code=404, detail="Address not found")
        if body.get("is_default"):
            for a in st["addresses"]:
                a["is_default"] = False
        for key in ("full_name", "mobile", "house", "street", "landmark", "pin_code", "locality", "city", "state", "type", "is_default"):
            if key in body:
                target[key] = body[key]
        target["formatted_display"] = _format_address_display(target)
        _save_all_state(state_store)
        return {"address": target, "selected_id": st.get("selected_address_id")}

    @app.post("/api/commerce/addresses/{address_id}/select")
    async def qa_select_address(
        address_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        target = next((a for a in st["addresses"] if a["id"] == address_id), None)
        if not target:
            raise HTTPException(status_code=404, detail="Address not found")
        st["selected_address_id"] = address_id
        _save_all_state(state_store)
        return {"address": target, "selected_id": address_id}

    @app.post("/api/commerce/addresses/{address_id}/default")
    async def qa_default_address(
        address_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        target = next((a for a in st["addresses"] if a["id"] == address_id), None)
        if not target:
            raise HTTPException(status_code=404, detail="Address not found")
        for a in st["addresses"]:
            a["is_default"] = a["id"] == address_id
        st["selected_address_id"] = address_id
        _save_all_state(state_store)
        return {"address": target, "selected_id": address_id}

    @app.delete("/api/commerce/addresses/{address_id}")
    async def qa_delete_address(
        address_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        st["addresses"] = [a for a in st["addresses"] if a["id"] != address_id]
        if st.get("selected_address_id") == address_id:
            st["selected_address_id"] = st["addresses"][0]["id"] if st["addresses"] else None
        _save_all_state(state_store)
        return {"deleted": True, "selected_id": st.get("selected_address_id")}

    @app.get("/api/commerce/checkouts/active")
    async def qa_active_checkout(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        chk_id = st.get("active_checkout_id")
        chk = st.get("checkouts", {}).get(chk_id) if chk_id else None
        if not chk or chk.get("status") in {"CONFIRMED", "CANCELLED", "EXPIRED"}:
            return {"active": False, "checkout": None}
        return {"active": True, "checkout": chk}

    @app.post("/api/commerce/checkout")
    async def qa_start_checkout(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        body = await request.json()
        cart_payload = _build_cart_payload(st, _base_url(request))
        if not cart_payload["items"]:
            raise HTTPException(status_code=400, detail="Your cart is empty.")

        idem_key = str(body.get("idempotency_key") or "").strip()
        if idem_key:
            existing_id = st.get("checkouts_by_key", {}).get(idem_key)
            if existing_id and existing_id in st.get("checkouts", {}):
                return st["checkouts"][existing_id]

        accepted_hash = str(body.get("accepted_quote_hash") or "").strip()
        if accepted_hash and accepted_hash != cart_payload["quote_hash"]:
            raise HTTPException(
                status_code=409,
                detail={
                    "code": "CART_CHANGED",
                    "message": "Cart totals changed. Review updated cart before checkout.",
                    "cart": cart_payload,
                },
            )

        addr_id = body.get("delivery_address_id") or st.get("selected_address_id")
        addr = next((a for a in st["addresses"] if a["id"] == addr_id), None)
        if not addr and st["addresses"]:
            addr = st["addresses"][0]

        method_id = st.get("selected_payment_method") or "upi"
        method_label = next(
            (m["label"] for m in DEFAULT_PAYMENT_METHODS if m["id"] == method_id),
            "UPI",
        )

        chk_id = f"chk_{uuid.uuid4().hex[:12]}"
        checkout_obj = {
            "id": chk_id,
            "status": "REQUIRES_PAYMENT" if cart_payload["payable_paise"] > 0 else "PENDING_PAYMENT",
            "payment_status": "NOT_STARTED",
            "payment_provider": "RAZORPAY",
            "payment_method_id": method_id,
            "payment_method_label": method_label,
            "payment_order_id": None,
            "payment_failure_reason": None,
            "order_id": None,
            "remaining_seconds": 900,
            "payable_paise": cart_payload["payable_paise"],
            "subtotal_paise": cart_payload["subtotal_paise"],
            "mrp_savings_paise": cart_payload["mrp_savings_paise"],
            "gross_savings_paise": cart_payload["gross_savings_paise"],
            "coupon_discount_paise": cart_payload["coupon_discount_paise"],
            "coin_discount_paise": cart_payload["coin_discount_paise"],
            "gc_redeemed": cart_payload["gc_redeemed"],
            "bill": cart_payload["bill"],
            "savings": cart_payload["savings"],
            "items": cart_payload["items"],
            "delivery_address_snapshot": addr,
            "estimated_rewards": cart_payload["estimated_rewards"],
            "quote_hash": cart_payload["quote_hash"],
            "created_at": _now_iso(),
        }
        st.setdefault("checkouts", {})[chk_id] = checkout_obj
        if idem_key:
            st.setdefault("checkouts_by_key", {})[idem_key] = chk_id
        st["active_checkout_id"] = chk_id
        _save_all_state(state_store)
        return checkout_obj

    @app.get("/api/commerce/checkouts/{checkout_id}")
    async def qa_get_checkout(
        checkout_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        chk = st.get("checkouts", {}).get(checkout_id)
        if not chk:
            raise HTTPException(status_code=404, detail="Checkout session not found")
        return chk

    @app.post("/api/commerce/checkouts/{checkout_id}/cancel")
    async def qa_cancel_checkout(
        checkout_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        chk = st.get("checkouts", {}).get(checkout_id)
        if not chk:
            raise HTTPException(status_code=404, detail="Checkout session not found")
        chk["status"] = "CANCELLED"
        if st.get("active_checkout_id") == checkout_id:
            st["active_checkout_id"] = None
        _save_all_state(state_store)
        return chk

    @app.post("/api/commerce/checkouts/{checkout_id}/initiate-payment")
    async def qa_initiate_payment(
        checkout_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        chk = st.get("checkouts", {}).get(checkout_id)
        if not chk:
            raise HTTPException(status_code=404, detail="Checkout session not found")
        rzp_order_id = chk.get("payment_order_id") or f"order_QA_{uuid.uuid4().hex[:10]}"
        chk["payment_order_id"] = rzp_order_id
        chk["payment_provider"] = "RAZORPAY"
        chk["status"] = "REQUIRES_PAYMENT"
        payment_order = {
            "order_id": rzp_order_id,
            "amount": chk["payable_paise"],
            "currency": "INR",
            "key_id": RAZORPAY_QA_KEY_ID,
            "name": "HealthTribe Store (QA)",
            "description": "Cocoa Plant Protein & Wellness Order",
        }
        chk["payment_order"] = payment_order
        _sync_checkout_payment_to_support_refs(
            user["user_id"], chk, status_override="REQUIRES_PAYMENT"
        )
        _save_all_state(state_store)
        return {
            "payment_required": True,
            "duplicate": False,
            "checkout": chk,
            "payment_order": payment_order,
        }

    @app.post("/api/commerce/checkouts/{checkout_id}/payment-processing")
    async def qa_payment_processing(
        checkout_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        chk = st.get("checkouts", {}).get(checkout_id)
        if not chk:
            raise HTTPException(status_code=404, detail="Checkout session not found")
        body = await request.json()
        chk["payment_status"] = "PAYMENT_PROCESSING"
        chk["payment_ref"] = body.get("razorpay_payment_id")
        _save_all_state(state_store)
        return chk

    @app.post("/api/commerce/checkouts/{checkout_id}/verify-payment")
    async def qa_verify_payment(
        checkout_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        chk = st.get("checkouts", {}).get(checkout_id)
        if not chk:
            raise HTTPException(status_code=404, detail="Checkout session not found")
        body = await request.json()
        existing_order = next((o for o in st.get("orders", []) if o["id"] == chk.get("order_id")), None)
        if existing_order:
            return {
                "verified": True,
                "payment_pending": False,
                "checkout": chk,
                "order": existing_order,
            }

        now = _now_iso()
        order_id = f"ord_{uuid.uuid4().hex[:10]}"
        order_number = f"HT-QA-{len(st.get('orders', [])) + 1001}"
        order_items = [
            {
                "id": f"oi-{idx + 1}",
                "product_id": it.get("product_id"),
                "listing_id": it.get("listing_id"),
                "sku_id": it.get("sku_id"),
                "sku_code": it.get("sku_code"),
                "brand_id": it.get("brand_id"),
                "brand_name": it.get("brand_name"),
                "partner_id": it.get("partner_id"),
                "title": it["product_name"],
                "variant": it["variant_name"],
                "quantity": it["quantity"],
                "unit_price_paise": it["selling_price_paise"],
                "image_url": it.get("primary_media_url"),
                "can_request_return": False,
            }
            for idx, it in enumerate(chk["items"])
        ]
        distinct_partners = sorted(
            {str(it.get("partner_id")) for it in order_items if it.get("partner_id")}
        )
        single_partner = distinct_partners[0] if len(distinct_partners) == 1 else None
        method_label = chk.get("payment_method_label") or "UPI"
        order_obj = {
            "id": order_id,
            "number": order_number,
            "order_number": order_number,
            "status": "CONFIRMED",
            "status_label": "Confirmed",
            "partner_id": single_partner,
            "partner_ids": distinct_partners or ["partner-1"],
            "is_multi_partner": len(distinct_partners) > 1,
            "fulfilment_provider": "SHOPIFY",
            "paid_paise": chk["payable_paise"],
            "payable_paise": chk["payable_paise"],
            "refunded_paise": 0,
            "remaining_refundable_paise": chk["payable_paise"],
            "payment_status": "CAPTURED",
            "refund_status": "NOT_APPLICABLE",
            "refunds": [],
            "gross_savings_paise": chk["gross_savings_paise"],
            "placed_at": now,
            "updated_at": now,
            "payment_provider": "RAZORPAY",
            "payment_ref": body.get("razorpay_payment_id") or f"pay_{uuid.uuid4().hex[:8]}",
            "delivery_address_display": (chk.get("delivery_address_snapshot") or {}).get(
                "formatted_display"
            ),
            "delivery_address_snapshot": chk.get("delivery_address_snapshot"),
            "payment_label": f"Razorpay · {method_label} (QA Simulated)",
            "items": order_items,
            "return_requests": [],
            "timeline": [
                {
                    "code": "PLACED",
                    "title": "Order Placed",
                    "state": "COMPLETED",
                    "at": now,
                    "subtitle": f"Paid ₹{chk['payable_paise'] / 100:.2f} via {method_label} (QA Simulated)",
                },
                {
                    "code": "CONFIRMED",
                    "title": "Order Confirmed",
                    "state": "CURRENT",
                    "at": now,
                    "subtitle": f"Confirmed with {order_items[0]['title'] if order_items else 'HealthTribe'} partner",
                },
                {
                    "code": "SHIPPED",
                    "title": "Shipped",
                    "state": "UPCOMING",
                },
                {
                    "code": "DELIVERED",
                    "title": "Delivered",
                    "state": "UPCOMING",
                },
            ],
            "shipments": [],
        }

        chk["status"] = "CONFIRMED"
        chk["payment_status"] = "CAPTURED"
        chk["order_id"] = order_id
        st.setdefault("orders", []).insert(0, order_obj)
        st["active_checkout_id"] = None

        # Reserve stock once per order_id (idempotent)
        reserved_orders = state_store.setdefault("reserved_order_ids", [])
        if order_id not in reserved_orders:
            _, _, _, l_lookup = _active_catalog()
            stock_ov = state_store.setdefault("stock_overrides", {})
            for it in chk["items"]:
                pair = l_lookup.get(it["listing_id"])
                if pair:
                    sku = pair[1]
                    curr_stock = int(stock_ov.get(sku["sku_id"], sku["available_stock"]))
                    stock_ov[sku["sku_id"]] = max(0, curr_stock - int(it["quantity"]))
            reserved_orders.append(order_id)

        # Deduct redeemed gold coins & credit earned rewards idempotently once per order_id
        st["gold_balance"] = max(0, int(st.get("gold_balance", 250)) - int(chk.get("gc_redeemed", 0)))
        rewarded_orders = state_store.setdefault("rewarded_order_ids", [])
        if order_id not in rewarded_orders:
            est = chk.get("estimated_rewards") or {}
            earned_gold = int(est.get("gold_coins", 0))
            earned_silver = int(est.get("silver_coins", 0))
            st["gold_balance"] = int(st.get("gold_balance", 250)) + earned_gold
            st["silver_balance"] = int(st.get("silver_balance", 5000)) + earned_silver
            rewarded_orders.append(order_id)

        st["cart"] = []
        st["coupon_code"] = None
        _sync_wallet_to_support_refs(user["user_id"], st)
        _sync_order_to_support_refs(user["user_id"], order_obj)
        _save_all_state(state_store)
        return {
            "verified": True,
            "payment_pending": False,
            "checkout": chk,
            "order": order_obj,
        }

    @app.post("/api/commerce/checkouts/{checkout_id}/payment-failed")
    async def qa_payment_failed(
        checkout_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        chk = st.get("checkouts", {}).get(checkout_id)
        if not chk:
            raise HTTPException(status_code=404, detail="Checkout session not found")
        body = await request.json()
        cancelled = bool(body.get("cancelled"))
        chk["status"] = "REQUIRES_PAYMENT"
        chk["payment_status"] = "CANCELLED" if cancelled else "FAILED"
        chk["payment_failure_reason"] = str(
            body.get("reason") or ("Payment cancelled by user" if cancelled else "Simulated payment failure")
        )
        _sync_checkout_payment_to_support_refs(
            user["user_id"], chk, status_override=chk["payment_status"]
        )
        _save_all_state(state_store)
        return {
            "recovered": False,
            "payment_pending": False,
            "checkout": chk,
            "order": None,
        }

    @app.post("/api/commerce/checkouts/{checkout_id}/recover-payment")
    async def qa_recover_payment(
        checkout_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        chk = st.get("checkouts", {}).get(checkout_id)
        if not chk:
            raise HTTPException(status_code=404, detail="Checkout session not found")
        return {
            "recovered": chk.get("status") == "CONFIRMED",
            "payment_pending": chk.get("payment_status") == "PAYMENT_PROCESSING",
            "checkout": chk,
            "order": next((o for o in st.get("orders", []) if o["id"] == chk.get("order_id")), None),
        }

    @app.get("/api/commerce/orders")
    async def qa_list_orders(
        limit: int = 20,
        offset: int = 0,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        orders = st.get("orders", [])
        sliced = orders[offset : offset + limit]
        return {"items": sliced, "total": len(orders)}

    @app.get("/api/commerce/orders/{order_id}")
    async def qa_get_order(
        order_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        order = next((o for o in st.get("orders", []) if o["id"] == order_id), None)
        if not order:
            raise HTTPException(status_code=404, detail="Order not found")
        return order

    @app.get("/api/commerce/orders/{order_id}/return-options")
    async def qa_return_options(
        order_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        order = next((o for o in st.get("orders", []) if o["id"] == order_id), None)
        if not order:
            raise HTTPException(status_code=404, detail="Order not found")
        if order.get("status") not in {"DELIVERED", "PARTIALLY_DELIVERED"}:
            return {"items": []}
        return {
            "items": [
                {
                    "order_item_id": it["id"],
                    "title": it["title"],
                    "variant": it["variant"],
                    "eligible_quantity": it["quantity"],
                    "reasons": [
                        "Damaged packaging / seal",
                        "Wrong item or flavour",
                        "Quality concern",
                    ],
                }
                for it in order.get("items", [])
            ]
        }

    @app.post("/api/commerce/orders/{order_id}/returns")
    async def qa_create_return(
        order_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        st = _get_user_state(user)
        order = next((o for o in st.get("orders", []) if o["id"] == order_id), None)
        if not order:
            raise HTTPException(status_code=404, detail="Order not found")
        if order.get("status") not in {"DELIVERED", "PARTIALLY_DELIVERED"}:
            raise HTTPException(status_code=400, detail="Returns are available after delivery")
        body = await request.json()
        now = _now_iso()
        req_id = f"ret_{uuid.uuid4().hex[:10]}"
        receipt = {
            "id": req_id,
            "order_id": order_id,
            "status": "REQUESTED",
            "status_label": "Return Requested",
            "reason": str(body.get("reason") or "Customer return request"),
            "order_item_id": body.get("order_item_id"),
            "created_at": now,
        }
        order.setdefault("return_requests", []).append(receipt)
        order["updated_at"] = now
        _sync_order_to_support_refs(user["user_id"], order)
        _save_all_state(state_store)
        return receipt

    def _require_qa_admin(
        authorization: Optional[str],
        *,
        allowed_roles: Optional[frozenset[str]] = None,
    ) -> tuple[str, frozenset[str]]:
        if not authorization or not authorization.startswith("Bearer "):
            raise HTTPException(status_code=401, detail="Admin authentication required")
        token = authorization.replace("Bearer ", "", 1).strip()
        info = QA_ADMIN_TOKEN_ROLES.get(token)
        if info is not None:
            role, partner_ids = info
            if allowed_roles is not None and role not in allowed_roles:
                raise HTTPException(
                    status_code=403,
                    detail=f"Role {role} is not permitted to perform this QA commerce operation",
                )
            return role, partner_ids
        try:
            u = resolve_qa_user(authorization)
        except HTTPException:
            raise HTTPException(status_code=401, detail="Invalid token")
        sr = u.get("support_role") if isinstance(u, dict) else None
        sr_val = getattr(sr, "value", str(sr or "")).strip()
        if sr_val and sr_val != "CUSTOMER":
            p_ids = frozenset(str(x) for x in (u.get("partner_ids") or ()) if str(x))
            if allowed_roles is not None and sr_val not in allowed_roles:
                raise HTTPException(
                    status_code=403,
                    detail=f"Role {sr_val} is not permitted to perform this QA commerce operation",
                )
            return sr_val, p_ids
        raise HTTPException(status_code=403, detail="Admin/Partner role required")

    @app.get("/api/commerce/admin/brands")
    async def qa_admin_brands(authorization: Optional[str] = Header(default=None)):
        role, partner_ids = _require_qa_admin(authorization)
        from seed_forme_demo import load_forme_demo

        forme = load_forme_demo()
        brands = [
            {
                "id": "brand-healthtribe",
                "brand_code": "HEALTHTRIBE_QA",
                "brand_name": "HealthTribe Nutrition",
                "partner_id": "partner-1",
                "environment": "LOCAL_QA",
            }
        ]
        if forme and isinstance(forme.get("brand"), dict):
            brands.append(forme["brand"])
        if role == "PARTNER_ADMIN":
            brands = [b for b in brands if b.get("partner_id") in partner_ids]
        return {"items": brands}

    @app.get("/api/commerce/admin/products")
    async def qa_admin_products(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        role, partner_ids = _require_qa_admin(authorization)
        catalog, _, _, _ = _active_catalog()
        if role == "PARTNER_ADMIN":
            catalog = [p for p in catalog if p.get("partner_id") in partner_ids]
        base = _base_url(request)
        return {
            "items": [
                {
                    "id": p["id"],
                    "product_code": p.get("product_code", p["id"]),
                    "name": p["name"],
                    "brand_id": p.get("brand_id"),
                    "brand_name": p["brand_name"],
                    "partner_id": p.get("partner_id"),
                    "category_code": p.get("category_code"),
                    "category_name": p.get("category_name"),
                    "subcategory": p.get("subcategory"),
                    "primary_image_url": f"{base}{p['media'][0]}",
                    "skus": p["skus"],
                }
                for p in catalog
            ]
        }

    @app.patch("/api/commerce/admin/products/{product_id}")
    async def qa_admin_update_product_inventory(
        product_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        role, partner_ids = _require_qa_admin(
            authorization,
            allowed_roles=frozenset({"OPERATIONS_ADMIN", "SUPER_ADMIN", "PARTNER_ADMIN"}),
        )
        from seed_forme_demo import get_demo_fixture_path, load_forme_demo

        forme = load_forme_demo()
        if not forme:
            raise HTTPException(status_code=404, detail="Demo catalog not seeded")
        body = await request.json()
        prod = next((p for p in forme.get("products", []) if p["id"] == product_id), None)
        if not prod:
            raise HTTPException(status_code=404, detail="Demo product not found")
        prod_partner = str((forme.get("brand") or {}).get("partner_id") or "partner-forme")
        if role == "PARTNER_ADMIN" and prod_partner not in partner_ids:
            raise HTTPException(status_code=403, detail="Product outside caller partner scope")
        sku = prod["skus"][0]
        if "available_stock" in body and body["available_stock"] is not None:
            sku["available_stock"] = max(0, int(body["available_stock"]))
        if "selling_price_paise" in body and body["selling_price_paise"] is not None:
            sku["selling_price_paise"] = max(100, int(body["selling_price_paise"]))
        demo_path = get_demo_fixture_path()
        tmp = demo_path.with_suffix(".tmp")
        tmp.write_text(json.dumps(forme, indent=2), encoding="utf-8")
        os.replace(tmp, demo_path)
        return {"updated": True, "product": prod}

    @app.get("/api/commerce/admin/campaigns")
    async def qa_admin_campaigns(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        _require_qa_admin(authorization)
        from seed_forme_demo import load_forme_demo

        forme = load_forme_demo()
        base = _base_url(request)
        items = []
        if forme:
            for c in forme.get("campaigns", []):
                items.append({**c, "banner_url": f"{base}{c['banner_path']}"})
        return {"items": items}

    def _apply_order_transition(
        uid: str,
        user_state: dict[str, Any],
        order_obj: dict[str, Any],
        target_status: str,
        *,
        carrier: str = "BlueDart QA Express",
        tracking_number: Optional[str] = None,
        partial_item_count: Optional[int] = None,
    ) -> dict[str, Any]:
        now = _now_iso()
        norm = target_status.strip().upper()
        trk = tracking_number or f"HT-SHP-{order_obj['id'][-6:].upper()}"
        status_labels = {
            "CONFIRMED": "Confirmed",
            "PACKED": "Packed",
            "PARTIALLY_SHIPPED": "Partially Shipped",
            "SHIPPED": "Shipped",
            "OUT_FOR_DELIVERY": "Out for Delivery",
            "DELIVERED": "Delivered",
            "CANCELLED": "Cancelled",
            "REFUNDED": "Refunded",
        }
        order_obj["status"] = norm
        order_obj["status_label"] = status_labels.get(norm, norm.title())
        order_obj["updated_at"] = now

        if norm in {"PARTIALLY_SHIPPED", "SHIPPED", "OUT_FOR_DELIVERY", "DELIVERED"}:
            order_items = order_obj.get("items") or []
            ship_qty_label = (
                f"{partial_item_count} of {len(order_items)} item(s)"
                if partial_item_count and partial_item_count < len(order_items)
                else f"{len(order_items)} item(s)"
            )
            step_state_ship = "COMPLETED" if norm == "DELIVERED" else "CURRENT"
            step_state_del = "COMPLETED" if norm == "DELIVERED" else "UPCOMING"
            ship_timeline = [
                {"code": "CONFIRMED", "title": "Confirmed", "state": "COMPLETED", "at": order_obj["placed_at"]},
                {"code": norm, "title": status_labels.get(norm, norm), "state": step_state_ship, "at": now},
                {"code": "DELIVERED", "title": "Delivered", "state": step_state_del, "at": now if norm == "DELIVERED" else None},
            ]
            order_obj["shipments"] = [
                {
                    "id": f"shp-{order_obj['id']}",
                    "label": "Shipment 1 (Partial)" if norm == "PARTIALLY_SHIPPED" else "Package 1",
                    "item_summary": ship_qty_label,
                    "carrier": carrier,
                    "tracking_number": trk,
                    "timeline": ship_timeline,
                }
            ]
            if norm == "PARTIALLY_SHIPPED" and len(order_items) > 1:
                order_obj["shipments"].append(
                    {
                        "id": f"shp-{order_obj['id']}-2",
                        "label": "Package 2 (Pending fulfilment)",
                        "item_summary": f"{len(order_items) - 1} item(s)",
                        "carrier": "Partner Warehouse",
                        "tracking_number": f"{trk}-P2",
                        "timeline": [
                            {"code": "CONFIRMED", "title": "Preparing second parcel", "state": "CURRENT", "at": now},
                        ],
                    }
                )

        if norm == "DELIVERED":
            for it in order_obj.get("items") or []:
                it["can_request_return"] = True

        if norm == "CANCELLED":
            reserved_orders = state_store.setdefault("reserved_order_ids", [])
            if order_obj["id"] in reserved_orders:
                stock_ov = state_store.setdefault("stock_overrides", {})
                _, _, _, l_lookup = _active_catalog()
                for it in order_obj.get("items") or []:
                    pair = l_lookup.get(it.get("listing_id"))
                    if pair:
                        sku = pair[1]
                        curr_stock = int(stock_ov.get(sku["sku_id"], sku["available_stock"]))
                        stock_ov[sku["sku_id"]] = curr_stock + int(it.get("quantity", 1))
                reserved_orders.remove(order_obj["id"])

        order_obj["timeline"] = [
            {"code": "PLACED", "title": "Order Placed", "state": "COMPLETED", "at": order_obj["placed_at"]},
            {"code": "CONFIRMED", "title": "Confirmed", "state": "COMPLETED", "at": order_obj["placed_at"]},
            {
                "code": norm if norm in {"PARTIALLY_SHIPPED", "SHIPPED", "OUT_FOR_DELIVERY"} else "SHIPPED",
                "title": "Partially Shipped" if norm == "PARTIALLY_SHIPPED" else ("Out for Delivery" if norm == "OUT_FOR_DELIVERY" else "Shipped"),
                "state": "COMPLETED" if norm == "DELIVERED" else ("CURRENT" if norm in {"PARTIALLY_SHIPPED", "SHIPPED", "OUT_FOR_DELIVERY"} else "UPCOMING"),
                "at": now if norm in {"PARTIALLY_SHIPPED", "SHIPPED", "OUT_FOR_DELIVERY", "DELIVERED"} else None,
            },
            {
                "code": "DELIVERED",
                "title": "Delivered",
                "state": "COMPLETED" if norm == "DELIVERED" else "UPCOMING",
                "at": now if norm == "DELIVERED" else None,
            },
        ]

        _sync_wallet_to_support_refs(uid, user_state)
        _sync_order_to_support_refs(uid, order_obj)
        _save_all_state(state_store)
        return order_obj

    @app.post("/api/commerce/admin/orders/{order_id}/simulate-fulfilment")
    async def qa_admin_simulate_fulfilment(
        order_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        role, partner_ids = _require_qa_admin(
            authorization,
            allowed_roles=frozenset({"OPERATIONS_ADMIN", "SUPER_ADMIN", "PARTNER_ADMIN"}),
        )
        body = await request.json()
        target_status = str(body.get("status") or "SHIPPED").strip().upper()
        carrier = str(body.get("carrier") or "BlueDart QA Express").strip()
        tracking_number = body.get("tracking_number")
        partial_count = body.get("partial_item_count")
        for uid, ustate in (state_store.get("users") or {}).items():
            ord_obj = next((o for o in ustate.get("orders", []) if o["id"] == order_id), None)
            if ord_obj is not None:
                if role == "PARTNER_ADMIN":
                    ord_partners = {
                        str(it.get("partner_id"))
                        for it in (ord_obj.get("items") or [])
                        if it.get("partner_id")
                    }
                    if ord_obj.get("partner_id"):
                        ord_partners.add(str(ord_obj["partner_id"]))
                    if not ord_partners or not ord_partners.issubset(partner_ids):
                        raise HTTPException(
                            status_code=403,
                            detail="Order belongs to another partner and cannot be modified by this partner role",
                        )
                updated = _apply_order_transition(
                    uid,
                    ustate,
                    ord_obj,
                    target_status,
                    carrier=carrier,
                    tracking_number=tracking_number,
                    partial_item_count=int(partial_count) if partial_count is not None else None,
                )
                return {"simulated": True, "order": updated}
        raise HTTPException(status_code=404, detail="Order not found")

    @app.post("/api/commerce/webhooks/shopify")
    async def qa_shopify_webhook(request: Request):
        raw_body = await request.body()
        sig_header = (request.headers.get("x-shopify-hmac-sha256") or "").strip()
        expected_hmac = hmac.new(
            SHOPIFY_QA_WEBHOOK_SECRET.encode("utf-8"),
            raw_body,
            hashlib.sha256,
        ).hexdigest()
        if not sig_header or not hmac.compare_digest(sig_header, expected_hmac):
            raise HTTPException(status_code=401, detail="Invalid Shopify HMAC signature")

        payload = json.loads(raw_body.decode("utf-8"))
        event_id = (
            request.headers.get("x-shopify-webhook-id")
            or str(payload.get("event_id") or "")
        ).strip()
        if not event_id:
            raise HTTPException(status_code=400, detail="Missing webhook event_id")

        processed = state_store.setdefault("processed_webhook_ids", [])
        if event_id in processed:
            return {"accepted": True, "duplicate": True, "event_id": event_id}

        order_id = str(payload.get("order_id") or "").strip()
        shipment_status = str(payload.get("shipment_status") or "SHIPPED").strip().upper()
        partial_count = payload.get("partial_item_count")
        carrier = str(payload.get("carrier") or "Shopify Fulfilment QA").strip()
        tracking_number = payload.get("tracking_number")

        found = None
        for uid, ustate in (state_store.get("users") or {}).items():
            ord_obj = next((o for o in ustate.get("orders", []) if o["id"] == order_id), None)
            if ord_obj is not None:
                found = _apply_order_transition(
                    uid,
                    ustate,
                    ord_obj,
                    shipment_status,
                    carrier=carrier,
                    tracking_number=tracking_number,
                    partial_item_count=int(partial_count) if partial_count is not None else None,
                )
                break
        if found is None:
            raise HTTPException(status_code=404, detail="Target order not found for webhook")

        processed.append(event_id)
        _save_all_state(state_store)
        return {"accepted": True, "duplicate": False, "event_id": event_id, "order": found}

    _hydrate_persisted_state_to_support()
