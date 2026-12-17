"""Isolated development-only unified QA backend extensions.

Supports physical iPhone walkthrough Journeys A-E against
`Health-Tribe-App-device-qa/qa_server/run_qa_backend.py` without touching live
AWS, Shopify, Razorpay, real notifications, Gemini keys, or interactive founder
baseline files (`qa_commerce_state.json`, `qa_health_state.json`,
`qa_forme_demo.json`, `qa_device_uat.db`, or partner demo state).
"""
from __future__ import annotations

import base64
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional
import uuid

import httpx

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


_DETERMINISTIC_FOOD_RULES: List[Dict[str, Any]] = [
    {"aliases": ("besan ki roti", "besan roti", "missi roti", "बेसन की रोटी", "बेसन रोटी", "मिस्सी रोटी"), "name": "Besan ki Roti", "unit": "piece", "plural": "pieces", "cal": 140.0, "p": 5.5, "c": 21.0, "f": 3.5, "fb": 3.2},
    {"aliases": ("bajra roti", "jowar roti", "makki roti", "jowar bhakri", "nachni bhakri", "bhakri", "बाजरे की रोटी", "ज्वार की रोटी", "मक्की की रोटी", "भाकरी"), "name": "Millet Roti / Bhakri", "unit": "piece", "plural": "pieces", "cal": 130.0, "p": 3.8, "c": 24.0, "f": 2.0, "fb": 3.5},
    {"aliases": ("whole wheat roti", "gehu ki roti", "roti", "rotis", "chapati", "chapatis", "chapatti", "phulka", "रोटी", "रोटियाँ", "रोटियां", "चपाती", "फुल्का"), "name": "Whole Wheat Roti", "unit": "piece", "plural": "pieces", "cal": 120.0, "p": 3.6, "c": 22.0, "f": 1.8, "fb": 2.7},
    {"aliases": ("aloo paratha", "paratha", "parathas", "पराठा", "पराठे"), "name": "Paratha", "unit": "piece", "plural": "pieces", "cal": 260.0, "p": 6.0, "c": 36.0, "f": 10.0, "fb": 3.0},
    {"aliases": ("tadka dal", "moong dal", "masoor dal", "toor dal", "daal", "dal", "lentil", "दाल", "तड़का दाल", "मूंग दाल", "मसूर दाल"), "name": "Dal", "unit": "bowl", "plural": "bowls", "cal": 190.0, "p": 11.0, "c": 26.0, "f": 4.5, "fb": 6.0},
    {"aliases": ("gavar ki sabji", "gavar ki sabzi", "gavar sabji", "gavar sabzi", "gawar sabji", "gawar ki sabji", "gavar phali", "gavar", "cluster beans", "गवार की सब्जी", "गवार सब्जी", "ग्वार फली"), "name": "Gavar Sabji (Cluster Beans)", "unit": "katori", "plural": "katoris", "cal": 130.0, "p": 4.2, "c": 16.0, "f": 5.2, "fb": 5.0},
    {"aliases": ("bhindi", "भिंडी"), "name": "Bhindi Sabji (Okra)", "unit": "katori", "plural": "katoris", "cal": 140.0, "p": 3.5, "c": 15.0, "f": 7.5, "fb": 4.8},
    {"aliases": ("kanda poha", "poha", "पोहा", "कांदा पोहा"), "name": "Vegetable Poha", "unit": "bowl", "plural": "bowls", "cal": 250.0, "p": 5.0, "c": 45.0, "f": 5.0, "fb": 3.0},
    {"aliases": ("black coffee", "ब्लैक कॉफी", "ब्लैक कॉफ़ी"), "name": "Black Coffee", "unit": "cup", "plural": "cups", "cal": 5.0, "p": 0.3, "c": 0.8, "f": 0.0, "fb": 0.0},
    {"aliases": ("filter coffee", "coffee", "कॉफी", "कॉफ़ी"), "name": "Coffee", "unit": "cup", "plural": "cups", "cal": 55.0, "p": 2.0, "c": 5.5, "f": 2.5, "fb": 0.0},
    {"aliases": ("masala chai", "chai", "tea", "चाय", "मसाला चाय"), "name": "Tea / Chai", "unit": "cup", "plural": "cups", "cal": 80.0, "p": 2.5, "c": 10.0, "f": 3.0, "fb": 0.0},
    {"aliases": ("banana", "bananas", "kela", "केला", "केले"), "name": "Banana", "unit": "piece", "plural": "pieces", "cal": 105.0, "p": 1.3, "c": 27.0, "f": 0.4, "fb": 3.1},
    {"aliases": ("boiled egg", "boiled eggs", "eggs", "egg", "anda", "ande", "अंडा", "अंडे", "उबले अंडे"), "name": "Boiled Eggs", "unit": "egg", "plural": "eggs", "cal": 78.0, "p": 6.3, "c": 0.6, "f": 5.3, "fb": 0.0},
    {"aliases": ("masala oats", "oatmeal", "oats bowl", "oats", "ओट्स", "मसाला ओट्स"), "name": "Masala Oats Bowl", "unit": "bowl", "plural": "bowls", "cal": 240.0, "p": 8.5, "c": 38.0, "f": 5.5, "fb": 6.2},
    {"aliases": ("palak paneer", "paneer bowl", "paneer", "पनीर", "पालक पनीर"), "name": "Paneer Dish", "unit": "bowl", "plural": "bowls", "cal": 320.0, "p": 18.0, "c": 10.0, "f": 23.0, "fb": 2.0},
    {"aliases": ("quinoa", "क्विनोआ"), "name": "Quinoa Bowl", "unit": "bowl", "plural": "bowls", "cal": 220.0, "p": 8.0, "c": 39.0, "f": 3.5, "fb": 5.0},
    {"aliases": ("brown rice", "chawal", "rice", "चावल"), "name": "Cooked Rice", "unit": "bowl", "plural": "bowls", "cal": 210.0, "p": 4.5, "c": 45.0, "f": 1.0, "fb": 1.2},
    {"aliases": ("khichdi", "खिचड़ी"), "name": "Moong Dal Khichdi", "unit": "bowl", "plural": "bowls", "cal": 310.0, "p": 11.5, "c": 52.0, "f": 6.0, "fb": 5.5},
    {"aliases": ("masala dosa", "dosa", "डोसा", "मसाला डोसा"), "name": "Dosa", "unit": "piece", "plural": "pieces", "cal": 290.0, "p": 6.5, "c": 42.0, "f": 10.0, "fb": 3.2},
    {"aliases": ("idli", "idlis", "इडली"), "name": "Idli", "unit": "piece", "plural": "pieces", "cal": 65.0, "p": 2.5, "c": 13.0, "f": 0.4, "fb": 1.0},
    {"aliases": ("curd", "dahi", "yogurt", "दही"), "name": "Dahi (Curd)", "unit": "bowl", "plural": "bowls", "cal": 110.0, "p": 6.0, "c": 8.0, "f": 5.5, "fb": 0.0},
    {"aliases": ("raita", "रायता"), "name": "Raita", "unit": "katori", "plural": "katoris", "cal": 95.0, "p": 4.5, "c": 7.0, "f": 4.8, "fb": 0.5},
    {"aliases": ("chutney", "चटनी"), "name": "Chutney", "unit": "tbsp", "plural": "tbsp", "cal": 35.0, "p": 0.8, "c": 4.5, "f": 1.5, "fb": 1.0},
    {"aliases": ("moong dal chilla", "chilla", "चीला"), "name": "Moong Dal Chilla", "unit": "piece", "plural": "pieces", "cal": 145.0, "p": 7.0, "c": 19.0, "f": 4.2, "fb": 3.0},
    {"aliases": ("milk", "doodh", "दूध"), "name": "Milk", "unit": "glass", "plural": "glasses", "cal": 145.0, "p": 7.8, "c": 12.0, "f": 7.5, "fb": 0.0},
    {"aliases": ("apple", "seb", "सेब"), "name": "Apple", "unit": "piece", "plural": "pieces", "cal": 95.0, "p": 0.5, "c": 25.0, "f": 0.3, "fb": 4.4},
    {"aliases": ("chicken", "grilled chicken", "चिकन"), "name": "Grilled Chicken", "unit": "serving", "plural": "servings", "cal": 260.0, "p": 38.0, "c": 0.0, "f": 10.0, "fb": 0.0},
    {"aliases": ("mixed veg sabji", "mixed vegetable sabji", "sabzi", "sabji", "subzi", "सब्ज़ी", "सब्जी"), "name": "Mixed Veg Sabzi", "unit": "katori", "plural": "katoris", "cal": 150.0, "p": 4.0, "c": 18.0, "f": 7.0, "fb": 4.5},
    {"aliases": ("bcaa",), "name": "FORME BCAA Hydration Drink", "unit": "serving", "plural": "servings", "cal": 25.0, "p": 5.0, "c": 1.0, "f": 0.0, "fb": 0.0},
    {"aliases": ("protein bar",), "name": "FORME Cocoa Almond Protein Bar", "unit": "bar", "plural": "bars", "cal": 210.0, "p": 20.0, "c": 18.0, "f": 7.0, "fb": 5.0},
    {"aliases": ("whey", "protein shake"), "name": "Whey Protein Shake", "unit": "scoop", "plural": "scoops", "cal": 125.0, "p": 24.0, "c": 3.0, "f": 1.5, "fb": 0.5},
]


