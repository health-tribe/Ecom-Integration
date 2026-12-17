"""Isolated development-only unified QA backend extensions.

Supports physical iPhone walkthrough Journeys A-E against
`Health-Tribe-App-device-qa/qa_server/run_qa_backend.py` without touching live
AWS, Shopify, Razorpay, real notifications, Gemini keys, or interactive founder
baseline files (`qa_commerce_state.json`, `qa_health_state.json`,
`qa_forme_demo.json`, `qa_device_uat.db`, or partner demo state).
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional
import uuid

from fastapi import FastAPI, Header, HTTPException, Request

for _env_key in ("HT_ENV", "APP_ENV", "FLAVOR", "ENVIRONMENT"):
    _val = (os.environ.get(_env_key) or "").strip().lower()
    if _val in {"prod", "production", "staging", "stage"}:
        raise RuntimeError(
            f"Refusing to load unified_qa_extensions in {_env_key}={_val!r}"
        )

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
        "source": "simulated_qa_inference",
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
        "source": "simulated_qa_inference",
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
        "source": "simulated_qa_inference",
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
        "source": "simulated_qa_inference",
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
        "source": "simulated_qa_inference",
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
        "source": "simulated_qa_inference",
    },
    {
        "id": "food-idli-sambar",
        "name": "Idli & Sambar",
        "calories": 260,
        "protein": 8.0,
        "carbs": 50.0,
        "fat": 2.5,
        "fiber": 4.8,
        "quantity": 3,
        "unit": "pieces",
        "serving_description": "3 steamed idlis + 1 cup sambar",
        "icon": "plate",
        "source": "simulated_qa_inference",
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
        "source": "simulated_qa_inference",
    },
]


def _ist_now() -> datetime:
    return datetime.now(timezone(timedelta(hours=5, minutes=30)))


def _date_str(days_offset: int = 0) -> str:
    return (_ist_now() + timedelta(days=days_offset)).strftime("%Y-%m-%d")


def _iso_offset(hours_offset: int = 0) -> str:
    return (_ist_now() + timedelta(hours=hours_offset)).isoformat()


def _sum_items(items: List[Dict[str, Any]]) -> Dict[str, float]:
    return {
        "calories": round(sum(float(i.get("calories") or 0) for i in items), 1),
        "protein": round(sum(float(i.get("protein") or 0) for i in items), 1),
        "carbs": round(sum(float(i.get("carbs") or 0) for i in items), 1),
        "fat": round(sum(float(i.get("fat") or 0) for i in items), 1),
        "fiber": round(sum(float(i.get("fiber") or 0) for i in items), 1),
    }


def _parse_voice_items(text: str) -> List[Dict[str, Any]]:
    q = (text or "").lower()
    matched: List[Dict[str, Any]] = []
    checks = [
        ("egg", _FOOD_CATALOG[1]),
        ("oat", _FOOD_CATALOG[0]),
        ("paneer", _FOOD_CATALOG[2]),
        ("quinoa", _FOOD_CATALOG[2]),
        ("bcaa", _FOOD_CATALOG[3]),
        ("protein bar", _FOOD_CATALOG[4]),
        ("bar", _FOOD_CATALOG[4]),
        ("khichdi", _FOOD_CATALOG[5]),
        ("idli", _FOOD_CATALOG[6]),
        ("coffee", _FOOD_CATALOG[7]),
    ]
    seen = set()
    for token, item in checks:
        if token in q and item["id"] not in seen:
            matched.append(dict(item))
            seen.add(item["id"])
    if not matched:
        matched = [dict(_FOOD_CATALOG[2]), dict(_FOOD_CATALOG[7])]
    return matched


def _default_state() -> Dict[str, Any]:
    today = _date_str(0)
    yesterday = _date_str(-1)
    return {
        "goals_by_user": {
            "cust-demo-1": {
                "daily_calories": 2100,
                "daily_protein": 130,
                "daily_carbs": 210,
                "daily_fat": 65,
                "daily_fiber": 32,
            },
            "cust-demo-2": {
                "daily_calories": 1850,
                "daily_protein": 100,
                "daily_carbs": 190,
                "daily_fat": 55,
                "daily_fiber": 28,
            },
        },
        "diary_by_user": {
            "cust-demo-1": {
                today: {
                    "breakfast": [
                        {**dict(_FOOD_CATALOG[0]), "id": "de-c1-bf1"},
                        {**dict(_FOOD_CATALOG[7]), "id": "de-c1-bf2"},
                    ],
                    "lunch": [
                        {**dict(_FOOD_CATALOG[5]), "id": "de-c1-ln1"},
                    ],
                    "dinner": [],
                    "snacks": [
                        {**dict(_FOOD_CATALOG[4]), "id": "de-c1-sn1"},
                    ],
                },
                yesterday: {
                    "breakfast": [{**dict(_FOOD_CATALOG[6]), "id": "de-c1-y-bf1"}],
                    "lunch": [{**dict(_FOOD_CATALOG[2]), "id": "de-c1-y-ln1"}],
                    "dinner": [{**dict(_FOOD_CATALOG[5]), "id": "de-c1-y-dn1"}],
                    "snacks": [{**dict(_FOOD_CATALOG[3]), "id": "de-c1-y-sn1"}],
                },
            },
            "cust-demo-2": {
                today: {
                    "breakfast": [{**dict(_FOOD_CATALOG[1]), "id": "de-c2-bf1"}],
                    "lunch": [{**dict(_FOOD_CATALOG[2]), "id": "de-c2-ln1"}],
                    "dinner": [],
                    "snacks": [],
                },
            },
        },
        "meals_by_user": {"cust-demo-1": {}, "cust-demo-2": {}},
        "chats_by_user": {"cust-demo-1": {}, "cust-demo-2": {}},
        "inferences": {},
        "enrollments_by_user": {
            "cust-demo-1": {
                "chg-qa-steps-1": {
                    "enrollment_id": "enr-c1-steps",
                    "status": "ONGOING",
                    "enrollment_status": "ACTIVE",
                    "joined_at": _iso_offset(-72),
                    "current_day": 4,
                    "completed_days": 3,
                    "current_streak": 3,
                    "longest_streak": 3,
                    "progress_percentage": 57,
                },
                "chg-qa-nutrition-1": {
                    "enrollment_id": "enr-c1-nutrition",
                    "status": "ONGOING",
                    "enrollment_status": "ACTIVE",
                    "joined_at": _iso_offset(-48),
                    "current_day": 3,
                    "completed_days": 2,
                    "current_streak": 2,
                    "longest_streak": 2,
                    "progress_percentage": 43,
                },
            },
            "cust-demo-2": {
                "chg-qa-sleep-1": {
                    "enrollment_id": "enr-c2-sleep",
                    "status": "ONGOING",
                    "enrollment_status": "ACTIVE",
                    "joined_at": _iso_offset(-24),
                    "current_day": 2,
                    "completed_days": 1,
                    "current_streak": 1,
                    "longest_streak": 1,
                    "progress_percentage": 20,
                },
            },
        },
        "wallet_tx_by_user": {
            "cust-demo-1": [
                {
                    "id": "wtx-c1-1",
                    "flow": "EARNED",
                    "coin_denomination": "GOLD",
                    "amount": 20,
                    "silver_equivalent": 20000,
                    "inr_equivalent": 20,
                    "silver_per_gold": 1000,
                    "reason": "FORME BCAA Purchase Reward (QA Simulated)",
                    "created_at": _iso_offset(-24),
                },
                {
                    "id": "wtx-c1-2",
                    "flow": "EARNED",
                    "coin_denomination": "SILVER",
                    "amount": 500,
                    "silver_equivalent": 500,
                    "inr_equivalent": 0.5,
                    "silver_per_gold": 1000,
                    "reason": "7-Day Step Streak Bonus (QA Simulated)",
                    "created_at": _iso_offset(-8),
                },
            ],
            "cust-demo-2": [
                {
                    "id": "wtx-c2-1",
                    "flow": "EARNED",
                    "coin_denomination": "SILVER",
                    "amount": 250,
                    "silver_equivalent": 250,
                    "inr_equivalent": 0.25,
                    "silver_per_gold": 1000,
                    "reason": "Sleep Check-In Bonus (QA Simulated)",
                    "created_at": _iso_offset(-6),
                },
            ],
        },
        "gamification_by_user": {},
        "notifications_by_user": {
            "cust-demo-1": [
                {
                    "id": "notif-c1-1",
                    "user_id": "cust-demo-1",
                    "title": "Welcome to Unified Stage 1 QA",
                    "body": "Explore Discover, KliK, YAP, Run & Customer Care on cust-demo-1.",
                    "type": "qa_local_info",
                    "is_read": False,
                    "created_at": _iso_offset(-2),
                    "deep_link": "healthtribe://challenges/chg-qa-steps-1",
                }
            ],
            "cust-demo-2": [
                {
                    "id": "notif-c2-1",
                    "user_id": "cust-demo-2",
                    "title": "Secondary QA Account Active",
                    "body": "Isolated account notifications for cust-demo-2.",
                    "type": "qa_local_info",
                    "is_read": False,
                    "created_at": _iso_offset(-1),
                    "deep_link": "healthtribe://challenges/chg-qa-sleep-1",
                }
            ],
        },
        "push_tokens_by_device": {},
    }


def _load_state(path: Path) -> Dict[str, Any]:
    if path.exists():
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return data
        except Exception:
            pass
    data = _default_state()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2), encoding="utf-8")
    return data


def _save_state(path: Path, state: Dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(state, indent=2), encoding="utf-8")


def register_unified_qa_extensions(
    app: FastAPI,
    resolve_qa_user: Callable[[Optional[str]], Dict[str, Any]],
    *,
    ext_state_path: Path,
) -> None:
    """Register unified QA endpoints for KliK, YAP, Challenges, Wallet & Push Registry."""
    state = _load_state(ext_state_path)

    def _get_diary(uid: str, date_key: str) -> Dict[str, List[Dict[str, Any]]]:
        user_diary = state.setdefault("diary_by_user", {}).setdefault(uid, {})
        return user_diary.setdefault(
            date_key,
            {"breakfast": [], "lunch": [], "dinner": [], "snacks": []},
        )

    def _goals_for(uid: str) -> Dict[str, Any]:
        return state.setdefault("goals_by_user", {}).setdefault(
            uid,
            {
                "daily_calories": 2100,
                "daily_protein": 130,
                "daily_carbs": 210,
                "daily_fat": 65,
                "daily_fiber": 32,
            },
        )

    def _base_challenges(base_url: str) -> Dict[str, Dict[str, Any]]:
        return {
            "chg-qa-steps-1": {
                "id": "chg-qa-steps-1",
                "title": "10K Daily Steps & Active Burn",
                "description": "Hit daily step targets synced from Apple Health.",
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
                "description": "Target 7.5+ hours of sleep nightly.",
                "instructions": "Sync Apple Health sleep metrics daily.",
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

    # ── Nutrition / KliK & YAP ────────────────────────────────────────────────

    @app.get("/api/nutrition/goals")
    async def uqa_get_goals(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        return _goals_for(user["user_id"])

    @app.post("/api/nutrition/goals")
    @app.put("/api/nutrition/goals")
    async def uqa_set_goals(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        body = await request.json()
        goals = _goals_for(user["user_id"])
        for k in ("daily_calories", "daily_protein", "daily_carbs", "daily_fat", "daily_fiber"):
            if k in body and body[k] is not None:
                goals[k] = body[k]
        _save_state(ext_state_path, state)
        return goals

    @app.get("/api/nutrition/diary")
    async def uqa_get_diary(
        date: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        date_key = (date or _date_str(0)).strip()[:10]
        return {"date": date_key, "meals": _get_diary(user["user_id"], date_key)}

    @app.post("/api/nutrition/diary")
    async def uqa_add_diary(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        body = await request.json()
        date_key = str(body.get("date") or _date_str(0)).strip()[:10]
        meal_type = str(body.get("meal_type") or "snacks").strip().lower()
        if meal_type not in {"breakfast", "lunch", "dinner", "snacks"}:
            meal_type = "snacks"
        item = {
            "id": str(body.get("id") or f"de-{uuid.uuid4().hex[:8]}"),
            "name": str(body.get("name") or "Tracked Meal"),
            "calories": float(body.get("calories") or 0),
            "protein": float(body.get("protein") or 0),
            "carbs": float(body.get("carbs") or 0),
            "fat": float(body.get("fat") or 0),
            "fiber": float(body.get("fiber") or 0),
            "quantity": body.get("quantity") or 1,
            "unit": body.get("unit") or "serving",
            "serving_description": body.get("serving_description") or body.get("serving"),
            "source": body.get("source") or "user_confirmed",
        }
        diary = _get_diary(user["user_id"], date_key)
        diary[meal_type].append(item)
        _save_state(ext_state_path, state)
        return {"success": True, "entry": item, "date": date_key, "meal_type": meal_type}

    @app.put("/api/nutrition/diary/{entry_id}")
    async def uqa_update_diary(
        entry_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        body = await request.json()
        user_diary = state.setdefault("diary_by_user", {}).setdefault(user["user_id"], {})
        for day_meals in user_diary.values():
            for slot_items in day_meals.values():
                for entry in slot_items:
                    if entry.get("id") == entry_id:
                        for f in ("name", "calories", "protein", "carbs", "fat", "fiber", "quantity", "unit", "serving_description"):
                            if f in body and body[f] is not None:
                                entry[f] = body[f]
                        _save_state(ext_state_path, state)
                        return {"success": True, "entry": entry}
        raise HTTPException(status_code=404, detail="Diary entry not found")

    @app.delete("/api/nutrition/diary/{entry_id}")
    async def uqa_delete_diary(
        entry_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        user_diary = state.setdefault("diary_by_user", {}).setdefault(user["user_id"], {})
        for day_meals in user_diary.values():
            for slot_items in day_meals.values():
                for idx, entry in enumerate(slot_items):
                    if entry.get("id") == entry_id:
                        slot_items.pop(idx)
                        _save_state(ext_state_path, state)
                        return {"success": True, "deleted": entry_id}
        return {"success": True, "deleted": entry_id}

    @app.get("/api/nutrition/summary")
    async def uqa_get_summary(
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
            "source_mode": "local_qa_diary",
        }

    @app.get("/api/nutrition/food-search")
    async def uqa_food_search(
        q: str = "",
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        term = q.strip().lower()
        items = [f for f in _FOOD_CATALOG if not term or term in f["name"].lower()] or _FOOD_CATALOG[:4]
        return {"results": items, "items": items}

    @app.post("/api/nutrition/scan-food")
    async def uqa_scan_food(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        inf_id = f"inf-qa-{uuid.uuid4().hex[:8]}"
        items = [dict(_FOOD_CATALOG[0]), dict(_FOOD_CATALOG[1])]
        payload = {
            "inference_id": inf_id,
            "items": items,
            "total": _sum_items(items),
            "filename": "klik_meal_scan.jpg",
            "content_type": "image/jpeg",
            "simulated_qa_inference": True,
            "source_mode": "simulated_qa_inference",
            "message": "Simulated local KliK server inference (native camera/ML Kit run on-device).",
            "timings": {"upload_to_backend_ms": 12, "upload_to_storage_ms": 8, "ai_ms": 95, "response_build_ms": 6},
        }
        state.setdefault("inferences", {})[inf_id] = payload
        _save_state(ext_state_path, state)
        return payload

    @app.post("/api/nutrition/parse-voice")
    async def uqa_parse_voice(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        body = await request.json()
        items = _parse_voice_items(str(body.get("text") or ""))
        return {
            "inference_id": f"inf-voice-{uuid.uuid4().hex[:8]}",
            "items": items,
            "total": _sum_items(items),
            "simulated_qa_inference": True,
            "source_mode": "simulated_qa_inference",
            "message": "Simulated YAP server voice parse (on-device iOS SFSpeechRecognizer transcripts fed to QA simulator).",
        }

    @app.post("/api/nutrition/inference/{inference_id}/feedback")
    async def uqa_inference_feedback(
        inference_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        body = await request.json()
        inf = state.setdefault("inferences", {}).setdefault(inference_id, {})
        inf["correction_text"] = str(body.get("correction_text") or "").strip()
        _save_state(ext_state_path, state)
        return {"success": True, "inference_id": inference_id}

    @app.post("/api/nutrition/inference/{inference_id}/rerun")
    async def uqa_inference_rerun(
        inference_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        inf = state.setdefault("inferences", {}).get(inference_id) or {}
        correction = str(inf.get("correction_text") or "")
        items = _parse_voice_items(correction) if correction else [dict(_FOOD_CATALOG[2])]
        updated = {
            "inference_id": inference_id,
            "items": items,
            "total": _sum_items(items),
            "simulated_qa_inference": True,
            "source_mode": "simulated_qa_inference",
            "message": "Simulated updated estimate after YAP correction.",
        }
        state["inferences"][inference_id] = updated
        _save_state(ext_state_path, state)
        return updated

    @app.post("/api/nutrition/meals")
    async def uqa_create_meal(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        body = await request.json()
        client_key = str(body.get("client_key") or "").strip()
        user_meals = state.setdefault("meals_by_user", {}).setdefault(uid, {})
        if client_key:
            for existing in user_meals.values():
                if existing.get("client_key") == client_key:
                    return existing
        date_key = str(body.get("date") or _date_str(0)).strip()[:10]
        meal_type = str(body.get("meal_type") or "lunch").strip().lower()
        if meal_type not in {"breakfast", "lunch", "dinner", "snacks"}:
            meal_type = "lunch"
        meal_id = f"meal-{uuid.uuid4().hex[:8]}"
        diary = _get_diary(uid, date_key)
        saved_items: List[Dict[str, Any]] = []
        for idx, it in enumerate(list(body.get("items") or [])):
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
            "client_key": client_key or uuid.uuid4().hex[:8],
            "date": date_key,
            "challenge_date": date_key,
            "meal_type": meal_type,
            "inference_id": body.get("inference_id"),
            "post_status": "unposted",
            "items": saved_items,
            "totals": totals,
            "challenge_slots": [],
            "reward_claims": [],
            "progress_changes": [],
        }
        user_meals[meal_id] = receipt
        _save_state(ext_state_path, state)
        return receipt

    @app.get("/api/nutrition/meals")
    async def uqa_list_meals(
        page: int = 1,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        meals = list(state.setdefault("meals_by_user", {}).setdefault(user["user_id"], {}).values())
        return {"meals": meals, "page": page, "has_more": False}

    @app.get("/api/nutrition/meals/{meal_id}")
    async def uqa_get_meal(
        meal_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        meal = state.setdefault("meals_by_user", {}).setdefault(user["user_id"], {}).get(meal_id)
        if not meal:
            raise HTTPException(status_code=404, detail="Meal not found")
        return meal

    @app.put("/api/nutrition/meals/{meal_id}")
    async def uqa_update_meal(
        meal_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        user_meals = state.setdefault("meals_by_user", {}).setdefault(user["user_id"], {})
        meal = user_meals.get(meal_id)
        if not meal:
            raise HTTPException(status_code=404, detail="Meal not found")
        body = await request.json()
        if "items" in body and isinstance(body["items"], list):
            meal["items"] = body["items"]
            meal["totals"] = _sum_items(meal["items"])
        _save_state(ext_state_path, state)
        return meal

    @app.delete("/api/nutrition/meals/{meal_id}")
    async def uqa_delete_meal(
        meal_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        user_meals = state.setdefault("meals_by_user", {}).setdefault(user["user_id"], {})
        user_meals.pop(meal_id, None)
        _save_state(ext_state_path, state)
        return {"success": True, "deleted": meal_id}

    @app.post("/api/nutrition/meals/{meal_id}/selfie")
    @app.post("/api/nutrition/meals/{meal_id}/post")
    async def uqa_post_meal_activity(
        meal_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        meal = state.setdefault("meals_by_user", {}).setdefault(user["user_id"], {}).get(meal_id)
        if meal:
            meal["post_status"] = "posted"
            _save_state(ext_state_path, state)
        return {"success": True, "meal_id": meal_id, "post_status": "posted"}

    @app.get("/api/nutrition/meal-activity/your-activity")
    async def uqa_your_meal_activity(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        meals = [
            m for m in state.setdefault("meals_by_user", {}).setdefault(user["user_id"], {}).values()
            if m.get("post_status") == "posted"
        ]
        return {"items": meals}

    @app.get("/api/nutrition/meal-activity/following")
    async def uqa_following_meal_activity(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        return {"items": []}

    @app.post("/api/nutrition/chat")
    @app.post("/api/nutrition/chat/image")
    async def uqa_chat(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        ctype = (request.headers.get("content-type") or "").lower()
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
            f"YAP estimate for **{summary_names}**: "
            f"{totals['calories']:.0f} kcal • {totals['protein']:.1f}g P • "
            f"{totals['carbs']:.1f}g C • {totals['fat']:.1f}g F (Simulated QA)."
        )
        chats = state.setdefault("chats_by_user", {}).setdefault(uid, {})
        conv = chats.setdefault(
            conv_id,
            {"conversation_id": conv_id, "title": content[:40] or "YAP Meal Chat", "updated_at": _iso_offset(), "messages": []},
        )
        conv["updated_at"] = _iso_offset()
        conv["messages"].append({"role": "user", "content": content, "created_at": _iso_offset()})
        conv["messages"].append({"role": "assistant", "content": reply, "created_at": _iso_offset()})
        _save_state(ext_state_path, state)
        return {
            "conversation_id": conv_id,
            "role": "assistant",
            "message": reply,
            "items": parsed_items,
            "total": totals,
            "simulated_qa_inference": True,
            "source_mode": "simulated_qa_inference",
        }

    @app.get("/api/nutrition/chat/history")
    async def uqa_chat_history(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        chats = list(state.setdefault("chats_by_user", {}).setdefault(user["user_id"], {}).values())
        return {
            "conversations": [
                {"id": c["conversation_id"], "conversation_id": c["conversation_id"], "title": c["title"], "updated_at": c["updated_at"]}
                for c in chats
            ]
        }

    @app.get("/api/nutrition/chat/history/{conversation_id}")
    async def uqa_chat_detail(
        conversation_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        conv = state.setdefault("chats_by_user", {}).setdefault(user["user_id"], {}).get(conversation_id)
        return conv or {"conversation_id": conversation_id, "messages": []}

    @app.post("/api/pattern-break/ai/chat")
    async def uqa_focus_switch_proxy(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        body = await request.json()
        prompt = str(body.get("message") or body.get("prompt") or "").strip()
        return {
            "reply": f"Breathe for 4 counts and reset your cue around '{prompt[:40]}'. Pick a 2-minute walk or glass of water.",
            "simulated_qa_inference": True,
            "source": "qa_local_simulated_proxy",
        }

    # ── Official Challenges (UCGE progress; running rewards disabled) ─────────

    @app.get("/api/challenges-v2/official/enrollments")
    async def uqa_challenge_enrollments(
        request: Request,
        status: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        base_url = str(request.base_url).rstrip("/")
        catalog = _base_challenges(base_url)
        user_enr = state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {})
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
    async def uqa_challenge_overview(
        challenge_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        base_url = str(request.base_url).rstrip("/")
        meta = _base_challenges(base_url).get(challenge_id)
        if not meta:
            raise HTTPException(status_code=404, detail="Challenge not found")
        enr = None
        if authorization:
            try:
                user = resolve_qa_user(authorization)
                enr = state.setdefault("enrollments_by_user", {}).get(user["user_id"], {}).get(challenge_id)
            except HTTPException:
                enr = None
        return {
            **meta,
            "is_joined": enr is not None and enr.get("enrollment_status") == "ACTIVE",
            "enrollment_id": enr.get("enrollment_id") if enr else None,
            "enrollment_status": enr.get("enrollment_status") if enr else None,
        }

    @app.post("/api/challenges-v2/official/{challenge_id}/join")
    async def uqa_challenge_join(
        challenge_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        base_url = str(request.base_url).rstrip("/")
        meta = _base_challenges(base_url).get(challenge_id)
        if not meta:
            raise HTTPException(status_code=404, detail="Challenge not found")
        user_enr = state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {})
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
        _save_state(ext_state_path, state)
        return {**meta, **enr}

    @app.get("/api/challenges-v2/official/{challenge_id}/progress")
    async def uqa_challenge_progress(
        challenge_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        base_url = str(request.base_url).rstrip("/")
        meta = _base_challenges(base_url).get(challenge_id)
        if not meta:
            raise HTTPException(status_code=404, detail="Challenge not found")
        enr = state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {}).get(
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
        return {**meta, **enr, "challenge_id": challenge_id, "timezone": "Asia/Kolkata", "last_synced_at": _iso_offset(), "days": days}

    @app.get("/api/challenges-v2/official/{challenge_id}/rewards")
    async def uqa_challenge_rewards(
        challenge_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        running_reward_disabled = "run" in challenge_id.lower()
        return {
            "challenge_id": challenge_id,
            "enrollment_id": f"enr-{challenge_id}",
            "is_reward_enabled": not running_reward_disabled,
            "silver_per_gold": 1000,
            "total_earned_silver": 500 if not running_reward_disabled else 0,
            "total_earned_xp": 150 if not running_reward_disabled else 0,
            "earned_claims": [],
            "upcoming_rewards": [] if running_reward_disabled else [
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
    async def uqa_challenge_checkin(
        challenge_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        user_enr = state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {})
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
        _save_state(ext_state_path, state)
        return {"success": True, **enr}

    @app.post("/api/challenges-v2/official/{challenge_id}/quit")
    async def uqa_challenge_quit(
        challenge_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        enr = state.setdefault("enrollments_by_user", {}).setdefault(user["user_id"], {}).get(challenge_id)
        if enr:
            enr["status"] = "ABORTED"
            enr["enrollment_status"] = "ABORTED"
            _save_state(ext_state_path, state)
        return {"success": True, "challenge_id": challenge_id, "status": "ABORTED"}

    @app.get("/api/v1/challenges")
    async def uqa_v1_challenges(authorization: Optional[str] = Header(default=None)):
        if authorization:
            try:
                resolve_qa_user(authorization)
            except HTTPException:
                pass
        return []

    @app.get("/api/v1/challenges/enrollments")
    async def uqa_v1_challenge_enrollments(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        return []

    # ── Wallet, Silver Club & Notifications/Push Registry (No Real Delivery) ─

    @app.get("/api/wallet/transactions")
    async def uqa_wallet_transactions(
        offset: int = 0,
        limit: int = 20,
        denomination: Optional[str] = None,
        flow: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        items = list(state.setdefault("wallet_tx_by_user", {}).get(user["user_id"], []))
        if denomination:
            d_up = denomination.strip().upper()
            items = [i for i in items if i.get("coin_denomination") == d_up]
        if flow:
            f_up = flow.strip().upper()
            items = [i for i in items if i.get("flow") == f_up]
        return {"items": items[offset : offset + limit], "total": len(items), "limit": limit, "offset": offset}

    @app.get("/api/wallet/silver-club/progress")
    @app.post("/api/wallet/silver-club/sync")
    async def uqa_silver_club(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        return {"meal_days": 4, "active_days_28": 8, "consistency_earned": True, "longest_active_streak": 4, "silver_per_gold": 1000}

    @app.get("/api/wallet/conversion")
    async def uqa_wallet_conversion(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        return {"silver_per_gold": 1000, "inr_per_gold": 1, "currency_version": 2}

    @app.get("/api/v1/gamification/summary")
    async def uqa_gamification_summary(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        g = state.setdefault("gamification_by_user", {}).setdefault(
            user["user_id"],
            {"available_balance": 200, "lifetime_points": 200, "active_streak_days": 2, "transactions": []},
        )
        return {"available_balance": g["available_balance"], "lifetime_points": g["lifetime_points"], "active_streak_days": g["active_streak_days"], "recent_transactions": g["transactions"][:10]}

    @app.get("/api/users-v2/notifications")
    async def uqa_notifications(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        items = list(state.setdefault("notifications_by_user", {}).get(user["user_id"], []))
        return {"notifications": items, "items": items, "unread_count": sum(1 for n in items if not n.get("is_read"))}

    @app.put("/api/users-v2/notifications/{notification_id}/read")
    @app.patch("/api/notifications/{notification_id}/read")
    async def uqa_read_notification(
        notification_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        items = state.setdefault("notifications_by_user", {}).get(user["user_id"], [])
        for n in items:
            if n.get("id") == notification_id:
                n["is_read"] = True
        _save_state(ext_state_path, state)
        return {"success": True, "id": notification_id}

    @app.put("/api/users-v2/notifications/read-all")
    async def uqa_read_all_notifications(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        items = state.setdefault("notifications_by_user", {}).get(user["user_id"], [])
        for n in items:
            n["is_read"] = True
        _save_state(ext_state_path, state)
        return {"success": True}

    @app.post("/api/push/register")
    async def uqa_push_register(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        body = await request.json()
        tok = str(body.get("token") or "").strip()
        platform = str(body.get("platform") or "ios").strip()
        prev_uid = None
        registry = state.setdefault("push_tokens_by_device", {})
        if tok in registry and registry[tok].get("user_id") != user["user_id"]:
            prev_uid = registry[tok].get("user_id")
        if tok:
            registry[tok] = {"user_id": user["user_id"], "platform": platform, "updated_at": _iso_offset()}
            _save_state(ext_state_path, state)
        return {"success": True, "reassigned": prev_uid is not None, "remote_dispatch_disabled": True}

    @app.delete("/api/push/unregister")
    async def uqa_push_unregister(
        token: Optional[str] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        registry = state.setdefault("push_tokens_by_device", {})
        if token and token in registry and registry[token].get("user_id") == user["user_id"]:
            registry.pop(token, None)
        elif not token:
            for k in [k for k, v in registry.items() if v.get("user_id") == user["user_id"]]:
                registry.pop(k, None)
        _save_state(ext_state_path, state)
        return {"success": True}
