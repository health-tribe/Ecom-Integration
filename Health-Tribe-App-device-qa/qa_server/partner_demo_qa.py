"""Isolated development-only Partner Demo QA routes & coherent fixture seeder.

Provides end-to-end synthetic data and simulated API responses for the physical
iPhone Partner Demo without touching interactive founder QA files, live AWS,
Shopify, Razorpay, notifications, or live Gemini credentials.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
from typing import Any, Callable, Dict, List, Optional
import uuid

from fastapi import FastAPI, Header, HTTPException, Request

for _env_key in ("HT_ENV", "APP_ENV", "FLAVOR", "ENVIRONMENT"):
    _val = (os.environ.get(_env_key) or "").strip().lower()
    if _val in {"prod", "production", "staging", "stage"}:
        raise RuntimeError(
            f"Refusing to load partner_demo_qa in {_env_key}={_val!r}"
        )

PARTNER_DEMO_USER_ID = "cust-partner-demo-1"
PARTNER_DEMO_MOBILE = "+919999999998"
PARTNER_DEMO_TOKEN = "partner-demo-token-1"

_FOOD_CATALOG: List[Dict[str, Any]] = [
    {
        "id": "food-masala-oats",
        "name": "Masala Oats Bowl",
        "calories": 240,
        "protein": 8.5,
        "carbs": 38.0,
        "fat": 5.5,
        "fiber": 6.2,
        "quantity": 1,
        "unit": "bowl",
        "serving_description": "1 bowl (220g)",
        "icon": "oatmeal",
        "source": "qa_local_demo_simulator",
    },
    {
        "id": "food-boiled-eggs",
        "name": "Boiled Eggs",
        "calories": 156,
        "protein": 12.6,
        "carbs": 1.2,
        "fat": 10.6,
        "fiber": 0.0,
        "quantity": 2,
        "unit": "eggs",
        "serving_description": "2 large eggs",
        "icon": "egg",
        "source": "qa_local_demo_simulator",
    },
    {
        "id": "food-paneer-bowl",
        "name": "Grilled Paneer Quinoa Bowl",
        "calories": 485,
        "protein": 28.0,
        "carbs": 42.0,
        "fat": 21.0,
        "fiber": 7.5,
        "quantity": 1,
        "unit": "bowl",
        "serving_description": "1 bowl (340g)",
        "icon": "salad",
        "source": "qa_local_demo_simulator",
    },
    {
        "id": "food-forme-bcaa",
        "name": "FORME Nutrition BCAA – Citrus Lime",
        "calories": 25,
        "protein": 5.0,
        "carbs": 1.0,
        "fat": 0.0,
        "fiber": 0.0,
        "quantity": 1,
        "unit": "scoop",
        "serving_description": "1 scoop (10g) in 300ml water",
        "icon": "drink",
        "source": "qa_local_demo_simulator",
    },
    {
        "id": "food-forme-bar",
        "name": "FORME Protein Bar – Dark Chocolate Crunch",
        "calories": 210,
        "protein": 20.0,
        "carbs": 18.0,
        "fat": 6.5,
        "fiber": 5.0,
        "quantity": 1,
        "unit": "bar",
        "serving_description": "1 bar (60g)",
        "icon": "snack",
        "source": "qa_local_demo_simulator",
    },
    {
        "id": "food-dal-khichdi",
        "name": "Moong Dal Khichdi & Curd",
        "calories": 390,
        "protein": 15.0,
        "carbs": 58.0,
        "fat": 9.0,
        "fiber": 8.0,
        "quantity": 1,
        "unit": "plate",
        "serving_description": "1 medium bowl + 100g curd",
        "icon": "rice",
        "source": "qa_local_demo_simulator",
    },
    {
        "id": "food-filter-coffee",
        "name": "Filter Coffee (Low Sugar)",
        "calories": 55,
        "protein": 2.0,
        "carbs": 5.5,
        "fat": 2.5,
        "fiber": 0.0,
        "quantity": 1,
        "unit": "cup",
        "serving_description": "1 cup (150ml)",
        "icon": "coffee",
        "source": "qa_local_demo_simulator",
    },
]


def _ist_today() -> datetime:
    ist = timezone(timedelta(hours=5, minutes=30))
    return datetime.now(ist)


def _date_str(offset_days: int = 0) -> str:
    return (_ist_today() + timedelta(days=offset_days)).strftime("%Y-%m-%d")


def _iso_offset(days: int = 0, hours: int = 0) -> str:
    return (datetime.now(timezone.utc) + timedelta(days=days, hours=hours)).isoformat().replace(
        "+00:00", "Z"
    )


def _sum_items(items: List[Dict[str, Any]]) -> Dict[str, Any]:
    return {
        "name": "Total",
        "calories": round(sum(float(i.get("calories", 0)) for i in items), 1),
        "protein": round(sum(float(i.get("protein", 0)) for i in items), 1),
        "carbs": round(sum(float(i.get("carbs", 0)) for i in items), 1),
        "fat": round(sum(float(i.get("fat", 0)) for i in items), 1),
        "fiber": round(sum(float(i.get("fiber", 0)) for i in items), 1),
    }


def _default_ext_state() -> Dict[str, Any]:
    today = _date_str(0)
    yesterday = _date_str(-1)
    two_days = _date_str(-2)
    three_days = _date_str(-3)
    four_days = _date_str(-4)
    five_days = _date_str(-5)
    six_days = _date_str(-6)

    def _entry(eid: str, item: Dict[str, Any], source: str = "manual") -> Dict[str, Any]:
        return {
            "id": eid,
            "name": item["name"],
            "calories": item["calories"],
            "protein": item["protein"],
            "carbs": item["carbs"],
            "fat": item["fat"],
            "fiber": item["fiber"],
            "quantity": item.get("quantity", 1),
            "unit": item.get("unit", "serving"),
            "serving_description": item.get("serving_description"),
            "icon": item.get("icon", ""),
            "source": source,
        }

    seeded_diary = {
        today: {
            "breakfast": [
                _entry("de-t-1", _FOOD_CATALOG[0], "ai_scan"),
                _entry("de-t-2", _FOOD_CATALOG[1], "voice_yap"),
                _entry("de-t-3", _FOOD_CATALOG[6], "saved_meal"),
            ],
            "lunch": [
                _entry("de-t-4", _FOOD_CATALOG[2], "ai_scan"),
            ],
            "dinner": [],
            "snacks": [
                _entry("de-t-5", _FOOD_CATALOG[4], "saved_meal"),
            ],
        },
        yesterday: {
            "breakfast": [_entry("de-1-1", _FOOD_CATALOG[0]), _entry("de-1-2", _FOOD_CATALOG[6])],
            "lunch": [_entry("de-1-3", _FOOD_CATALOG[2])],
            "dinner": [_entry("de-1-4", _FOOD_CATALOG[5])],
            "snacks": [_entry("de-1-5", _FOOD_CATALOG[3])],
        },
        two_days: {
            "breakfast": [_entry("de-2-1", _FOOD_CATALOG[1]), _entry("de-2-2", _FOOD_CATALOG[6])],
            "lunch": [_entry("de-2-3", _FOOD_CATALOG[2])],
            "dinner": [_entry("de-2-4", _FOOD_CATALOG[5])],
            "snacks": [_entry("de-2-5", _FOOD_CATALOG[4])],
        },
        three_days: {
            "breakfast": [_entry("de-3-1", _FOOD_CATALOG[0]), _entry("de-3-2", _FOOD_CATALOG[6])],
            "lunch": [_entry("de-3-3", _FOOD_CATALOG[2])],
            "dinner": [_entry("de-3-4", _FOOD_CATALOG[5])],
            "snacks": [],
        },
        four_days: {
            "breakfast": [_entry("de-4-1", _FOOD_CATALOG[1]), _entry("de-4-2", _FOOD_CATALOG[6])],
            "lunch": [_entry("de-4-3", _FOOD_CATALOG[2])],
            "dinner": [_entry("de-4-4", _FOOD_CATALOG[5])],
            "snacks": [_entry("de-4-5", _FOOD_CATALOG[4])],
        },
        five_days: {
            "breakfast": [_entry("de-5-1", _FOOD_CATALOG[0])],
            "lunch": [_entry("de-5-2", _FOOD_CATALOG[2])],
            "dinner": [_entry("de-5-3", _FOOD_CATALOG[5])],
            "snacks": [_entry("de-5-4", _FOOD_CATALOG[3])],
        },
        six_days: {
            "breakfast": [_entry("de-6-1", _FOOD_CATALOG[0]), _entry("de-6-2", _FOOD_CATALOG[6])],
            "lunch": [_entry("de-6-3", _FOOD_CATALOG[2])],
            "dinner": [_entry("de-6-4", _FOOD_CATALOG[5])],
            "snacks": [],
        },
    }

    wallet_transactions = [
        {
            "id": "wtx-demo-1",
            "description": "Purchase reward — FORME Nutrition BCAA (Order HT-DEMO-1001)",
            "transaction_type": "EARN",
            "coin_denomination": "GOLD",
            "denomination_amount": 20,
            "amount_silver": 20000,
            "flow": "IN",
            "created_at": _iso_offset(days=-5),
        },
        {
            "id": "wtx-demo-2",
            "description": "Silver Club milestone — 5-day consistent meal streak",
            "transaction_type": "STREAK_BONUS",
            "coin_denomination": "SILVER",
            "denomination_amount": 500,
            "amount_silver": 500,
            "flow": "IN",
            "created_at": _iso_offset(days=-2),
        },
        {
            "id": "wtx-demo-3",
            "description": "Redeemed Gold Coins on FORME BCAA order checkout",
            "transaction_type": "REDEEM",
            "coin_denomination": "GOLD",
            "denomination_amount": -50,
            "amount_silver": -50000,
            "flow": "OUT",
            "created_at": _iso_offset(days=-5, hours=1),
        },
        {
            "id": "wtx-demo-4",
            "description": "Welcome bonus — Partner Demo Wallet (1 Gold = 1,000 Silver = INR 1)",
            "transaction_type": "EARN",
            "coin_denomination": "GOLD",
            "denomination_amount": 155,
            "amount_silver": 155000,
            "flow": "IN",
            "created_at": _iso_offset(days=-10),
        },
    ]

    return {
        "goals_by_user": {
            PARTNER_DEMO_USER_ID: {
                "daily_calories": 2100,
                "daily_protein": 130,
                "daily_carbs": 210,
                "daily_fat": 65,
                "daily_fiber": 32,
            }
        },
        "diary_by_user": {
            PARTNER_DEMO_USER_ID: seeded_diary,
        },
        "meals_by_user": {PARTNER_DEMO_USER_ID: {}},
        "inferences": {},
        "chats_by_user": {
            PARTNER_DEMO_USER_ID: {
                "conv-demo-1": {
                    "conversation_id": "conv-demo-1",
                    "title": "High-protein lunch & oats tracking",
                    "updated_at": _iso_offset(hours=-3),
                    "messages": [
                        {
                            "role": "user",
                            "content": "Log 1 bowl masala oats and 2 boiled eggs for breakfast",
                            "created_at": _iso_offset(hours=-4),
                        },
                        {
                            "role": "assistant",
                            "content": "Tracked Masala Oats Bowl (240 kcal) and 2 Boiled Eggs (156 kcal) — 396 kcal total with 21.1g protein via YAP Local Demo Simulator.",
                            "created_at": _iso_offset(hours=-4),
                        },
                    ],
                }
            }
        },
        "enrollments_by_user": {
            PARTNER_DEMO_USER_ID: {
                "chg-qa-steps-1": {
                    "enrollment_id": "enr-demo-steps-1",
                    "challenge_id": "chg-qa-steps-1",
                    "status": "ONGOING",
                    "enrollment_status": "ACTIVE",
                    "joined_at": _iso_offset(days=-5),
                    "current_day": 6,
                    "completed_days": 5,
                    "current_streak": 5,
                    "longest_streak": 5,
                    "progress_percentage": 36,
                },
                "chg-qa-nutrition-1": {
                    "enrollment_id": "enr-demo-nutr-1",
                    "challenge_id": "chg-qa-nutrition-1",
                    "status": "ONGOING",
                    "enrollment_status": "ACTIVE",
                    "joined_at": _iso_offset(days=-3),
                    "current_day": 4,
                    "completed_days": 3,
                    "current_streak": 3,
                    "longest_streak": 3,
                    "progress_percentage": 43,
                },
            }
        },
        "wallet_tx_by_user": {PARTNER_DEMO_USER_ID: wallet_transactions},
        "gamification_by_user": {
            PARTNER_DEMO_USER_ID: {
                "available_balance": 740,
                "lifetime_points": 740,
                "active_streak_days": 5,
                "transactions": [
                    {
                        "id": "gp-1",
                        "title": "Logged Breakfast with KliK",
                        "points": 50,
                        "activity_type": "challenge",
                        "created_at": _iso_offset(hours=-2),
                        "status": "confirmed",
                    },
                    {
                        "id": "gp-2",
                        "title": "5-Day Meal Streak Bonus",
                        "points": 150,
                        "activity_type": "streak",
                        "created_at": _iso_offset(days=-1),
                        "status": "confirmed",
                    },
                ],
                "idempotency_keys": [],
            }
        },
    }


def _load_ext_state(path: Path) -> Dict[str, Any]:
    if not path.exists():
        data = _default_ext_state()
        _save_ext_state(path, data)
        return data
    return json.loads(path.read_text(encoding="utf-8"))


def _save_ext_state(path: Path, data: Dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
    os.replace(tmp, path)


def _parse_voice_items(text: str) -> List[Dict[str, Any]]:
    clean = (text or "").strip().lower()
    matched: List[Dict[str, Any]] = []
    mult = 1.0
    m = re.search(r"\b(\d+(?:\.\d+)?)\b", clean)
    if m and ("double" in clean or "half" in clean or "egg" in clean or "bowl" in clean or "bar" in clean):
        try:
            mult = max(0.5, min(5.0, float(m.group(1))))
        except ValueError:
            mult = 1.0
    if "half" in clean:
        mult = 0.5

    keyword_map = [
        ("oats", _FOOD_CATALOG[0]),
        ("oatmeal", _FOOD_CATALOG[0]),
        ("egg", _FOOD_CATALOG[1]),
        ("paneer", _FOOD_CATALOG[2]),
        ("quinoa", _FOOD_CATALOG[2]),
        ("bcaa", _FOOD_CATALOG[3]),
        ("protein bar", _FOOD_CATALOG[4]),
        ("bar", _FOOD_CATALOG[4]),
        ("khichdi", _FOOD_CATALOG[5]),
        ("dal", _FOOD_CATALOG[5]),
        ("coffee", _FOOD_CATALOG[6]),
    ]
    seen_ids = set()
    for kw, base in keyword_map:
        if kw in clean and base["id"] not in seen_ids:
            seen_ids.add(base["id"])
            item = dict(base)
            # Boiled eggs catalog base is already 2 eggs
            factor = (mult / 2.0) if (base["id"] == "food-boiled-eggs" and m) else (mult if m or "half" in clean else 1.0)
            for k in ("calories", "protein", "carbs", "fat", "fiber"):
                item[k] = round(float(base[k]) * factor, 1)
            item["quantity"] = round(float(base.get("quantity", 1)) * factor, 1)
            item["serving_description"] = f"{item['quantity']} {item.get('unit', 'serving')} (YAP QA simulated)"
            matched.append(item)

    if not matched:
        # Sensible balanced meal fallback clearly marked as local simulator
        item = dict(_FOOD_CATALOG[2])
        item["name"] = (text.strip()[:48] or "Healthy Demo Bowl")
        item["serving_description"] = "1 serving (YAP QA local simulator)"
        matched.append(item)
    return matched


def seed_partner_demo_commerce_state(
    commerce_state_path: Path,
) -> Dict[str, Any]:
    """Idempotently seed Partner Demo user's Commerce orders/cart BEFORE _build_qa_app()."""
    commerce_state_path.parent.mkdir(parents=True, exist_ok=True)
    if commerce_state_path.exists():
        c_state = json.loads(commerce_state_path.read_text(encoding="utf-8"))
    else:
        c_state = {
            "users": {},
            "stock_overrides": {},
            "processed_webhook_ids": [],
            "rewarded_order_ids": [],
            "reserved_order_ids": [],
            "refunded_order_ids": [],
            "refund_commands": {},
        }

    users = c_state.setdefault("users", {})
    if PARTNER_DEMO_USER_ID not in users:
        addr_id = f"addr-default-{PARTNER_DEMO_USER_ID}"
        default_addr = {
            "id": addr_id,
            "full_name": "Aarav Mehta (Partner Demo)",
            "mobile": "9999999998",
            "house": "18, Indiranagar Stage 2",
            "street": "12th Main Road",
            "landmark": "Near CMH Park",
            "pin_code": "560038",
            "locality": "Indiranagar",
            "city": "Bengaluru",
            "state": "Karnataka",
            "type": "HOME",
            "is_default": True,
            "formatted_display": "18, Indiranagar Stage 2, 12th Main Road, Bengaluru - 560038",
        }
        orders = [
            {
                "id": "ord-partner-demo-1003",
                "number": "HT-DEMO-1003",
                "order_number": "HT-DEMO-1003",
                "status": "CONFIRMED",
                "status_label": "Confirmed",
                "partner_id": "partner-hydrapeak",
                "partner_ids": ["partner-hydrapeak"],
                "is_multi_partner": False,
                "fulfilment_provider": "SHOPIFY",
                "paid_paise": 69900,
                "payable_paise": 69900,
                "refunded_paise": 0,
                "remaining_refundable_paise": 69900,
                "payment_status": "CAPTURED",
                "refund_status": "NOT_APPLICABLE",
                "refunds": [],
                "gross_savings_paise": 10000,
                "placed_at": _iso_offset(hours=-2),
                "updated_at": _iso_offset(hours=-1),
                "payment_provider": "RAZORPAY",
                "payment_ref": "pay_demo_1003",
                "delivery_address_display": default_addr["formatted_display"],
                "delivery_address_snapshot": default_addr,
                "payment_label": "Razorpay · UPI (QA Simulated)",
                "items": [
                    {
                        "id": "oi-demo-1003-1",
                        "product_id": "PROD-HYDRAPEAK",
                        "listing_id": "LIST-HYDRAPEAK-EL",
                        "sku_id": "SKU-HYDRA-EL",
                        "sku_code": "SKU-HYDRA-EL",
                        "brand_id": "BRAND_HYDRAPEAK",
                        "brand_name": "HydraPeak",
                        "partner_id": "partner-hydrapeak",
                        "title": "HydraPeak Electrolyte Formula (Citrus)",
                        "variant": "Tub · 300g",
                        "quantity": 1,
                        "unit_price_paise": 69900,
                        "image_url": "/qa-media/hydrapeak-electrolytes.jpg",
                        "can_request_return": False,
                    }
                ],
                "return_requests": [],
                "timeline": [
                    {"code": "PLACED", "title": "Order Placed", "state": "COMPLETED", "at": _iso_offset(hours=-2)},
                    {"code": "CONFIRMED", "title": "Order Confirmed", "state": "CURRENT", "at": _iso_offset(hours=-1)},
                    {"code": "SHIPPED", "title": "Shipped", "state": "UPCOMING"},
                    {"code": "DELIVERED", "title": "Delivered", "state": "UPCOMING"},
                ],
                "shipments": [],
            },
            {
                "id": "ord-partner-demo-1002",
                "number": "HT-DEMO-1002",
                "order_number": "HT-DEMO-1002",
                "status": "OUT_FOR_DELIVERY",
                "status_label": "Out for Delivery",
                "partner_id": "partner-forme",
                "partner_ids": ["partner-forme"],
                "is_multi_partner": False,
                "fulfilment_provider": "SHOPIFY",
                "paid_paise": 23800,
                "payable_paise": 23800,
                "refunded_paise": 0,
                "remaining_refundable_paise": 23800,
                "payment_status": "CAPTURED",
                "refund_status": "NOT_APPLICABLE",
                "refunds": [],
                "gross_savings_paise": 6000,
                "placed_at": _iso_offset(days=-2),
                "updated_at": _iso_offset(hours=-3),
                "payment_provider": "RAZORPAY",
                "payment_ref": "pay_demo_1002",
                "delivery_address_display": default_addr["formatted_display"],
                "delivery_address_snapshot": default_addr,
                "payment_label": "Razorpay · UPI (QA Simulated)",
                "items": [
                    {
                        "id": "oi-demo-1002-1",
                        "product_id": "DEMO_FORME_PROTEIN_BAR",
                        "listing_id": "DEMO_FORME_PB_DCC",
                        "sku_id": "DEMO_FORME_PB_DCC",
                        "sku_code": "DEMO_FORME_PB_DCC",
                        "brand_id": "DEMO_FORME",
                        "brand_name": "FORME Nutrition",
                        "partner_id": "partner-forme",
                        "title": "FORME Nutrition Protein Bar – Dark Chocolate Crunch",
                        "variant": "Dark Chocolate Crunch · Single bar",
                        "quantity": 2,
                        "unit_price_paise": 11900,
                        "image_url": "/qa-media/forme_protein_bar_product.webp",
                        "can_request_return": False,
                    }
                ],
                "return_requests": [],
                "timeline": [
                    {"code": "PLACED", "title": "Order Placed", "state": "COMPLETED", "at": _iso_offset(days=-2)},
                    {"code": "CONFIRMED", "title": "Packed by FORME Nutrition", "state": "COMPLETED", "at": _iso_offset(days=-1, hours=-10)},
                    {"code": "SHIPPED", "title": "Out for Delivery — Bengaluru Hub", "state": "CURRENT", "at": _iso_offset(hours=-3)},
                    {"code": "DELIVERED", "title": "Delivered", "state": "UPCOMING"},
                ],
                "shipments": [
                    {
                        "id": "shp-demo-1002",
                        "carrier": "BlueDart Express (QA)",
                        "tracking_number": "BD-QA-884120",
                        "status": "OUT_FOR_DELIVERY",
                        "eta_text": "Expected today by 7:00 PM IST",
                    }
                ],
            },
            {
                "id": "ord-partner-demo-1001",
                "number": "HT-DEMO-1001",
                "order_number": "HT-DEMO-1001",
                "status": "DELIVERED",
                "status_label": "Delivered",
                "partner_id": "partner-forme",
                "partner_ids": ["partner-forme"],
                "is_multi_partner": False,
                "fulfilment_provider": "SHOPIFY",
                "paid_paise": 114900,
                "payable_paise": 114900,
                "refunded_paise": 0,
                "remaining_refundable_paise": 114900,
                "payment_status": "CAPTURED",
                "refund_status": "NOT_APPLICABLE",
                "refunds": [],
                "gross_savings_paise": 35000,
                "placed_at": _iso_offset(days=-5),
                "updated_at": _iso_offset(days=-3),
                "payment_provider": "RAZORPAY",
                "payment_ref": "pay_demo_1001",
                "delivery_address_display": default_addr["formatted_display"],
                "delivery_address_snapshot": default_addr,
                "payment_label": "Razorpay · UPI + 50 Gold Coins (QA Simulated)",
                "items": [
                    {
                        "id": "oi-demo-1001-1",
                        "product_id": "DEMO_FORME_BCAA",
                        "listing_id": "DEMO_FORME_BCAA_CL_300G",
                        "sku_id": "DEMO_FORME_BCAA_CL_300G",
                        "sku_code": "DEMO_FORME_BCAA_CL_300G",
                        "brand_id": "DEMO_FORME",
                        "brand_name": "FORME Nutrition",
                        "partner_id": "partner-forme",
                        "title": "FORME Nutrition BCAA – Citrus Lime",
                        "variant": "Citrus Lime · 300 g (30 Servings)",
                        "quantity": 1,
                        "unit_price_paise": 119900,
                        "image_url": "/qa-media/forme_bcaa_product.webp",
                        "can_request_return": True,
                    }
                ],
                "return_requests": [],
                "timeline": [
                    {"code": "PLACED", "title": "Order Placed", "state": "COMPLETED", "at": _iso_offset(days=-5)},
                    {"code": "CONFIRMED", "title": "Packed by FORME Nutrition", "state": "COMPLETED", "at": _iso_offset(days=-4, hours=-8)},
                    {"code": "SHIPPED", "title": "Shipped", "state": "COMPLETED", "at": _iso_offset(days=-4)},
                    {"code": "DELIVERED", "title": "Delivered", "state": "COMPLETED", "at": _iso_offset(days=-3)},
                ],
                "shipments": [
                    {
                        "id": "shp-demo-1001",
                        "carrier": "Delhivery (QA)",
                        "tracking_number": "DLV-QA-551902",
                        "status": "DELIVERED",
                        "eta_text": "Delivered",
                    }
                ],
            },
        ]
        users[PARTNER_DEMO_USER_ID] = {
            "gold_balance": 125,
            "silver_balance": 4500,
            "cart": [
                {
                    "id": "cart-demo-1",
                    "product_id": "DEMO_FORME_PROTEIN_BAR",
                    "listing_id": "DEMO_FORME_PB_DCC",
                    "sku_id": "DEMO_FORME_PB_DCC",
                    "quantity": 1,
                    "use_gold_coins": True,
                    "gc_selected_at": 1,
                }
            ],
            "gc_seq": 1,
            "coupon_code": None,
            "selected_payment_method": "upi",
            "addresses": [default_addr],
            "selected_address_id": addr_id,
            "checkouts": {},
            "checkouts_by_key": {},
            "active_checkout_id": None,
            "orders": orders,
        }
        tmp = commerce_state_path.with_suffix(".tmp")
        tmp.write_text(json.dumps(c_state, indent=2), encoding="utf-8")
        os.replace(tmp, commerce_state_path)
    return c_state