_DEVANAGARI_DIGITS = str.maketrans("०१२३४५६७८९", "0123456789")


def _token_present(haystack: str, term: str) -> bool:
    import re
    pattern = rf"(?:^|[\s,।|.+&!?'\"\-()])({re.escape(term)})(?=$|[\s,।|.+&!?'\"\-()])"
    return re.search(pattern, haystack, flags=re.IGNORECASE) is not None


def _extract_clause_quantity(clause: str) -> tuple[float, bool]:
    import re
    c = f" {clause.translate(_DEVANAGARI_DIGITS).lower().strip()} "
    if " one and a half " in c or " one & a half " in c or " dedh " in c or " डेढ़ " in c:
        return 1.5, True
    if " two and a half " in c or " dhai " in c or " ढाई " in c:
        return 2.5, True
    if " half " in c or " aadha " in c or " aadhi " in c or " 1/2 " in c or " आधा " in c or " आधी " in c or " आधे " in c:
        return 0.5, True
    if " quarter " in c or " 1/4 " in c or " चौथाई " in c or " पाव " in c:
        return 0.25, True
    num_m = re.search(r"(?:^|\s)(\d+(?:\.\d+)?)(?=$|\s)", c)
    if num_m:
        val = float(num_m.group(1))
        if 0.05 <= val <= 50:
            return val, True
    words = {
        "one": 1.0, "ek": 1.0, "single": 1.0, "एक": 1.0,
        "two": 2.0, "do": 2.0, "couple": 2.0, "double": 2.0, "दो": 2.0,
        "three": 3.0, "teen": 3.0, "तीन": 3.0,
        "four": 4.0, "char": 4.0, "चार": 4.0,
        "five": 5.0, "paanch": 5.0, "पांच": 5.0, "पाँच": 5.0,
        "six": 6.0, "chhe": 6.0, "छह": 6.0,
    }
    for w, val in words.items():
        if _token_present(c, w):
            return val, True
    if any(u in c for u in ("katori", "कटोरी", "bowl", "cup", "कप", "glass", "गिलास", "plate", "प्लेट", "piece", "pieces", "scoop")):
        return 1.0, True
    return 1.0, False