def seed_partner_demo_support_state(
    app: FastAPI,
    commerce_state_path: Path,
) -> None:
    """Seed Support tickets & callback idempotently AFTER _build_qa_app()."""
    c_state = json.loads(commerce_state_path.read_text(encoding="utf-8"))
    users = c_state.get("users", {})
    refs = getattr(app.state, "qa_support_refs", None)
    svc = refs.get("t_svc") if refs else None
    if refs and svc is not None:
        from customer_support.domain.enums import EntityType, PrincipalType, SupportRole
        from customer_support.domain.models import SupportPrincipal
        from fastapi.testclient import TestClient

        ident = refs.get("ident")
        wallet = refs.get("wallet")
        orders_br = refs.get("orders")
        principals = refs.get("principals")

        pr_cust = SupportPrincipal(
            actor_id=PARTNER_DEMO_USER_ID,
            actor_type=PrincipalType.CUSTOMER,
            role=SupportRole.CUSTOMER,
            partner_ids=frozenset(),
            session_epoch=f"ep-{PARTNER_DEMO_USER_ID}",
        )
        if isinstance(principals, dict):
            principals[f"Bearer {PARTNER_DEMO_TOKEN}"] = pr_cust
        if ident is not None and hasattr(ident, "register_token"):
            ident.register_token(PARTNER_DEMO_TOKEN, pr_cust)
            ident.register_contact(PARTNER_DEMO_USER_ID, "cref-partner-demo-1", "•••• 9998")
            for ord_obj in users.get(PARTNER_DEMO_USER_ID, {}).get("orders", []):
                oid = ord_obj["id"]
                ident.register_entity(PARTNER_DEMO_USER_ID, EntityType.ORDER, oid)
                if ord_obj.get("payment_ref"):
                    ident.register_entity(
                        PARTNER_DEMO_USER_ID, EntityType.PAYMENT, str(ord_obj["payment_ref"])
                    )
                if orders_br is not None:
                    orders_br.register_order(
                        PARTNER_DEMO_USER_ID,
                        oid,
                        order_reference=ord_obj["number"],
                        total_paid=f"{ord_obj['paid_paise'] / 100:.2f}",
                        total_refunded="0.00",
                        remaining_refundable=f"{ord_obj['paid_paise'] / 100:.2f}",
                        currency="INR",
                        placed_at=ord_obj["placed_at"],
                        lines=[
                            {
                                "line_id": it["id"],
                                "sku": it["sku_id"],
                                "sku_id": it["sku_id"],
                                "sku_code": it["sku_code"],
                                "product_id": it["product_id"],
                                "product_name": it["title"],
                                "brand_id": it["brand_id"],
                                "brand_name": it["brand_name"],
                                "qty": int(it["quantity"]),
                                "unit_price_paise": int(it["unit_price_paise"]),
                                "partner_id": it["partner_id"],
                            }
                            for it in ord_obj["items"]
                        ],
                    )
                    orders_br._orders[(PARTNER_DEMO_USER_ID, oid)]["partner_id"] = ord_obj["partner_id"]
                    orders_br._orders[(PARTNER_DEMO_USER_ID, oid)]["partner_ids"] = ord_obj["partner_ids"]
        if wallet is not None and PARTNER_DEMO_USER_ID in users:
            wallet.set_balance(
                PARTNER_DEMO_USER_ID,
                gold=int(users[PARTNER_DEMO_USER_ID].get("gold_balance", 125)),
                silver=int(users[PARTNER_DEMO_USER_ID].get("silver_balance", 4500)),
            )

        tc = TestClient(app)
        c_h = {"Authorization": f"Bearer {PARTNER_DEMO_TOKEN}"}
        existing_r = tc.get("/api/v1/support/customer/tickets", headers=c_h)
        existing_payload = existing_r.json() if existing_r.status_code == 200 else None
        existing_items = existing_payload if isinstance(existing_payload, list) else (existing_payload or {}).get("items", [])
        if existing_r.status_code == 200 and not existing_items:
            ops_h = {"Authorization": "Bearer ops-token-1"}
            care_h = {"Authorization": "Bearer care-token-1"}
            cats_r = tc.get("/api/v1/support/admin/categories", headers=ops_h)
            cats = {x["code"]: x["id"] for x in cats_r.json()} if cats_r.status_code == 200 else {}
            cat_deliv = cats.get("DELIVERY") or cats.get("COMMERCE") or next(iter(cats.values()), "cat-other")
            cat_reward = cats.get("REWARD") or cats.get("OTHER") or next(iter(cats.values()), "cat-other")

            t1_r = tc.post(
                "/api/v1/support/customer/tickets",
                headers=c_h,
                json={
                    "category_id": cat_deliv,
                    "domain_category": "DELIVERY" if "DELIVERY" in cats else "COMMERCE",
                    "source_channel": "FLUTTER_APP",
                    "subject": "Delivery timing update for FORME Protein Bars",
                    "description": "Out for delivery today — checking expected courier arrival window before 7 PM IST.",
                    "idempotency_key": "partner-demo-seed-t1",
                    "entity_links": [
                        {
                            "entity_type": "ORDER",
                            "entity_id": "ord-partner-demo-1002",
                        }
                    ],
                },
            )
            if t1_r.status_code in (200, 201):
                t1 = t1_r.json()
                tc.post(
                    f"/api/v1/support/admin/tickets/{t1['id']}/assign",
                    headers=ops_h,
                    json={"agent_id": "care-1", "expected_row_version": t1["row_version"]},
                )
                t1_adm = tc.get(f"/api/v1/support/admin/tickets/{t1['id']}", headers=care_h).json()
                tr1 = tc.post(
                    f"/api/v1/support/admin/tickets/{t1['id']}/transition",
                    headers=care_h,
                    json={"to_status": "TRIAGED", "expected_row_version": t1_adm["row_version"]},
                )
                if tr1.status_code == 200:
                    tc.post(
                        f"/api/v1/support/admin/tickets/{t1['id']}/transition",
                        headers=care_h,
                        json={"to_status": "IN_PROGRESS", "expected_row_version": tr1.json()["row_version"]},
                    )
                tc.post(
                    f"/api/v1/support/tickets/{t1['id']}/messages",
                    headers=care_h,
                    json={
                        "body": "Hi Aarav! Your FORME Protein Bar order HT-DEMO-1002 is out with BlueDart and scheduled before 7:00 PM IST today.",
                        "visibility": "CUSTOMER_PUBLIC",
                    },
                )
                chans = tc.get("/api/v1/support/customer/human-channels", headers=c_h)
                if chans.status_code == 200:
                    slots = [
                        s
                        for s in chans.json()["channels"]["CALLBACK_REQUEST"].get("eligible_slots", [])
                        if s.get("available")
                    ]
                    if slots:
                        tc.post(
                            "/api/v1/support/customer/callbacks",
                            headers=c_h,
                            json={
                                "contact_ref": "cref-partner-demo-1",
                                "contact_masked_hint": "•••• 9998",
                                "explicit_consent_confirmed": True,
                                "preferred_slot_id": slots[-1]["slot_id"],
                                "customer_timezone": "Asia/Kolkata",
                                "ticket_id": t1["id"],
                                "domain_category": "COMMERCE",
                                "priority": "P2",
                                "issue_summary": "Courier window confirmation for HT-DEMO-1002",
                                "idempotency_key": "partner-demo-seed-cb1",
                            },
                        )

            t2_r = tc.post(
                "/api/v1/support/customer/tickets",
                headers=c_h,
                json={
                    "category_id": cat_reward,
                    "domain_category": "REWARDS",
                    "source_channel": "FLUTTER_APP",
                    "subject": "Gold Coins earned for FORME BCAA order",
                    "description": "Confirming 20 Gold Coins (1 Gold = 1,000 Silver = INR 1) credited after delivery.",
                    "idempotency_key": "partner-demo-seed-t2",
                    "entity_links": [
                        {
                            "entity_type": "ORDER",
                            "entity_id": "ord-partner-demo-1001",
                        }
                    ],
                },
            )
            if t2_r.status_code in (200, 201):
                t2 = t2_r.json()
                tc.post(
                    f"/api/v1/support/admin/tickets/{t2['id']}/assign",
                    headers=ops_h,
                    json={"agent_id": "care-1", "expected_row_version": t2["row_version"]},
                )
                t2_adm = tc.get(f"/api/v1/support/admin/tickets/{t2['id']}", headers=care_h).json()
                tr1 = tc.post(
                    f"/api/v1/support/admin/tickets/{t2['id']}/transition",
                    headers=care_h,
                    json={"to_status": "TRIAGED", "expected_row_version": t2_adm["row_version"]},
                )
                if tr1.status_code == 200:
                    tr2 = tc.post(
                        f"/api/v1/support/admin/tickets/{t2['id']}/transition",
                        headers=care_h,
                        json={"to_status": "IN_PROGRESS", "expected_row_version": tr1.json()["row_version"]},
                    )
                    if tr2.status_code == 200:
                        tc.post(
                            f"/api/v1/support/admin/tickets/{t2['id']}/transition",
                            headers=care_h,
                            json={
                                "to_status": "RESOLVED",
                                "expected_row_version": tr2.json()["row_version"],
                                "resolution_code": "FIXED",
                            },
                        )


def seed_partner_demo_commerce_and_support(
    app: FastAPI,
    commerce_state_path: Path,
) -> None:
    seed_partner_demo_commerce_state(commerce_state_path)
    seed_partner_demo_support_state(app, commerce_state_path)


def register_partner_demo_routes(
    app: FastAPI,
    resolve_qa_user: Callable[[Optional[str]], Dict[str, Any]],
    *,
    ext_state_path: Path,
) -> None:
    """Attach isolated Partner Demo routes for Nutrition/KliK/YAP, Challenges & Wallet."""
    ext_state = _load_ext_state(ext_state_path)

    def _get_diary(uid: str, date_key: str) -> Dict[str, List[Dict[str, Any]]]:
        user_diary = ext_state.setdefault("diary_by_user", {}).setdefault(uid, {})
        if not user_diary and uid in ext_state["diary_by_user"].get(PARTNER_DEMO_USER_ID, {}):
            pass
        return user_diary.setdefault(
            date_key,
            {"breakfast": [], "lunch": [], "dinner": [], "snacks": []},
        )

    def _goals_for(uid: str) -> Dict[str, Any]:
        return ext_state.setdefault("goals_by_user", {}).setdefault(
            uid,
            {
                "daily_calories": 2100,
                "daily_protein": 130,
                "daily_carbs": 210,
                "daily_fat": 65,
                "daily_fiber": 32,
            },
        )

    @app.get("/api/nutrition/goals")
    async def qa_get_nutrition_goals(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        return _goals_for(user["user_id"])

    @app.post("/api/nutrition/goals")
    async def qa_set_nutrition_goals(request: Request, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        body = await request.json()
        goals = _goals_for(user["user_id"])
        for k in ("daily_calories", "daily_protein", "daily_carbs", "daily_fat", "daily_fiber"):
            if k in body and body[k] is not None:
                goals[k] = body[k]
        _save_ext_state(ext_state_path, ext_state)
        return goals

    @app.get("/api/nutrition/diary")
    async def qa_get_nutrition_diary(
        date: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        date_key = (date or _date_str(0)).strip()[:10]
        return {
            "date": date_key,
            "meals": _get_diary(user["user_id"], date_key),
        }

    @app.post("/api/nutrition/diary")
    async def qa_add_diary_entry(request: Request, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        body = await request.json()
        date_key = str(body.get("date") or _date_str(0)).strip()[:10]
        meal_type = str(body.get("meal_type") or "snacks").strip().lower()
        if meal_type not in {"breakfast", "lunch", "dinner", "snacks"}:
            meal_type = "snacks"
        item = {
            "id": f"de-{uuid.uuid4().hex[:8]}",
            "name": str(body.get("name") or "Tracked Meal"),
            "calories": float(body.get("calories") or 0),
            "protein": float(body.get("protein") or 0),
            "carbs": float(body.get("carbs") or 0),
            "fat": float(body.get("fat") or 0),
            "fiber": float(body.get("fiber") or 0),
            "quantity": body.get("quantity") or 1,
            "unit": body.get("unit") or "serving",
            "serving_description": body.get("serving_description") or body.get("serving"),
            "source": body.get("source") or "qa_local_demo_simulator",
        }
        diary = _get_diary(user["user_id"], date_key)
        diary[meal_type].append(item)
        _save_ext_state(ext_state_path, ext_state)
        return {"success": True, "entry": item, "date": date_key, "meal_type": meal_type}

    @app.delete("/api/nutrition/diary/{entry_id}")
    async def qa_delete_diary_entry(entry_id: str, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        user_diary = ext_state.setdefault("diary_by_user", {}).setdefault(user["user_id"], {})
        for day_meals in user_diary.values():
            for slot_items in day_meals.values():
                for idx, entry in enumerate(slot_items):
                    if entry.get("id") == entry_id:
                        slot_items.pop(idx)
                        _save_ext_state(ext_state_path, ext_state)
                        return {"success": True, "deleted": entry_id}
        return {"success": True, "deleted": entry_id}

    @app.get("/api/nutrition/summary")
    async def qa_get_nutrition_summary(
        date: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        date_key = (date or _date_str(0)).strip()[:10]
        meals = _get_diary(user["user_id"], date_key)
        all_items = [it for slot in meals.values() for it in slot]
        totals = _sum_items(all_items)
        goals = _goals_for(user["user_id"])
        return {
            "date": date_key,
            "total_calories": totals["calories"],
            "total_protein": totals["protein"],
            "total_carbs": totals["carbs"],
            "total_fat": totals["fat"],
            "total_fiber": totals["fiber"],
            **goals,
            "meals": meals,
            "source": "qa_local_demo_simulator",
        }

    @app.get("/api/nutrition/food-search")
    async def qa_food_search(
        q: str = "",
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        term = q.strip().lower()
        items = [
            f for f in _FOOD_CATALOG if not term or term in f["name"].lower()
        ] or _FOOD_CATALOG[:4]
        return {"results": items, "items": items}

    @app.post("/api/nutrition/scan-food")
    async def qa_scan_food(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        inf_id = f"inf-demo-{uuid.uuid4().hex[:8]}"
        items = [dict(_FOOD_CATALOG[0]), dict(_FOOD_CATALOG[1])]
        payload = {
            "inference_id": inf_id,
            "items": items,
            "total": _sum_items(items),
            "filename": "klik_meal_scan.jpg",
            "content_type": "image/jpeg",
            "source": "qa_local_demo_simulator",
            "message": "Simulated local KliK meal recognition (not live Gemini inference).",
            "timings": {
                "upload_to_backend_ms": 18,
                "upload_to_storage_ms": 12,
                "ai_ms": 140,
                "response_build_ms": 9,
            },
        }
        ext_state.setdefault("inferences", {})[inf_id] = payload
        _save_ext_state(ext_state_path, ext_state)
        return payload

    @app.post("/api/nutrition/parse-voice")
    async def qa_parse_voice(request: Request, authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        body = await request.json()
        text = str(body.get("text") or "")
        items = _parse_voice_items(text)
        return {
            "inference_id": f"inf-voice-{uuid.uuid4().hex[:8]}",
            "items": items,
            "total": _sum_items(items),
            "source": "qa_local_demo_simulator",
            "message": "Simulated YAP voice parse (local QA dev mode).",
        }

    @app.post("/api/nutrition/inference/{inference_id}/feedback")
    async def qa_inference_feedback(
        inference_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        body = await request.json()
        inf = ext_state.setdefault("inferences", {}).setdefault(inference_id, {})
        inf["correction_text"] = str(body.get("correction_text") or "").strip()
        _save_ext_state(ext_state_path, ext_state)
        return {"success": True, "inference_id": inference_id}

    @app.post("/api/nutrition/inference/{inference_id}/rerun")
    async def qa_inference_rerun(inference_id: str, authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        inf = ext_state.setdefault("inferences", {}).get(inference_id) or {}
        correction = str(inf.get("correction_text") or "")
        items = _parse_voice_items(correction) if correction else [dict(_FOOD_CATALOG[2])]
        updated = {
            "inference_id": inference_id,
            "items": items,
            "total": _sum_items(items),
            "source": "qa_local_demo_simulator",
            "message": "Updated nutrition estimate after YAP correction (QA simulated).",
        }
        ext_state["inferences"][inference_id] = updated
        _save_ext_state(ext_state_path, ext_state)
        return updated

    @app.post("/api/nutrition/meals")
    async def qa_create_grouped_meal(request: Request, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        body = await request.json()
        client_key = str(body.get("client_key") or uuid.uuid4().hex[:8])
        date_key = str(body.get("date") or _date_str(0)).strip()[:10]
        meal_type = str(body.get("meal_type") or "lunch").strip().lower()
        if meal_type not in {"breakfast", "lunch", "dinner", "snacks"}:
            meal_type = "lunch"
        raw_items = list(body.get("items") or [])
        meal_id = f"meal-{uuid.uuid4().hex[:8]}"
        diary = _get_diary(uid, date_key)
        saved_items: List[Dict[str, Any]] = []
        for idx, it in enumerate(raw_items):
            entry = {
                "id": f"{meal_id}-{idx}",
                "name": str(it.get("name") or "Tracked Food"),
                "calories": float(it.get("calories") or 0),
                "protein": float(it.get("protein") or 0),
                "carbs": float(it.get("carbs") or 0),
                "fat": float(it.get("fat") or 0),
                "fiber": float(it.get("fiber") or 0),
                "quantity": it.get("quantity") or 1,
                "unit": it.get("unit") or "serving",
                "serving_description": it.get("serving_description") or it.get("serving"),
                "source": "user_confirmed",
            }
            diary[meal_type].append(entry)
            saved_items.append(entry)
        totals = _sum_items(saved_items)
        receipt = {
            "meal_id": meal_id,
            "client_key": client_key,
            "date": date_key,
            "challenge_date": date_key,
            "meal_type": meal_type,
            "inference_id": body.get("inference_id"),
            "post_status": "unposted",
            "items": saved_items,
            "totals": {
                "calories": totals["calories"],
                "protein": totals["protein"],
                "carbs": totals["carbs"],
                "fat": totals["fat"],
                "fiber": totals["fiber"],
            },
            "challenge_slots": [],
            "reward_claims": [],
            "progress_changes": [],
        }
        ext_state.setdefault("meals_by_user", {}).setdefault(uid, {})[meal_id] = receipt
        _save_ext_state(ext_state_path, ext_state)
        return receipt

    @app.get("/api/nutrition/meals")
    async def qa_list_grouped_meals(page: int = 1, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        meals = list(ext_state.setdefault("meals_by_user", {}).setdefault(user["user_id"], {}).values())
        return {"meals": meals, "page": page, "has_more": False}

    @app.get("/api/nutrition/meals/{meal_id}")
    async def qa_get_grouped_meal(meal_id: str, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        meal = ext_state.setdefault("meals_by_user", {}).setdefault(user["user_id"], {}).get(meal_id)
        if not meal:
            raise HTTPException(status_code=404, detail="Meal not found")
        return meal

    @app.post("/api/nutrition/chat")
    @app.post("/api/nutrition/chat/image")
    async def qa_nutrition_chat(request: Request, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        ctype = (request.headers.get("content-type") or "").lower()
        content = ""
        conv_id = ""
        if "multipart/form-data" in ctype:
            form = await request.form()
            content = str(form.get("content") or "Analyze meal photo")
            conv_id = str(form.get("conversation_id") or "")
        else:
            body = await request.json()
            content = str(body.get("content") or "")
            conv_id = str(body.get("conversation_id") or "")

        if not conv_id:
            conv_id = f"conv-{uuid.uuid4().hex[:8]}"
        parsed_items = _parse_voice_items(content)
        totals = _sum_items(parsed_items)
        summary_names = ", ".join(it["name"] for it in parsed_items)
        reply = (
            f"YAP logged preview for **{summary_names}**: "
            f"{totals['calories']:.0f} kcal • {totals['protein']:.1f}g P • "
            f"{totals['carbs']:.1f}g C • {totals['fat']:.1f}g F "
            "(QA Local Demo Simulator)."
        )
        chats = ext_state.setdefault("chats_by_user", {}).setdefault(uid, {})
        conv = chats.setdefault(
            conv_id,
            {
                "conversation_id": conv_id,
                "title": (content[:40] or "YAP Meal Conversation"),
                "updated_at": _iso_offset(),
                "messages": [],
            },
        )
        conv["updated_at"] = _iso_offset()
        conv["messages"].append({"role": "user", "content": content, "created_at": _iso_offset()})
        conv["messages"].append({"role": "assistant", "content": reply, "created_at": _iso_offset()})
        _save_ext_state(ext_state_path, ext_state)
        return {
            "conversation_id": conv_id,
            "role": "assistant",
            "message": reply,
            "items": parsed_items,
            "total": totals,
            "source": "qa_local_demo_simulator",
        }

    @app.get("/api/nutrition/chat/history")
    async def qa_chat_history(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        chats = list(ext_state.setdefault("chats_by_user", {}).setdefault(user["user_id"], {}).values())
        return {
            "conversations": [
                {
                    "id": c["conversation_id"],
                    "conversation_id": c["conversation_id"],
                    "title": c["title"],
                    "updated_at": c["updated_at"],
                }
                for c in chats
            ]
        }

    @app.get("/api/nutrition/chat/history/{conversation_id}")
    async def qa_chat_messages(conversation_id: str, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        conv = ext_state.setdefault("chats_by_user", {}).setdefault(user["user_id"], {}).get(conversation_id)
        if not conv:
            return {"conversation_id": conversation_id, "messages": []}
        return conv

    # ── Official Challenges (UCGE progress & check-in; running rewards disabled) ──

    def _base_challenges(base_url: str) -> Dict[str, Dict[str, Any]]:
        return {
            "chg-qa-steps-1": {
                "id": "chg-qa-steps-1",
                "title": "10K Daily Steps & Active Burn",
                "description": "Hit your daily step and active calorie targets synced automatically from Apple Health.",
                "instructions": "Sync Apple Health daily to count verified steps toward your streak.",
                "progress_prompt_text": "8,420 / 10,000 steps synced today",
                "experience_hint": "STEPS",
                "duration_days": 14,
                "completion_mode": "STREAK",
                "activity_source_types": ["APPLE_HEALTH_STEPS"],
                "is_reward_enabled": True,
                "joined_count": 1420,
                "card_image_url": f"{base_url}/qa-media/story-morning-run.png",
            },
            "chg-qa-nutrition-1": {
                "id": "chg-qa-nutrition-1",
                "title": "7-Day Protein & Meal Check-In",
                "description": "Log high-protein balanced meals daily with KliK camera or YAP voice.",
                "instructions": "Track at least 2 balanced meals per day via KliK or YAP.",
                "progress_prompt_text": "2 / 2 balanced meals logged today",
                "experience_hint": "MEAL_LOGGING",
                "duration_days": 7,
                "completion_mode": "STREAK",
                "activity_source_types": ["MEAL_LOG"],
                "is_reward_enabled": True,
                "joined_count": 980,
                "card_image_url": f"{base_url}/qa-media/cocoa-protein-offer.png",
            },
            "chg-qa-sleep-1": {
                "id": "chg-qa-sleep-1",
                "title": "7-Day Sleep & Recovery Reset",
                "description": "Build consistent rest habits by targeting 7.5+ hours of quality sleep per night.",
                "instructions": "Log sleep or sync wearable recovery metrics.",
                "progress_prompt_text": "7h 45m synced last night",
                "experience_hint": "SLEEP",
                "duration_days": 7,
                "completion_mode": "STREAK",
                "activity_source_types": ["SLEEP"],
                "is_reward_enabled": False,
                "joined_count": 760,
                "card_image_url": f"{base_url}/qa-media/story-sleep-recovery.png",
            },
        }

    @app.get("/api/challenges-v2/official/enrollments")
    async def qa_challenge_enrollments(
        request: Request,
        status: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        base_url = str(request.base_url).rstrip("/")
        catalog = _base_challenges(base_url)
        user_enr = ext_state.setdefault("enrollments_by_user", {}).setdefault(uid, {})
        out: List[Dict[str, Any]] = []
        for cid, enr in user_enr.items():
            meta = catalog.get(cid)
            if not meta:
                continue
            row = {**meta, **enr, "challenge_id": cid}
            if status and row["status"].upper() != status.upper():
                continue
            out.append(row)
        return out

    @app.get("/api/challenges-v2/official/{challenge_id}/overview")
    async def qa_challenge_overview(
        challenge_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        base_url = str(request.base_url).rstrip("/")
        catalog = _base_challenges(base_url)
        meta = catalog.get(challenge_id)
        if not meta:
            raise HTTPException(status_code=404, detail="Challenge not found")
        enr = None
        if authorization:
            try:
                user = resolve_qa_user(authorization)
                enr = ext_state.setdefault("enrollments_by_user", {}).get(user["user_id"], {}).get(challenge_id)
            except HTTPException:
                enr = None
        return {
            **meta,
            "is_joined": enr is not None and enr.get("enrollment_status") == "ACTIVE",
            "enrollment_id": enr.get("enrollment_id") if enr else None,
            "enrollment_status": enr.get("enrollment_status") if enr else None,
        }

    @app.post("/api/challenges-v2/official/{challenge_id}/join")
    async def qa_challenge_join(
        challenge_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        base_url = str(request.base_url).rstrip("/")
        catalog = _base_challenges(base_url)
        meta = catalog.get(challenge_id)
        if not meta:
            raise HTTPException(status_code=404, detail="Challenge not found")
        user_enr = ext_state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {})
        enr = user_enr.setdefault(
            challenge_id,
            {
                "enrollment_id": f"enr-{uuid.uuid4().hex[:8]}",
                "challenge_id": challenge_id,
                "status": "ONGOING",
                "enrollment_status": "ACTIVE",
                "joined_at": _iso_offset(),
                "current_day": 1,
                "completed_days": 0,
                "current_streak": 0,
                "longest_streak": 0,
                "progress_percentage": 0,
            },
        )
        enr["status"] = "ONGOING"
        enr["enrollment_status"] = "ACTIVE"
        _save_ext_state(ext_state_path, ext_state)
        return {**meta, **enr}

    @app.get("/api/challenges-v2/official/{challenge_id}/progress")
    async def qa_challenge_progress(
        challenge_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        base_url = str(request.base_url).rstrip("/")
        catalog = _base_challenges(base_url)
        meta = catalog.get(challenge_id)
        if not meta:
            raise HTTPException(status_code=404, detail="Challenge not found")
        enr = ext_state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {}).get(
            challenge_id,
            {
                "enrollment_id": f"enr-preview-{challenge_id}",
                "status": "ONGOING",
                "enrollment_status": "ACTIVE",
                "current_day": 1,
                "completed_days": 0,
                "current_streak": 0,
                "longest_streak": 0,
                "progress_percentage": 0,
            },
        )
        current_day = int(enr.get("current_day", 1))
        days = [
            {
                "day": d,
                "day_number": d,
                "date": _date_str(d - current_day),
                "completed_count": 1 if d < current_day else 0,
                "total_activities": 1,
                "is_completed": d < current_day,
                "activities": [
                    {
                        "activity_code": "DAILY_GOAL",
                        "display_name": meta["progress_prompt_text"],
                        "activity_name": meta["title"],
                        "source_type": meta["activity_source_types"][0],
                        "target_value": 10000 if "steps" in challenge_id else 2,
                        "achieved_value": 10000 if d < current_day else (8420 if "steps" in challenge_id else 2),
                        "current_value": 10000 if d < current_day else (8420 if "steps" in challenge_id else 2),
                        "unit": "steps" if "steps" in challenge_id else "meals",
                        "is_completed": d < current_day,
                        "progress_percentage": 100 if d < current_day else 84,
                    }
                ],
            }
            for d in range(1, min(int(meta["duration_days"]), max(current_day + 1, 4)) + 1)
        ]
        return {
            **meta,
            **enr,
            "challenge_id": challenge_id,
            "timezone": "Asia/Kolkata",
            "last_synced_at": _iso_offset(),
            "days": days,
        }

    @app.get("/api/challenges-v2/official/{challenge_id}/rewards")
    async def qa_challenge_rewards(
        challenge_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        # Running rewards strictly remain disabled; step/meal show sample milestone rule
        running_reward_disabled = "run" in challenge_id.lower()
        return {
            "challenge_id": challenge_id,
            "enrollment_id": f"enr-{challenge_id}",
            "is_reward_enabled": not running_reward_disabled,
            "silver_per_gold": 1000,
            "total_earned_silver": 500 if not running_reward_disabled else 0,
            "total_earned_xp": 150 if not running_reward_disabled else 0,
            "earned_claims": [],
            "upcoming_rewards": []
            if running_reward_disabled
            else [
                {
                    "id": f"rule-{challenge_id}",
                    "reward_name": "Consistency Milestone",
                    "trigger_value": 7,
                    "coins_silver": 500,
                    "xp_amount": 150,
                    "silver_per_gold": 1000,
                    "is_active": True,
                }
            ],
        }

    @app.post("/api/challenges-v2/official/{challenge_id}/check-in")
    async def qa_challenge_checkin(challenge_id: str, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        user_enr = ext_state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {})
        enr = user_enr.setdefault(
            challenge_id,
            {
                "enrollment_id": f"enr-{uuid.uuid4().hex[:8]}",
                "challenge_id": challenge_id,
                "status": "ONGOING",
                "enrollment_status": "ACTIVE",
                "current_day": 1,
                "completed_days": 0,
                "current_streak": 0,
                "longest_streak": 0,
                "progress_percentage": 0,
            },
        )
        enr["completed_days"] = int(enr.get("completed_days", 0)) + 1
        enr["current_streak"] = int(enr.get("current_streak", 0)) + 1
        enr["longest_streak"] = max(int(enr.get("longest_streak", 0)), enr["current_streak"])
        enr["progress_percentage"] = min(100, int(enr.get("progress_percentage", 0)) + 10)
        _save_ext_state(ext_state_path, ext_state)
        return {"success": True, **enr}

    @app.post("/api/challenges-v2/official/{challenge_id}/quit")
    async def qa_challenge_quit(challenge_id: str, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        user_enr = ext_state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {})
        enr = user_enr.get(challenge_id)
        if enr:
            enr["status"] = "ABORTED"
            enr["enrollment_status"] = "ABORTED"
            _save_ext_state(ext_state_path, ext_state)
        return {"success": True, "challenge_id": challenge_id, "status": "ABORTED"}

    # ── Wallet Transactions & Silver Club & Gamification (1 Gold = 1,000 Silver = INR 1) ──

    @app.get("/api/wallet/transactions")
    async def qa_wallet_transactions(
        offset: int = 0,
        limit: int = 20,
        denomination: Optional[str] = None,
        flow: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        all_items = list(
            ext_state.setdefault("wallet_tx_by_user", {}).get(
                user["user_id"], ext_state["wallet_tx_by_user"].get(PARTNER_DEMO_USER_ID, [])
            )
        )
        filtered = all_items
        if denomination:
            d_up = denomination.strip().upper()
            filtered = [i for i in filtered if i.get("coin_denomination") == d_up]
        if flow:
            f_up = flow.strip().upper()
            filtered = [i for i in filtered if i.get("flow") == f_up]
        out: Dict[str, Any] = {
            "items": filtered[offset : offset + limit],
            "total": len(filtered),
            "limit": limit,
            "offset": offset,
        }
        if denomination:
            out["denomination"] = denomination.strip().upper()
        if flow:
            out["flow"] = flow.strip().upper()
        return out

    @app.get("/api/wallet/silver-club/progress")
    @app.post("/api/wallet/silver-club/sync")
    async def qa_silver_club_progress(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        return {
            "meal_days": 5,
            "active_days_28": 9,
            "consistency_earned": True,
            "longest_active_streak": 5,
            "silver_per_gold": 1000,
        }

    @app.get("/api/v1/gamification/summary")
    async def qa_gamification_summary(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        g = ext_state.setdefault("gamification_by_user", {}).setdefault(
            user["user_id"],
            {
                "available_balance": 350,
                "lifetime_points": 350,
                "active_streak_days": 3,
                "transactions": [],
                "idempotency_keys": [],
            },
        )
        return {
            "available_balance": g["available_balance"],
            "lifetime_points": g["lifetime_points"],
            "active_streak_days": g["active_streak_days"],
            "recent_transactions": g["transactions"][:10],
        }

    @app.get("/api/v1/gamification/transactions")
    async def qa_gamification_transactions(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        g = ext_state.setdefault("gamification_by_user", {}).get(user["user_id"], {})
        return {"transactions": g.get("transactions", [])}

    @app.post("/api/v1/gamification/award")
    async def qa_gamification_award(request: Request, authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        body = await request.json()
        ikey = str(body.get("idempotency_key") or uuid.uuid4().hex)
        g = ext_state.setdefault("gamification_by_user", {}).setdefault(
            user["user_id"],
            {
                "available_balance": 0,
                "lifetime_points": 0,
                "active_streak_days": 1,
                "transactions": [],
                "idempotency_keys": [],
            },
        )
        if ikey in g.get("idempotency_keys", []):
            raise HTTPException(status_code=409, detail="Already claimed")
        pts = int(body.get("points") or 0)
        g["available_balance"] += pts
        g["lifetime_points"] += pts
        g.setdefault("idempotency_keys", []).append(ikey)
        tx = {
            "id": f"gp-{uuid.uuid4().hex[:8]}",
            "title": str(body.get("title") or "Activity Reward"),
            "points": pts,
            "activity_type": str(body.get("activity_type") or "challenge"),
            "created_at": _iso_offset(),
            "status": "confirmed",
        }
        g.setdefault("transactions", []).insert(0, tx)
        _save_ext_state(ext_state_path, ext_state)
        return {
            "new_balance": g["available_balance"],
            "new_lifetime_points": g["lifetime_points"],
            "transaction_id": tx["id"],
        }