def _parse_voice_items_structured(
    text: str,
    previous_items: Optional[List[Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    import re

    raw = (text or "").strip()
    lower = raw.lower()
    if not raw:
        return {
            "error": "no_food_detected",
            "items": [],
            "message": "Voice text was empty. Please describe what you ate.",
        }

    if previous_items:
        clean_prev = [dict(it) for it in previous_items if isinstance(it, dict)]
        if clean_prev:
            if any(k in lower for k in ("ate half", "half portion", "half of it", "आधा", "आधी")) or lower in ("half", "aadha"):
                scaled = []
                for it in clean_prev:
                    copy = dict(it)
                    for k in ("calories", "protein", "carbs", "fat", "fiber", "quantity"):
                        if copy.get(k) is not None:
                            copy[k] = round(float(copy[k]) * 0.5, 1)
                    copy["serving_description"] = f"0.5x ({copy.get('serving_description') or 'portion'})"
                    scaled.append(copy)
                return {"items": scaled, "clarification_question": None, "edited": True}

            rem_m = re.match(r"^(?:remove|delete|no|drop|without|hatao|hatado|nahi)\s+(.+)$", lower)
            if rem_m:
                target = rem_m.group(1).strip()
                kept = [it for it in clean_prev if target not in str(it.get("name", "")).lower()]
                if kept and len(kept) < len(clean_prev):
                    return {"items": kept, "clarification_question": None, "edited": True}

            hi_rem_m = re.match(r"^(.+?)\s+(?:हटाओ|हटा दो|नहीं खाया)$", raw.strip())
            if hi_rem_m:
                target_hi = hi_rem_m.group(1).strip().lower()
                alias_terms = {target_hi}
                for rule in _DETERMINISTIC_FOOD_RULES:
                    if any(a.lower() == target_hi for a in rule["aliases"]):
                        alias_terms.add(rule["name"].lower())
                        alias_terms.update(a.lower() for a in rule["aliases"])
                kept = [
                    it for it in clean_prev
                    if not any(t in str(it.get("name", "")).lower() for t in alias_terms)
                ]
                if kept and len(kept) < len(clean_prev):
                    return {"items": kept, "clarification_question": None, "edited": True}

    # Normalize compound fractions before clause splitting on "and" / "और"
    normalized_raw = raw.translate(_DEVANAGARI_DIGITS)
    normalized_raw = re.sub(r"\bone\s+and\s+a\s+half\b", "1.5", normalized_raw, flags=re.IGNORECASE)
    normalized_raw = re.sub(r"\btwo\s+and\s+a\s+half\b", "2.5", normalized_raw, flags=re.IGNORECASE)
    normalized_raw = re.sub(r"\bthree\s+and\s+a\s+half\b", "3.5", normalized_raw, flags=re.IGNORECASE)
    # Strip sentence-ending Devanagari danda or English period at end without removing spaces
    normalized_raw = re.sub(r"[।.]+$", "", normalized_raw).strip()

    clauses = [
        c.strip()
        for c in re.split(
            r"\s*(?:,|।|\band\b|\baur\b|\bwith\b|\+|&|और|तथा)\s*",
            normalized_raw,
            flags=re.IGNORECASE,
        )
        if c.strip()
    ]
    if not clauses:
        clauses = [normalized_raw]

    # Drop negated correction prefixes like "Actually दो रोटी नहीं, एक रोटी खाई थी"
    filtered_clauses: List[str] = []
    for idx, c in enumerate(clauses):
        is_negated_clause = (
            idx + 1 < len(clauses)
            and re.search(r"(?:^|\s)(?:नहीं|नही|nahi|nahin|not)(?=$|\s)", c, flags=re.IGNORECASE) is not None
        )
        if is_negated_clause:
            continue
        filtered_clauses.append(c)

    items: List[Dict[str, Any]] = []
    seen_ids: set[str] = set()
    ambiguous_items: List[str] = []

    for clause in filtered_clauses:
        clause_lower = clause.lower()
        qty, explicit_qty = _extract_clause_quantity(clause_lower)
        # Longest matching alias wins so regional/specific names (e.g. "besan ki roti",
        # "gavar sabji") are NEVER silently substituted by generic "roti" or "sabji".
        best_rule = None
        best_alias_len = -1
        for rule in _DETERMINISTIC_FOOD_RULES:
            for alias in rule["aliases"]:
                if _token_present(clause_lower, alias) and len(alias) > best_alias_len:
                    best_alias_len = len(alias)
                    best_rule = rule
        if best_rule is not None:
            rule = best_rule
            item_key = f"{rule['name'].lower()}::{qty}"
            if item_key in seen_ids:
                continue
            seen_ids.add(item_key)
            unit_label = rule["unit"] if qty <= 1.0 + 1e-6 else rule["plural"]
            qty_str = f"{int(qty)}" if abs(qty - round(qty)) < 0.01 else f"{qty:.1f}"
            if "katori" in clause_lower or "कटोरी" in clause_lower:
                unit_label = "katori" if qty <= 1.0 + 1e-6 else "katoris"
            items.append({
                "id": f"qa-food-{len(items) + 1}",
                "name": rule["name"],
                "calories": round(rule["cal"] * qty, 1),
                "protein": round(rule["p"] * qty, 1),
                "carbs": round(rule["c"] * qty, 1),
                "fat": round(rule["f"] * qty, 1),
                "fiber": round(rule["fb"] * qty, 1),
                "quantity": qty,
                "unit": unit_label,
                "serving_description": f"{qty_str} {unit_label}",
                "confidence": "high" if explicit_qty else "medium",
                "source": "qa_deterministic_parser",
            })
            if not explicit_qty:
                ambiguous_items.append(rule["name"])
        elif items and (
            explicit_qty
            or any(u in clause_lower for u in ("sabji", "sabzi", "roti", "bhakri", "dal", "daal", "poha", "khichdi", "paratha", "chilla", "dosa", "bhaji", "curry", "raita", "chutney", "रॉटी", "सब्जी", "सब्ज़ी", "दाल"))
        ):
            # Never silently omit a food clause alongside other food items even if unseen.
            clean_dish = clause.strip().title()
            unit_label = "katori" if "katori" in clause_lower or "कटोरी" in clause_lower else "serving"
            qty_str = f"{int(qty)}" if abs(qty - round(qty)) < 0.01 else f"{qty:.1f}"
            items.append({
                "id": f"qa-food-{len(items) + 1}",
                "name": clean_dish,
                "calories": round(130.0 * qty, 1),
                "protein": round(4.0 * qty, 1),
                "carbs": round(16.0 * qty, 1),
                "fat": round(5.0 * qty, 1),
                "fiber": round(3.0 * qty, 1),
                "quantity": qty,
                "unit": unit_label,
                "serving_description": f"{qty_str} {unit_label} (estimated)",
                "confidence": "low",
                "source": "qa_deterministic_parser",
            })
            ambiguous_items.append(clean_dish)

    if previous_items and items and (
        lower.startswith(("actually", "make ", "change ", "instead", "add "))
        or any(w in raw for w in ("नहीं", "बदल", "कम कर", "ज्यादा"))
    ):
        if lower.startswith("add "):
            existing = [dict(p) for p in previous_items if isinstance(p, dict)]
            items = existing + items
        elif any(k in lower for k in ("make ", "actually", "instead", "change ")) or "नहीं" in raw:
            new_names = {str(it["name"]).lower() for it in items}
            retained = [
                dict(p) for p in previous_items
                if isinstance(p, dict) and str(p.get("name", "")).lower() not in new_names
            ]
            if retained and not lower.startswith("instead"):
                items = retained + items

    if not items:
        return {
            "error": "no_food_detected",
            "items": [],
            "message": f"No food items detected in \"{raw}\". Please say or type a dish and quantity (e.g., \"two rotis and a bowl of dal\").",
        }

    clarification = (
        f"Assumed 1 standard serving for {ambiguous_items[0]} — let me know if you had a different quantity."
        if ambiguous_items and any(w in lower for w in ("some", "little", "few", "plate"))
        else None
    )
    return {
        "items": items,
        "clarification_question": clarification,
    }


def _parse_voice_items(text: str) -> List[Dict[str, Any]]:
    res = _parse_voice_items_structured(text)
    return list(res.get("items") or [])


def _resolve_gemini_api_key() -> str:
    env_key = (os.environ.get("GEMINI_API_KEY") or "").strip()
    if env_key:
        return env_key
    if os.environ.get("PYTEST_CURRENT_TEST") or os.environ.get("HT_DISABLE_DOTENV_GEMINI") == "1":
        return ""
    qa_repo_root = Path(__file__).resolve().parents[2]
    candidate_paths = [
        qa_repo_root / "canonical_repositories" / "backend" / ".env",
        qa_repo_root / "canonical_repositories" / "backend" / "core" / ".env",
        Path.home() / ".config" / "healthtribe" / "qa.env",
    ]
    for env_path in candidate_paths:
        try:
            if not env_path.is_file():
                continue
            for raw_line in env_path.read_text(encoding="utf-8").splitlines():
                line = raw_line.strip()
                if not line or line.startswith("#"):
                    continue
                if line.startswith("export "):
                    line = line[7:].strip()
                if "=" not in line:
                    continue
                name, val = line.split("=", 1)
                if name.strip() == "GEMINI_API_KEY":
                    parsed = val.strip().strip('"').strip("'")
                    if parsed:
                        return parsed
        except Exception:
            continue
    return ""


class _RestGeminiResponse:
    def __init__(self, text: str) -> None:
        self.text = text


class _RestGeminiModels:
    def __init__(self, api_key: str) -> None:
        self._api_key = api_key

    def generate_content(
        self,
        *,
        model: str,
        contents: Any,
        system_instruction: Optional[str] = None,
    ) -> _RestGeminiResponse:
        if isinstance(contents, str):
            norm_contents = [{"role": "user", "parts": [{"text": contents}]}]
        else:
            norm_contents = contents
        payload: Dict[str, Any] = {"contents": norm_contents}
        if system_instruction:
            payload["systemInstruction"] = {"parts": [{"text": system_instruction}]}
        resp = httpx.post(
            f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent",
            headers={"x-goog-api-key": self._api_key, "Content-Type": "application/json"},
            json=payload,
            timeout=30.0,
        )
        resp.raise_for_status()
        data = resp.json()
        candidates = data.get("candidates") or []
        parts = (((candidates[0] if candidates else {}).get("content") or {}).get("parts")) or []
        text_chunks = [str(p.get("text") or "") for p in parts if isinstance(p, dict) and p.get("text")]
        return _RestGeminiResponse("\n".join(text_chunks).strip())


class _RestGeminiClient:
    def __init__(self, api_key: str) -> None:
        self.models = _RestGeminiModels(api_key)


def _gemini_live_client():
    key = _resolve_gemini_api_key()
    if not key:
        return None
    return _RestGeminiClient(key)


_QA_SCAN_FOOD_PROMPT = """Analyze this food image and return ONLY a valid JSON object with this exact structure:
{
  "items": [
    {"name": "food name", "calories": 0, "protein": 0, "carbs": 0, "fat": 0, "fiber": 0, "serving_description": "e.g. 1 medium bowl (~220 g)", "confidence": "high"|"medium"|"low"}
  ],
  "total": {"calories": 0, "protein": 0, "carbs": 0, "fat": 0, "fiber": 0},
  "clarification_question": null
}
Rules:
- Identify each distinct food item visible in the image.
- Estimate ACTUAL visible portion; do NOT assume a generic 100 g serving.
- Never return only "1 serving" when bowl, cup, glass, piece, grams, or ml can be estimated.
- If this image is an empty bowl/plate/cup, blank, blurred, or NOT food, NEVER invent food: return exactly {"error": "not_food"}.
- Return ONLY valid JSON."""


_QA_CHAT_SYSTEM_PROMPT = """You are a nutrition and health AI assistant for The Health Tribe platform (YAP).
RULES:
- Help with food and nutrition questions, meal logging edits, diet planning, and healthy eating.
- Preserve prior meal & conversation context accurately. Never invent random food items.
- Do NOT diagnose or prescribe medical treatments.
- Keep responses concise, helpful, and focused on Health Tribe nutrition/wellness."""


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
        food_nested = body.get("food_item") if isinstance(body.get("food_item"), dict) else {}
        client_entry_id = str(body.get("client_entry_id") or body.get("entry_id") or body.get("id") or "").strip()
        item_id = client_entry_id or f"de-{uuid.uuid4().hex[:8]}"
        diary = _get_diary(user["user_id"], date_key)
        # Idempotently avoid duplicate diary entries on client retry
        if client_entry_id:
            for existing in diary[meal_type]:
                if str(existing.get("id") or "") == client_entry_id or str(existing.get("client_entry_id") or "") == client_entry_id:
                    return {"success": True, "entry": existing, "date": date_key, "meal_type": meal_type, "idempotent_replay": True}
        item = {
            "id": item_id,
            **({"client_entry_id": client_entry_id} if client_entry_id else {}),
            "name": str(food_nested.get("name") or body.get("name") or "Tracked Meal"),
            "calories": float(food_nested.get("calories") if food_nested.get("calories") is not None else (body.get("calories") or 0)),
            "protein": float(food_nested.get("protein") if food_nested.get("protein") is not None else (body.get("protein") or 0)),
            "carbs": float(food_nested.get("carbs") if food_nested.get("carbs") is not None else (body.get("carbs") or 0)),
            "fat": float(food_nested.get("fat") if food_nested.get("fat") is not None else (body.get("fat") or 0)),
            "fiber": float(food_nested.get("fiber") if food_nested.get("fiber") is not None else (body.get("fiber") or 0)),
            "quantity": food_nested.get("quantity") if food_nested.get("quantity") is not None else (body.get("quantity") or 1),
            "unit": food_nested.get("unit") or body.get("unit") or "serving",
            "serving_description": food_nested.get("serving_description") or body.get("serving_description") or body.get("serving"),
            "icon": food_nested.get("icon") or body.get("icon"),
            "source": body.get("source") or food_nested.get("source") or "user_confirmed",
        }
        diary[meal_type].append(item)
        _save_state(ext_state_path, state)
        return {"success": True, "entry": item, "date": date_key, "meal_type": meal_type}

    @app.get("/api/nutrition/saved-meals")
    async def uqa_list_saved_meals(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        meals = list(state.setdefault("saved_meals_by_user", {}).get(user["user_id"], {}).values())
        return {"items": meals}

    @app.post("/api/nutrition/saved-meals")
    async def uqa_upsert_saved_meal(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        body = await request.json()
        meal_id = str(body.get("id") or f"sm-{uuid.uuid4().hex[:8]}").strip()
        user_meals = state.setdefault("saved_meals_by_user", {}).setdefault(uid, {})
        record = {
            **body,
            "id": meal_id,
            "account_id": uid,
            "updated_at": _iso_offset(),
        }
        user_meals[meal_id] = record
        _save_state(ext_state_path, state)
        return {"success": True, "meal": record}

    @app.delete("/api/nutrition/saved-meals/{meal_id}")
    async def uqa_delete_saved_meal(
        meal_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        user_meals = state.setdefault("saved_meals_by_user", {}).setdefault(uid, {})
        removed = user_meals.pop(meal_id, None) is not None
        if removed:
            _save_state(ext_state_path, state)
        return {"success": removed, "id": meal_id}

    @app.get("/api/nutrition/meal-plans")
    async def uqa_list_meal_plans(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        plans = list(state.setdefault("meal_plans_by_user", {}).get(user["user_id"], {}).values())
        return {"items": plans}

    @app.post("/api/nutrition/meal-plans")
    async def uqa_upsert_meal_plan(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        body = await request.json()
        plan_id = str(body.get("plan_id") or f"mp-{uuid.uuid4().hex[:8]}").strip()
        incoming_ver = int(body.get("version") or 1)
        user_plans = state.setdefault("meal_plans_by_user", {}).setdefault(uid, {})
        existing = user_plans.get(plan_id)
        if existing and int(existing.get("version") or 1) > incoming_ver:
            raise HTTPException(
                status_code=409,
                detail=f"Stale meal plan version ({incoming_ver} < {existing.get('version')}); reconcile remote version first.",
            )
        record = {
            **body,
            "plan_id": plan_id,
            "account_id": uid,
            "version": incoming_ver,
            "sync_state": "synced",
            "updated_at": _iso_offset(),
        }
        user_plans[plan_id] = record
        _save_state(ext_state_path, state)
        return {"success": True, "plan": record}

    @app.get("/api/nutrition/grocery-lists")
    async def uqa_list_grocery_lists(
        plan_id: Optional[str] = None,
        plan_version: Optional[int] = None,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        lists = list(state.setdefault("grocery_lists_by_user", {}).get(user["user_id"], {}).values())
        if plan_id:
            lists = [it for it in lists if str(it.get("plan_id") or "") == plan_id]
        if plan_version is not None:
            lists = [it for it in lists if int(it.get("plan_version") or 1) == plan_version]
        return {"items": lists}

    @app.post("/api/nutrition/grocery-lists")
    async def uqa_upsert_grocery_list(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        body = await request.json()
        plan_id = str(body.get("plan_id") or f"gl-{uuid.uuid4().hex[:8]}").strip()
        plan_version = int(body.get("plan_version") or 1)
        storage_key = f"{plan_id}:v{plan_version}"
        user_lists = state.setdefault("grocery_lists_by_user", {}).setdefault(uid, {})
        record = {
            **body,
            "plan_id": plan_id,
            "plan_version": plan_version,
            "account_id": uid,
            "sync_state": "synced",
            "updated_at": _iso_offset(),
        }
        user_lists[storage_key] = record
        _save_state(ext_state_path, state)
        return {"success": True, "grocery_list": record}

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
        catalog_hits = [f for f in _FOOD_CATALOG if not term or term in f["name"].lower()]
        rule_hits: List[Dict[str, Any]] = []
        if term:
            seen_names = {c["name"].lower() for c in catalog_hits}
            for rule in _DETERMINISTIC_FOOD_RULES:
                if rule["name"].lower() in seen_names:
                    continue
                if term in rule["name"].lower() or any(term in a for a in rule["aliases"]):
                    seen_names.add(rule["name"].lower())
                    rule_hits.append({
                        "id": f"rule-{rule['name'].lower().replace(' ', '-')}",
                        "name": rule["name"],
                        "calories": rule["cal"],
                        "protein": rule["p"],
                        "carbs": rule["c"],
                        "fat": rule["f"],
                        "fiber": rule["fb"],
                        "quantity": 1,
                        "unit": rule["unit"],
                        "serving_description": f"1 {rule['unit']}",
                        "source": "qa_food_search",
                    })
        items = catalog_hits + rule_hits if term else _FOOD_CATALOG
        return {"results": items[:12], "items": items[:12]}

    @app.post("/api/nutrition/scan-food")
    async def uqa_scan_food(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        inf_id = f"inf-qa-{uuid.uuid4().hex[:8]}"
        image_bytes = b""
        content_type = "image/jpeg"
        filename = "klik_meal_scan.jpg"
        try:
            form = await request.form()
            up = form.get("image")
            if up is not None and hasattr(up, "read"):
                image_bytes = await up.read()
                content_type = getattr(up, "content_type", None) or "image/jpeg"
                filename = getattr(up, "filename", None) or "klik_meal_scan.jpg"
        except Exception:
            image_bytes = await request.body()

        if len(image_bytes) < 64:
            return {
                "error": "not_food",
                "items": [],
                "total": _sum_items([]),
                "inference_id": inf_id,
                "source_mode": "qa_validation_reject",
                "message": "The uploaded image was empty or invalid. Please capture a clear photo of food.",
            }

        client = _gemini_live_client()
        if client is not None:
            try:
                b64_img = base64.b64encode(image_bytes).decode("ascii")
                resp = client.models.generate_content(
                    model="gemini-flash-latest",
                    contents=[
                        {
                            "role": "user",
                            "parts": [
                                {"inlineData": {"mimeType": content_type, "data": b64_img}},
                                {"text": _QA_SCAN_FOOD_PROMPT},
                            ],
                        }
                    ],
                )
                raw_txt = (resp.text or "").strip()
                if raw_txt.startswith("```"):
                    raw_txt = raw_txt.lstrip("`").removeprefix("json").strip()
                    if raw_txt.endswith("```"):
                        raw_txt = raw_txt[:-3].strip()
                parsed = json.loads(raw_txt)
                if parsed.get("error") == "not_food":
                    return {
                        "error": "not_food",
                        "items": [],
                        "total": _sum_items([]),
                        "inference_id": inf_id,
                        "source_mode": "live_gemini_flash_latest",
                        "message": "This does not appear to be a food image. Please upload a clear meal photo.",
                    }
                items = list(parsed.get("items") or [])
                payload = {
                    "inference_id": inf_id,
                    "items": items,
                    "total": parsed.get("total") or _sum_items(items),
                    "filename": filename,
                    "content_type": content_type,
                    "simulated_qa_inference": False,
                    "source_mode": "live_gemini_flash_latest",
                    "clarification_question": parsed.get("clarification_question"),
                }
                state.setdefault("inferences", {})[inf_id] = payload
                _save_state(ext_state_path, state)
                return payload
            except Exception as exc:
                return {
                    "error": "inference_unavailable",
                    "items": [],
                    "total": _sum_items([]),
                    "inference_id": inf_id,
                    "source_mode": "live_gemini_error",
                    "message": f"Live Gemini food inference failed: {exc}",
                }

        # Honest unavailable state when GEMINI_API_KEY is absent on local QA server:
        # NEVER invent random food items like Masala Oats Bowl / Boiled Eggs!
        return {
            "error": "inference_unavailable",
            "items": [],
            "total": _sum_items([]),
            "inference_id": inf_id,
            "requires_gemini_key": True,
            "simulated_qa_inference": False,
            "source_mode": "qa_gemini_unconfigured",
            "message": "Live photo food identification requires GEMINI_API_KEY on the QA backend (synthetic random guessing disabled). Describe your meal via YAP voice/text to log.",
        }

    @app.post("/api/nutrition/parse-voice")
    async def uqa_parse_voice(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        body = await request.json()
        raw_text = str(body.get("text") or "").strip()
        prev_items = body.get("previous_items") if isinstance(body.get("previous_items"), list) else None

        client = _gemini_live_client()
        if client is not None and raw_text:
            try:
                ctx_line = f"\nPrevious meal items: {json.dumps(prev_items)}" if prev_items else ""
                prompt = (
                    "Analyze this food description and return ONLY valid JSON: "
                    '{"items":[{"name":"exact food name","calories":0,"protein":0,"carbs":0,"fat":0,"fiber":0,"serving_description":"portion size","confidence":"high"|"medium"|"low"}],"total":{"calories":0,"protein":0,"carbs":0,"fat":0,"fiber":0},"clarification_question":null}'
                    ' OR {"error":"no_food_detected"}.'
                    " Extract EVERY food item, side dish (e.g. dahi, raita, chutney), fraction, and quantity across English, Hindi (Devanagari), Hinglish, and regional Indian dishes. "
                    "NEVER substitute specific dishes to generic items (e.g. keep 'Besan ki Roti' not 'Whole Wheat Roti', keep 'Gavar Sabji' not 'Mixed Veg Sabzi') and NEVER omit any food item. "
                    'Return {"error":"no_food_detected"} only if non-food speech.'
                    f"{ctx_line}\nText: {raw_text}"
                )
                resp = client.models.generate_content(model="gemini-flash-latest", contents=prompt)
                raw_txt = (resp.text or "").strip()
                if raw_txt.startswith("```"):
                    raw_txt = raw_txt.lstrip("`").removeprefix("json").strip()
                    if raw_txt.endswith("```"):
                        raw_txt = raw_txt[:-3].strip()
                parsed = json.loads(raw_txt)
                if parsed.get("error"):
                    return {
                        "error": parsed["error"],
                        "items": [],
                        "total": _sum_items([]),
                        "source_mode": "live_gemini_flash_latest",
                        "simulated_qa_inference": False,
                    }
                items = list(parsed.get("items") or [])
                return {
                    "inference_id": f"inf-voice-{uuid.uuid4().hex[:8]}",
                    "items": items,
                    "total": parsed.get("total") or _sum_items(items),
                    "clarification_question": parsed.get("clarification_question"),
                    "simulated_qa_inference": False,
                    "source_mode": "live_gemini_flash_latest",
                    "model": "gemini-flash-latest",
                }
            except Exception as exc:
                if request.headers.get("X-QA-Allow-Fallback", "").lower() != "true":
                    return {
                        "error": "live_gemini_unavailable",
                        "retryable": True,
                        "items": [],
                        "total": _sum_items([]),
                        "simulated_qa_inference": False,
                        "source_mode": "live_gemini_error",
                        "model": "gemini-flash-latest",
                        "message": f"Live Gemini food inference failed ({exc}). Please tap Retry.",
                    }

        parsed_qa = _parse_voice_items_structured(raw_text, previous_items=prev_items)
        if parsed_qa.get("error"):
            return {
                "error": parsed_qa["error"],
                "items": [],
                "total": _sum_items([]),
                "simulated_qa_inference": True,
                "source_mode": "qa_deterministic_parser",
                "message": parsed_qa.get("message") or "No food detected in speech.",
            }
        items = parsed_qa["items"]
        inf_id = f"inf-voice-{uuid.uuid4().hex[:8]}"
        out_voice = {
            "inference_id": inf_id,
            "items": items,
            "total": _sum_items(items),
            "clarification_question": parsed_qa.get("clarification_question"),
            "simulated_qa_inference": True,
            "source_mode": "qa_deterministic_parser",
            "message": "Deterministic QA food/quantity parse (configure GEMINI_API_KEY on server for live Gemini NLU).",
        }
        state.setdefault("inferences", {})[inf_id] = out_voice
        _save_state(ext_state_path, state)
        return out_voice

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
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        inf = state.setdefault("inferences", {}).get(inference_id) or {}
        correction = str(inf.get("correction_text") or "").strip()
        prev_items = inf.get("items") if isinstance(inf.get("items"), list) else None
        client = _gemini_live_client()
        if client is not None and correction:
            try:
                ctx_line = f"\nPrevious meal items: {json.dumps(prev_items)}" if prev_items else ""
                prompt = (
                    "Update this nutrition extraction using the user's correction and return ONLY valid JSON: "
                    '{"items":[{"name":"exact food name","calories":0,"protein":0,"carbs":0,"fat":0,"fiber":0,"serving_description":"portion size"}],"total":{"calories":0,"protein":0,"carbs":0,"fat":0,"fiber":0}}'
                    " Preserve all un-corrected previous items, regional Indian dish names, and quantities."
                    f"{ctx_line}\nCorrection: {correction}"
                )
                resp = client.models.generate_content(model="gemini-flash-latest", contents=prompt)
                raw_txt = (resp.text or "").strip()
                if raw_txt.startswith("```"):
                    raw_txt = raw_txt.lstrip("`").removeprefix("json").strip()
                    if raw_txt.endswith("```"):
                        raw_txt = raw_txt[:-3].strip()
                parsed = json.loads(raw_txt)
                items = list(parsed.get("items") or [])
                updated = {
                    "inference_id": inference_id,
                    "items": items,
                    "total": parsed.get("total") or _sum_items(items),
                    "simulated_qa_inference": False,
                    "source_mode": "live_gemini_flash_latest",
                    "model": "gemini-flash-latest",
                    "message": "Updated estimate via live Gemini based on your correction.",
                }
                state["inferences"][inference_id] = updated
                _save_state(ext_state_path, state)
                return updated
            except Exception as exc:
                if request.headers.get("X-QA-Allow-Fallback", "").lower() != "true":
                    return {
                        "error": "live_gemini_unavailable",
                        "retryable": True,
                        "inference_id": inference_id,
                        "items": [],
                        "total": _sum_items([]),
                        "simulated_qa_inference": False,
                        "source_mode": "live_gemini_error",
                        "message": f"Live Gemini correction rerun failed ({exc}). Tap Retry.",
                    }
        parsed_qa = _parse_voice_items_structured(correction, previous_items=prev_items)
        items = parsed_qa.get("items") or []
        if not items:
            return {
                "error": parsed_qa.get("error") or "no_food_detected",
                "inference_id": inference_id,
                "items": [],
                "total": _sum_items([]),
                "source_mode": "qa_deterministic_parser",
                "message": "Could not update meal from that correction. Please specify the food name and portion.",
            }
        updated = {
            "inference_id": inference_id,
            "items": items,
            "total": _sum_items(items),
            "simulated_qa_inference": True,
            "source_mode": "qa_deterministic_parser",
            "message": "Updated estimate based on your correction.",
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
        prev_items_req = None
        if "multipart/form-data" in ctype:
            form = await request.form()
            content = str(form.get("content") or "Analyze meal photo").strip()
            conv_id = str(form.get("conversation_id") or "").strip()
        else:
            body = await request.json()
            content = str(body.get("content") or "").strip()
            conv_id = str(body.get("conversation_id") or "").strip()
            prev_items_req = body.get("previous_items")
        if not conv_id:
            conv_id = f"conv-{uuid.uuid4().hex[:8]}"

        chats = state.setdefault("chats_by_user", {}).setdefault(uid, {})
        conv = chats.setdefault(
            conv_id,
            {
                "conversation_id": conv_id,
                "title": content[:40] or "YAP Meal Chat",
                "updated_at": _iso_offset(),
                "messages": [],
                "last_items": [],
            },
        )
        active_prev_items = (
            prev_items_req
            if isinstance(prev_items_req, list) and prev_items_req
            else conv.get("last_items") or []
        )

        client = _gemini_live_client()
        if client is not None and content:
            try:
                hist_msgs = [
                    {"role": "user", "parts": [{"text": _QA_CHAT_SYSTEM_PROMPT}]},
                    {"role": "model", "parts": [{"text": "Understood. Ready to assist with Health Tribe nutrition."}]},
                ]
                for hm in (conv.get("messages") or [])[-16:]:
                    hist_msgs.append({
                        "role": "user" if hm.get("role") == "user" else "model",
                        "parts": [{"text": str(hm.get("content") or "")}],
                    })
                hist_msgs.append({"role": "user", "parts": [{"text": content}]})
                resp = client.models.generate_content(model="gemini-flash-latest", contents=hist_msgs)
                reply = (resp.text or "").strip()
                conv["updated_at"] = _iso_offset()
                conv["messages"].append({"role": "user", "content": content, "created_at": _iso_offset()})
                conv["messages"].append({"role": "assistant", "content": reply, "created_at": _iso_offset()})
                _save_state(ext_state_path, state)
                return {
                    "conversation_id": conv_id,
                    "role": "assistant",
                    "message": reply,
                    "simulated_qa_inference": False,
                    "source_mode": "live_gemini_flash_latest",
                    "model": "gemini-flash-latest",
                }
            except Exception as exc:
                if request.headers.get("X-QA-Allow-Fallback", "").lower() != "true":
                    return {
                        "error": "live_gemini_unavailable",
                        "retryable": True,
                        "conversation_id": conv_id,
                        "role": "assistant",
                        "simulated_qa_inference": False,
                        "source_mode": "live_gemini_error",
                        "model": "gemini-flash-latest",
                        "message": f"Live Gemini chat failed ({exc}). Please tap Retry.",
                    }

        # Context-aware local QA chat when GEMINI_API_KEY is unavailable:
        # NEVER blindly invent Paneer Bowl / Filter Coffee for general questions or follow-ups!
        lower = content.lower()
        parsed_attempt = _parse_voice_items_structured(content, previous_items=active_prev_items)
        parsed_items = parsed_attempt.get("items") or []
        totals = _sum_items(parsed_items)

        if any(k in lower for k in ("crypto", "bitcoin", "stock price", "write code", "python", "weather")):
            reply = "I focus on Health Tribe nutrition, meal logging, portions, saved meals, and healthy eating habits. Ask me about your meals, macros, or diet plans!"
            parsed_items = []
        elif parsed_items:
            conv["last_items"] = parsed_items
            summary_names = ", ".join(
                f"{it['name']} ({it.get('serving_description') or '1 serving'})"
                for it in parsed_items
            )
            if "?" in lower or any(w in lower for w in ("how many", "how much", "calories in", "protein in", "macros", "कितना", "कितनी", "क्या", "बताओ")):
                reply = (
                    f"Nutrition breakdown for **{summary_names}**:\n"
                    f"• Calories: ~{totals['calories']:.0f} kcal\n"
                    f"• Protein: ~{totals['protein']:.1f}g | Carbs: ~{totals['carbs']:.1f}g | Fat: ~{totals['fat']:.1f}g | Fibre: ~{totals['fiber']:.1f}g"
                )
            else:
                reply = (
                    f"Updated meal context: **{summary_names}** — "
                    f"~{totals['calories']:.0f} kcal ({totals['protein']:.1f}g P, {totals['carbs']:.1f}g C, {totals['fat']:.1f}g F)."
                )
        elif active_prev_items and any(w in lower for w in ("protein", "calorie", "macro", "balance", "healthy", "that", "it", "enough")):
            prev_tot = _sum_items(active_prev_items)
            prev_names = ", ".join(str(i.get("name") or "") for i in active_prev_items)
            reply = (
                f"For your current meal (**{prev_names}**), totals are ~{prev_tot['calories']:.0f} kcal, "
                f"{prev_tot['protein']:.1f}g protein, {prev_tot['carbs']:.1f}g carbs, {prev_tot['fat']:.1f}g fat, and {prev_tot['fiber']:.1f}g fibre. "
                "Want to adjust any item quantity or add another food?"
            )
        else:
            goals = _goals_for(uid)
            diary_today = _get_diary(uid, _date_str(0))
            logged_today = [it for slot in diary_today.values() for it in slot]
            today_tot = _sum_items(logged_today)
            reply = (
                f"For your day so far ({len(logged_today)} items logged): {today_tot['calories']:.0f} / {goals['daily_calories']} kcal "
                f"and {today_tot['protein']:.1f}g / {goals['daily_protein']}g protein. "
                "Open-ended AI chat requires GEMINI_API_KEY on the QA server; you can still log or edit meals, check calories/macros for Indian & everyday foods, or view your trends and meal plan."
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
            "total": totals if parsed_items else None,
            "simulated_qa_inference": True,
            "source_mode": "qa_contextual_assistant",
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
        npc_role = str(body.get("npc_role") or body.get("npcRole") or "colleague").strip()
        category = str(body.get("category") or "general").strip()
        history = body.get("history") if isinstance(body.get("history"), list) else []
        user_msg = str(
            body.get("user_msg")
            or body.get("userMsg")
            or body.get("message")
            or body.get("prompt")
            or ""
        ).strip()

        client = _gemini_live_client()
        if client is not None and user_msg:
            try:
                sys_prompt = (
                    f'You are an NPC in a workplace mindfulness game called "Pattern Break". '
                    f'Role/personality: {npc_role}. Category: {category}. '
                    f'Stay in character, reply concisely in 1-3 realistic sentences.'
                )
                contents = []
                for h in history[-10:]:
                    if isinstance(h, dict):
                        role = "user" if h.get("role") == "user" else "model"
                        contents.append({"role": role, "parts": [{"text": str(h.get("text") or "")}]})
                contents.append({"role": "user", "parts": [{"text": user_msg}]})
                resp = client.models.generate_content(
                    model="gemini-flash-latest",
                    contents=contents,
                    system_instruction=sys_prompt,
                )
                text = (resp.text or "").strip()
                return {
                    "response": text,
                    "reply": text,
                    "simulated_qa_inference": False,
                    "source": "live_gemini_flash_latest",
                    "model": "gemini-flash-latest",
                }
            except Exception as exc:
                if request.headers.get("X-QA-Allow-Fallback", "").lower() != "true":
                    return {
                        "error": "live_gemini_unavailable",
                        "retryable": True,
                        "simulated_qa_inference": False,
                        "source": "live_gemini_error",
                        "message": f"Live Gemini Pattern Break chat failed ({exc}). Tap Retry.",
                    }

        lower_msg = user_msg.lower()
        calm_words = any(w in lower_msg for w in ("pause", "breathe", "clarify", "step back", "calm", "understand", "walk", "water", "help", "listen"))
        zen_delta = 5 if calm_words else -2
        influence_delta = 4 if calm_words else 1
        npc_reply = (
            f"[{npc_role} · {category}] That grounded framing helps — let's align on one clear next step for '{user_msg[:45]}'."
            if calm_words
            else f"[{npc_role} · {category}] I hear your frustration on '{user_msg[:45]}', though slowing down first may help us resolve it cleanly."
        )
        return {
            "response": npc_reply,
            "reply": npc_reply,
            "zenChange": zen_delta,
            "influenceChange": influence_delta,
            "feedback": "Grounded mindful response stabilized Zen focus." if calm_words else "Reacted directly; try pausing or reframing calmly.",
            "npcReply": npc_reply,
            "action": "none",
            "simulated_qa_inference": True,
            "source": "qa_pattern_break_local",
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
        cid_low = challenge_id.lower()
        if "step" in cid_low or "run" in cid_low or "walk" in cid_low:
            raise HTTPException(
                status_code=400,
                detail="Step and running challenges require verified Apple Health / Health Connect or GPS telemetry rather than manual check-in",
            )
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

    @app.get("/api/config/widgets")
    async def uqa_config_widgets(
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization) if authorization else None
        families = [
            "nutrition",
            "klik_yap_quick",
            "running",
            "challenge_progress",
            "personalized_suggestion",
            "rewards_membership",
            "hydration",
        ]
        return {
            "schema_version": 2,
            "authenticated": bool(user),
            "config_version_stamp": "qa_stage5_cfg_v1",
            "advanced_widgets_enabled": True,
            "live_activities_enabled": True,
            "live_activities": {
                "running": True,
                "workout": True,
                "challenge": False,
                "order_delivery": False,
            },
            "supported_families": families,
            "published_configs": [
                {
                    "widget_family": fam,
                    "version_number": 1,
                    "status": "PUBLISHED",
                    "is_enabled": True,
                    "personalization_enabled": fam == "personalized_suggestion",
                    "kill_switch_enabled": False,
                    "refresh_policy": {
                        "ios_timeline_hint_minutes": 30,
                        "android_min_period_minutes": 30,
                        "midnight_invalidation": True,
                        "freshness_ttl_minutes": 180,
                    },
                    "privacy_rules": {
                        "hide_on_lock_screen": fam == "rewards_membership",
                        "hide_financial_values": False,
                    },
                }
                for fam in families
            ],
        }

    @app.get("/api/config/shared-context")
    async def uqa_config_shared_context(
        timezone: str = "Asia/Kolkata",
        authorization: Optional[str] = Header(default=None),
    ):
        import hashlib
        from datetime import datetime, timezone as dt_tz, timedelta

        user = resolve_qa_user(authorization) if authorization else None
        uid = user["user_id"] if user else ""
        acct_digest = hashlib.sha256(uid.encode("utf-8")).hexdigest()[:16] if uid else "anonymous"
        now_utc = datetime.now(dt_tz.utc)
        expires_utc = (now_utc + timedelta(hours=12)).isoformat()
        return {
            "schema_version": 2,
            "personalization_enabled": True,
            "personalization_consent": True,
            "live_activities_enabled": True,
            "live_activities": {
                "running": True,
                "workout": True,
                "challenge": False,
                "order_delivery": False,
            },
            "shared_state": {
                "account_scope": acct_digest,
                "auth_verified": bool(user),
                "config_version_stamp": "qa_stage5_cfg_v1",
                "official_running_rewards_enabled": False,
                "currency_invariant": "1 Gold = 1,000 Silver = INR 1",
            },
            "shared_time": {
                "timezone": timezone,
                "snapshot_expires_at_utc": expires_utc,
                "quiet_hours": {"start_hour": 22, "end_hour": 7},
            },
        }

    @app.get("/api/config/mobile-engagement")
    async def uqa_config_mobile_engagement(
        authorization: Optional[str] = Header(default=None),
    ):
        return {
            "namespace": "engagement",
            "config_version_stamp": "qa_stage5_cfg_v1",
            "effective_config": {
                "personalization_enabled": True,
                "open_support_complaint": False,
                "widgets_kill_switch": False,
                "live_activities_kill_switch": False,
            },
            "active_kill_switches": [],
        }

    @app.get("/api/config/klik")
    async def uqa_config_klik():
        return {
            "gemini_model": "gemini-flash-latest",
            "brand_tagline": "KliK it. YAP it. Track it.",
            "config_version_stamp": "qa_stage5_cfg_v1",
            "klik": {"mlkit_food_label_confidence": 0.4, "ai_clarification_confidence": 0.4},
            "personalization": {"pattern_recommendation_confidence": 0.55},
        }

    @app.get("/api/user/profile")
    async def uqa_user_profile(
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        overrides = state.setdefault("user_profiles", {}).get(uid, {})
        return {
            "id": uid,
            "user_id": uid,
            "name": overrides.get("full_name", user.get("full_name", "QA Customer")),
            "full_name": overrides.get("full_name", user.get("full_name", "QA Customer")),
            "email": user.get("email", "qa@healthtribe.local"),
            "mobile_no": user.get("mobile", "+919999999991"),
            "avatar_url": overrides.get("avatar_url", ""),
            "date_of_birth": overrides.get("date_of_birth", "1994-05-12"),
            "age": overrides.get("age", 32),
            "gender": overrides.get("gender", "female"),
            "weight_kg": overrides.get("weight_kg", 62.0),
            "height_cm": overrides.get("height_cm", 165.0),
            "fitness_goal": overrides.get("fitness_goal", "improve_nutrition"),
            "created_at": "2026-01-01T00:00:00Z",
        }

    @app.put("/api/user/profile")
    async def uqa_update_user_profile(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        uid = user["user_id"]
        body = await request.json()
        prof = state.setdefault("user_profiles", {}).setdefault(uid, {})
        for k in ("full_name", "date_of_birth", "age", "gender", "weight_kg", "height_cm", "fitness_goal"):
            if k in body and body[k] is not None:
                prof[k] = body[k]
        _save_state(ext_state_path, state)
        return await uqa_user_profile(authorization=authorization)

    @app.get("/api/challenges-v2/official/rewards/summary")
    async def uqa_official_rewards_summary(
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        return {
            "total_claims": 0,
            "net_silver": 0,
            "net_xp": 0,
            "silver_per_gold": 1000,
            "official_running_rewards_enabled": False,
            "net_denomination": {"gold": 0, "silver": 0, "silver_per_gold": 1000},
            "claims": [],
        }

    _QA_RANKS = [
        {"id": "rank-1", "rank_code": "beginner", "rank_name": "Beginner", "rank_level": 1, "display_order": 1, "min_xp": 0, "description": "Starting wellness habit", "is_active": True},
        {"id": "rank-2", "rank_code": "consistent", "rank_name": "Consistent", "rank_level": 2, "display_order": 2, "min_xp": 200, "description": "Building weekly momentum", "is_active": True},
        {"id": "rank-3", "rank_code": "achiever", "rank_name": "Achiever", "rank_level": 3, "display_order": 3, "min_xp": 600, "description": "Sustained nutrition & movement", "is_active": True},
        {"id": "rank-4", "rank_code": "tribe_champion", "rank_name": "Tribe Champion", "rank_level": 4, "display_order": 4, "min_xp": 1500, "description": "Community benchmark", "is_active": True},
    ]

    @app.get("/api/xp/ranks")
    async def uqa_xp_ranks(
        authorization: Optional[str] = Header(default=None),
    ):
        resolve_qa_user(authorization)
        return {"ranks": _QA_RANKS}

    @app.get("/api/xp/summary")
    async def uqa_xp_summary(
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        xp = 840 if user["user_id"] == "cust-demo-1" else 260
        cur_rank = _QA_RANKS[2] if xp >= 600 else _QA_RANKS[1]
        next_rank = _QA_RANKS[3] if xp >= 600 else _QA_RANKS[2]
        remaining = max(0, next_rank["min_xp"] - xp)
        span = max(1, next_rank["min_xp"] - cur_rank["min_xp"])
        pct = round(((xp - cur_rank["min_xp"]) / span) * 100.0, 1)
        return {
            "user_id": user["user_id"],
            "available_balance": xp,
            "lifetime_points": xp,
            "active_streak_days": 7 if user["user_id"] == "cust-demo-1" else 2,
            "current_rank": cur_rank,
            "next_rank": next_rank,
            "remaining_xp_to_next": remaining,
            "progress_percentage": pct,
            "is_max_rank": False,
            "recent_transactions": [
                {
                    "id": f"xp-{user['user_id']}-1",
                    "points": 40,
                    "title": "Logged balanced dinner via KliK",
                    "category": "meal",
                    "created_at": _iso_offset(hours_offset=-4),
                }
            ],
        }
