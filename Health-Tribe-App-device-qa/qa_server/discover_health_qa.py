from __future__ import annotations

import json
import os
import time
import uuid
from pathlib import Path
from typing import Any, Callable, Optional

from fastapi import FastAPI, Header, HTTPException, Request

from commerce_qa import MEDIA_DIR, _write_png_badge


def _now_iso() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def _base_url(request: Request) -> str:
    host = (request.headers.get("host") or "").strip() or "192.168.1.16:8765"
    scheme = (request.headers.get("x-forwarded-proto") or "").strip() or request.url.scheme or "http"
    return f"{scheme}://{host}"


def _ensure_social_media() -> None:
    _write_png_badge(
        MEDIA_DIR / "avatar-ananya.png",
        top_rgb=(16, 185, 129),
        bottom_rgb=(5, 150, 105),
        accent_rgb=(209, 250, 229),
        size=180,
    )
    _write_png_badge(
        MEDIA_DIR / "avatar-rohan.png",
        top_rgb=(59, 130, 246),
        bottom_rgb=(37, 99, 235),
        accent_rgb=(219, 234, 254),
        size=180,
    )
    _write_png_badge(
        MEDIA_DIR / "avatar-meera.png",
        top_rgb=(245, 158, 11),
        bottom_rgb=(217, 119, 6),
        accent_rgb=(254, 243, 199),
        size=180,
    )
    _write_png_badge(
        MEDIA_DIR / "story-morning-run.png",
        top_rgb=(15, 118, 110),
        bottom_rgb=(20, 184, 166),
        accent_rgb=(204, 251, 241),
        size=320,
    )
    _write_png_badge(
        MEDIA_DIR / "story-sleep-recovery.png",
        top_rgb=(49, 46, 129),
        bottom_rgb=(79, 70, 229),
        accent_rgb=(224, 231, 255),
        size=320,
    )


def _resolve_health_state_path() -> Path:
    override = (os.environ.get("HT_QA_HEALTH_STATE_PATH") or "").strip()
    return Path(override) if override else Path(__file__).resolve().parent / "qa_health_state.json"


HEALTH_STATE_PATH = _resolve_health_state_path()


def _load_health_state(state_path: Optional[Path] = None) -> dict[str, Any]:
    path = state_path or _resolve_health_state_path()
    if not path.exists():
        return {"users": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise RuntimeError(f"Corrupt QA health persistence file: {path}") from exc
    if not isinstance(data, dict):
        raise RuntimeError(f"Invalid QA health persistence root type in {path}")
    data.setdefault("users", {})
    return data


def _save_health_state(data: dict[str, Any], state_path: Optional[Path] = None) -> None:
    path = state_path or _resolve_health_state_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=2), encoding="utf-8")
    os.replace(tmp, path)


def _qa_stories(base: str) -> list[dict[str, Any]]:
    now = _now_iso()
    stories: list[dict[str, Any]] = []
    try:
        from seed_forme_demo import load_forme_demo

        forme = load_forme_demo()
    except Exception:
        forme = None
    if forme and isinstance(forme.get("products"), list):
        stories.extend(
            [
                {
                    "id": "story-forme-bcaa",
                    "userId": "brand-forme-bcaa",
                    "authorName": "FORME Nutrition · BCAA",
                    "authorAvatar": f"{base}/qa-media/forme_bcaa_product.webp",
                    "imageUrls": [f"{base}/qa-media/forme_bcaa_campaign.webp"],
                    "caption": "Fuel your next move — FORME Nutrition BCAA Citrus Lime (300 g, 30 servings).",
                    "createdAt": now,
                    "likesCount": 48,
                    "isLiked": False,
                    "fireCount": 21,
                    "isFired": False,
                    "comments": [],
                    "audience": "public",
                    "challengeId": "chg-qa-steps-1",
                    "challengeTitle": "10K Daily Steps & Active Burn",
                },
                {
                    "id": "story-forme-protein-bar",
                    "userId": "brand-forme-protein-bar",
                    "authorName": "FORME Nutrition · Bars",
                    "authorAvatar": f"{base}/qa-media/forme_protein_bar_product.webp",
                    "imageUrls": [f"{base}/qa-media/forme_protein_bar_campaign.webp"],
                    "caption": "Make every bite count — FORME Nutrition Protein Bar Dark Chocolate Crunch.",
                    "createdAt": now,
                    "likesCount": 54,
                    "isLiked": False,
                    "fireCount": 24,
                    "isFired": False,
                    "comments": [],
                    "audience": "public",
                    "challengeId": "chg-qa-nutrition-1",
                    "challengeTitle": "7-Day Protein & Meal Check-In",
                },
            ]
        )
    stories.extend(
        [
            {
                "id": "story-qa-1",
                "userId": "brand-demo-protein",
                "authorName": "Demo Plant Protein",
                "authorAvatar": f"{base}/qa-media/cocoa-plant-protein-500g.jpg",
                "imageUrls": [f"{base}/qa-media/cocoa-protein-offer.png"],
                "caption": "Post-workout Dutch Cocoa Plant Protein shake — 24g clean recovery!",
                "createdAt": now,
                "likesCount": 42,
                "isLiked": False,
                "fireCount": 18,
                "isFired": False,
                "comments": [],
                "audience": "public",
                "challengeId": "chg-qa-nutrition-1",
                "challengeTitle": "7-Day Protein & Meal Check-In",
            },
            {
                "id": "story-qa-2",
                "userId": "brand-peakstride",
                "authorName": "PeakStride Athletics",
                "authorAvatar": f"{base}/qa-media/avatar-rohan.png",
                "imageUrls": [f"{base}/qa-media/story-morning-run.png"],
                "caption": "8,400 morning steps + 35m strength zone session clocked via Apple Watch.",
                "createdAt": now,
                "likesCount": 31,
                "isLiked": False,
                "fireCount": 14,
                "isFired": False,
                "comments": [],
                "audience": "public",
                "challengeId": "chg-qa-steps-1",
                "challengeTitle": "10K Daily Steps Streak",
            },
            {
                "id": "story-qa-3",
                "userId": "brand-restlab",
                "authorName": "RestLab Wellness",
                "authorAvatar": f"{base}/qa-media/avatar-meera.png",
                "imageUrls": [f"{base}/qa-media/story-sleep-recovery.png"],
                "caption": "7h 45m sleep + resting HR 58 bpm — recovery readiness is green today.",
                "createdAt": now,
                "likesCount": 27,
                "isLiked": False,
                "fireCount": 11,
                "isFired": False,
                "comments": [],
                "audience": "public",
                "challengeId": "chg-qa-sleep-1",
                "challengeTitle": "7-Day Sleep & Recovery Reset",
            },
        ]
    )
    return stories


def _qa_challenges(base: str) -> list[dict[str, Any]]:
    return [
        {
            "id": "chg-qa-steps-1",
            "title": "10K Daily Steps & Active Burn",
            "description": "Hit your daily step and active calorie targets synced automatically from Apple Health.",
            "category": "For you",
            "experience_hint": "STEPS",
            "duration_days": 14,
            "duration": "14 Days",
            "participant_count": 1420,
            "joined_count": "1,420 Joined",
            "points": 250,
            "image_url": f"{base}/qa-media/story-morning-run.png",
            "card_bg_color": "#E6F4EA",
            "badge_bg_color": "#14AE5C",
            "badge_text_color": "#FFFFFF",
            "goal_value": "10,000",
            "goal_unit": "steps/day",
            "is_joined": False,
        },
        {
            "id": "chg-qa-sleep-1",
            "title": "7-Day Sleep & Recovery Reset",
            "description": "Track 7+ hours of restful sleep and monitor resting heart rate recovery.",
            "category": "Wellness",
            "experience_hint": "HABIT",
            "duration_days": 7,
            "duration": "7 Days",
            "participant_count": 890,
            "joined_count": "890 Joined",
            "points": 150,
            "image_url": f"{base}/qa-media/story-sleep-recovery.png",
            "card_bg_color": "#EEF2FF",
            "badge_bg_color": "#4F46E5",
            "badge_text_color": "#FFFFFF",
            "goal_value": "7.5",
            "goal_unit": "hrs/night",
            "is_joined": False,
        },
        {
            "id": "chg-qa-nutrition-1",
            "title": "High-Protein Clean Fuel Week",
            "description": "Pair your workouts with whole foods and Cocoa Plant Protein for steady recovery.",
            "category": "Nutrition",
            "experience_hint": "MEAL",
            "duration_days": 7,
            "duration": "7 Days",
            "participant_count": 640,
            "joined_count": "640 Joined",
            "points": 180,
            "image_url": f"{base}/qa-media/cocoa-plant-protein-500g.jpg",
            "card_bg_color": "#FEF3C7",
            "badge_bg_color": "#D97706",
            "badge_text_color": "#FFFFFF",
            "goal_value": "100",
            "goal_unit": "g protein/day",
            "is_joined": False,
        },
    ]


def register_qa_discover_health_routes(
    app: FastAPI,
    resolve_qa_user: Callable[[Optional[str]], dict[str, Any]],
    *,
    state_path: Optional[Path] = None,
) -> None:
    """Attach Discover filters/carousels, Stories, Challenges, and Apple Health routes."""
    _ensure_social_media()
    effective_health_path = Path(state_path) if state_path else _resolve_health_state_path()
    health_store = _load_health_state(effective_health_path)

    def _get_health_user(user: dict[str, Any]) -> dict[str, Any]:
        uid = user["user_id"]
        users = health_store.setdefault("users", {})
        if uid not in users:
            users[uid] = {"vitals": [], "last_summary": None}
            _save_health_state(health_store, effective_health_path)
        return users[uid]

    def _upsert_vital(
        u_state: dict[str, Any],
        metric_type: str,
        value: Any,
        unit: str,
        source: str,
        recorded_at: str,
        *,
        source_name: Optional[str] = None,
        is_manual_override: Optional[bool] = None,
        extra: Optional[dict[str, Any]] = None,
    ) -> dict[str, Any]:
        vitals: list[dict[str, Any]] = u_state.setdefault("vitals", [])
        date_prefix = recorded_at[:10]
        is_manual = (
            bool(is_manual_override)
            if is_manual_override is not None
            else source.strip().lower() in {"manual", "fitness_manual"}
        )
        existing = next(
            (
                v
                for v in vitals
                if v.get("metric_type") == metric_type
                and str(v.get("recorded_at", ""))[:10] == date_prefix
                and v.get("source") == source
            ),
            None,
        )
        if existing:
            existing["value"] = value
            existing["unit"] = unit
            existing["recorded_at"] = recorded_at
            existing["updated_at"] = recorded_at
            existing["is_manual"] = is_manual
            if source_name:
                existing["source_name"] = source_name
            if extra:
                existing.update(extra)
            return existing
        row = {
            "id": f"vit-{uuid.uuid4().hex[:10]}",
            "metric_type": metric_type,
            "value": value,
            "unit": unit,
            "source": source,
            "source_name": source_name or ("Manual Entry" if is_manual else "Apple Health" if source == "apple_health" else source),
            "is_manual": is_manual,
            "recorded_at": recorded_at,
            "created_at": recorded_at,
            "updated_at": recorded_at,
        }
        if extra:
            row.update(extra)
        vitals.insert(0, row)
        u_state["vitals"] = vitals[:250]
        return row

    # ── Feature Flags, Discover Filters & Carousels ──────────────────────────

    @app.get("/api/config/features")
    async def qa_config_features():
        return {
            "discover_trending_posts_enabled": True,
            "discover_trending_posts_title": "Trending Highlights",
            "discover_series_programs_enabled": True,
            "discover_products_enabled": True,
        }

    @app.get("/api/discovery/filters")
    async def qa_discovery_filters(authorization: Optional[str] = Header(default=None)):
        if authorization:
            try:
                resolve_qa_user(authorization)
            except HTTPException:
                pass
        return {
            "filters": [
                {
                    "id": "for-you",
                    "name": "For You",
                    "description": "Community highlights, protein offers & challenges",
                    "content_type": "PROFILE",
                    "display_order": 1,
                },
                {
                    "id": "challenges",
                    "name": "Challenges",
                    "description": "Daily fitness, sleep & nutrition challenges",
                    "content_type": "CHALLENGE",
                    "display_order": 2,
                },
                {
                    "id": "stories",
                    "name": "Sneak Peak",
                    "description": "Latest member stories & workout check-ins",
                    "content_type": "STORY",
                    "display_order": 3,
                },
                {
                    "id": "products",
                    "name": "Products",
                    "description": "Curated wellness gear, supplements & nutrition",
                    "content_type": "PRODUCT",
                    "display_order": 4,
                },
            ]
        }

    @app.get("/api/discovery/filters/{filter_id}/content")
    async def qa_discovery_filter_content(
        filter_id: str,
        request: Request,
        page: int = 1,
        limit: int = 20,
        authorization: Optional[str] = Header(default=None),
    ):
        if authorization:
            try:
                resolve_qa_user(authorization)
            except HTTPException:
                pass
        base = _base_url(request)
        if filter_id == "challenges":
            return {
                "filter_id": filter_id,
                "filter_name": "Challenges",
                "content_type": "CHALLENGE",
                "items": _qa_challenges(base),
                "page": page,
                "limit": limit,
                "has_more": False,
            }
        if filter_id == "stories":
            return {
                "filter_id": filter_id,
                "filter_name": "Sneak Peak",
                "content_type": "STORY",
                "items": _qa_stories(base),
                "page": page,
                "limit": limit,
                "has_more": False,
            }
        # Default "for-you" (PROFILE strip carousel)
        profiles: list[dict[str, Any]] = []
        try:
            from seed_forme_demo import load_forme_demo

            forme = load_forme_demo()
        except Exception:
            forme = None
        if forme and isinstance(forme.get("products"), list):
            profiles.extend(
                [
                    {
                        "id": "brand-forme-bcaa",
                        "full_name": "FORME Nutrition · BCAA",
                        "avatar_url": f"{base}/qa-media/forme_bcaa_product.webp",
                        "has_active_story": True,
                        "latest_story_id": "story-forme-bcaa",
                    },
                    {
                        "id": "brand-forme-protein-bar",
                        "full_name": "FORME Nutrition · Bars",
                        "avatar_url": f"{base}/qa-media/forme_protein_bar_product.webp",
                        "has_active_story": True,
                        "latest_story_id": "story-forme-protein-bar",
                    },
                ]
            )
        profiles.extend(
            [
                {
                    "id": "brand-demo-protein",
                    "full_name": "Demo Plant Protein",
                    "avatar_url": f"{base}/qa-media/cocoa-plant-protein-500g.jpg",
                    "has_active_story": True,
                    "latest_story_id": "story-qa-1",
                },
                {
                    "id": "brand-peakstride",
                    "full_name": "PeakStride Athletics",
                    "avatar_url": f"{base}/qa-media/avatar-rohan.png",
                    "has_active_story": True,
                    "latest_story_id": "story-qa-2",
                },
                {
                    "id": "brand-restlab",
                    "full_name": "RestLab Wellness",
                    "avatar_url": f"{base}/qa-media/avatar-meera.png",
                    "has_active_story": True,
                    "latest_story_id": "story-qa-3",
                },
            ]
        )
        return {
            "filter_id": filter_id,
            "filter_name": "Trending Highlights",
            "content_type": "PROFILE",
            "items": profiles,
            "page": page,
            "limit": limit,
            "has_more": False,
        }

    @app.get("/api/discovery/profiles/{user_id}/stories/latest")
    async def qa_latest_profile_story(
        user_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        if authorization:
            resolve_qa_user(authorization)
        base = _base_url(request)
        story = next(
            (s for s in _qa_stories(base) if s["userId"] == user_id),
            _qa_stories(base)[0],
        )
        return {"profile_id": user_id, "has_story": True, "story": story}

    # ── Stories, Challenges & Series ─────────────────────────────────────────

    @app.get("/api/stories/friends")
    @app.get("/api/stories/discover")
    @app.get("/api/stories/challenges")
    async def qa_stories_feed(
        request: Request,
        page: int = 1,
        limit: int = 30,
        authorization: Optional[str] = Header(default=None),
    ):
        if authorization:
            try:
                resolve_qa_user(authorization)
            except HTTPException:
                pass
        return {"stories": _qa_stories(_base_url(request))}

    @app.get("/api/stories/user/{user_id}")
    async def qa_user_stories(
        user_id: str,
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        if authorization:
            resolve_qa_user(authorization)
        return {"stories": [s for s in _qa_stories(_base_url(request)) if s["userId"] == user_id]}

    @app.get("/api/challenges-v2/official/available")
    async def qa_official_challenges(
        request: Request,
        page: int = 1,
        limit: int = 20,
        authorization: Optional[str] = Header(default=None),
    ):
        if authorization:
            try:
                resolve_qa_user(authorization)
            except HTTPException:
                pass
        return {"challenges": _qa_challenges(_base_url(request))}

    @app.get("/api/v1/series")
    async def qa_series_programs(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        if authorization:
            try:
                resolve_qa_user(authorization)
            except HTTPException:
                pass
        base = _base_url(request)
        return [
            {
                "id": "series-qa-strength",
                "title": "4-Week Strength & Protein Foundation",
                "difficulty": "Beginner",
                "total_weeks": 4,
                "description": "Guided progressive workouts paired with optimal protein recovery.",
                "icon_url": f"{base}/qa-media/cocoa-plant-protein-500g.jpg",
                "is_active": True,
                "sort_order": 1,
                "weeks": [],
            }
        ]

    # ── Apple Health / Vitals Sync Hub ───────────────────────────────────────

    @app.post("/api/health/sync-hub")
    async def qa_health_sync_hub(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        u_state = _get_health_user(user)
        body = await request.json()
        recorded_at = _now_iso()
        source = "apple_health"
        saved = []

        source_apps = [str(s).strip() for s in (body.get("source_apps") or []) if str(s).strip()]
        multi_source_name = (
            " + ".join(dict.fromkeys(source_apps))
            if source_apps
            else "Apple Health"
        )
        contributions_by_metric = body.get("contributions_by_metric") or {}
        metric_map = [
            ("steps", body.get("steps") if body.get("has_steps", True) else None, "count"),
            (
                "active_calories",
                body.get("active_calories") if body.get("has_active_calories", body.get("active_calories") is not None) else None,
                "kcal",
            ),
            (
                "exercise_time",
                body.get("active_minutes") if body.get("has_active_minutes", body.get("active_minutes") is not None) else None,
                "mins",
            ),
            (
                "distance",
                round(float(body["distance_meters"]) / 1000.0, 2)
                if body.get("has_distance", False) and body.get("distance_meters") is not None
                else (
                    round(float(body["distance_meters"]) / 1000.0, 2)
                    if body.get("distance_meters") not in (None, 0, 0.0)
                    else None
                ),
                "km",
            ),
            ("heart_rate", body.get("avg_heart_rate"), "bpm"),
            ("resting_heart_rate", body.get("resting_heart_rate"), "bpm"),
            ("hrv_sdnn", body.get("hrv_sdnn_ms"), "ms"),
            (
                "sleep",
                body.get("sleep_minutes") if body.get("has_sleep", body.get("sleep_minutes") is not None) else None,
                "minutes",
            ),
            ("weight", body.get("weight_kg"), "kg"),
            ("blood_pressure_systolic", body.get("systolic_bp"), "mmHg"),
            ("blood_pressure_diastolic", body.get("diastolic_bp"), "mmHg"),
            ("blood_sugar", body.get("blood_glucose"), "mg/dL"),
            ("spo2", body.get("spo2"), "%"),
            ("body_temperature", body.get("temperature"), "°C"),
            (
                "workout",
                body.get("last_workout_minutes"),
                str(body.get("last_workout_name") or "Workout"),
            ),
        ]

        for metric_type, val, unit in metric_map:
            if val is None:
                continue
            num_val = float(val)
            if num_val < 0:
                continue
            metric_contribs = contributions_by_metric.get(metric_type) or []
            all_manual_metric = bool(metric_contribs) and all(
                bool(c.get("is_manual", False)) for c in metric_contribs if isinstance(c, dict)
            )
            extra: dict[str, Any] = {
                "source_apps": source_apps,
                "day_key": body.get("day_key") or recorded_at[:10],
                "is_multi_source": len(source_apps) > 1,
            }
            if metric_contribs:
                extra["contributions"] = metric_contribs
            if metric_type == "sleep" and body.get("sleep_stages"):
                extra["sleep_stages"] = body.get("sleep_stages")
                extra["sleep_session_count"] = body.get("sleep_session_count", 1)
            saved.append(
                _upsert_vital(
                    u_state,
                    metric_type,
                    num_val,
                    unit,
                    source,
                    recorded_at,
                    source_name=multi_source_name,
                    is_manual_override=all_manual_metric if metric_contribs else False,
                    extra=extra,
                )
            )

        u_state["last_summary"] = body
        _save_health_state(health_store, effective_health_path)
        return {
            "success": True,
            "synced": True,
            "metrics_saved": len(saved),
            "metric_types": [s["metric_type"] for s in saved],
            "vitals": saved,
        }

    @app.post("/api/health/vitals")
    async def qa_post_health_vital(
        request: Request,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        u_state = _get_health_user(user)
        body = await request.json()
        metric_type = str(body.get("metric_type") or "").strip().lower()
        if not metric_type:
            raise HTTPException(status_code=400, detail="metric_type required")
        source = str(body.get("source") or "apple_health").strip().lower()
        is_manual = source in {"manual", "fitness_manual"} or bool(body.get("is_manual", False))
        recorded_at = str(body.get("recorded_at") or _now_iso())
        date_prefix = recorded_at[:10]

        # Part E3: Synchronized external health hub records are immutable from manual writes
        target_id = str(body.get("id") or "").strip()
        if target_id:
            target_row = next((v for v in u_state.get("vitals", []) if v.get("id") == target_id), None)
            if target_row and str(target_row.get("source") or "").lower() not in {"manual", "fitness_manual"}:
                raise HTTPException(
                    status_code=403,
                    detail="Synchronized health records are read-only and cannot be edited manually",
                )
        if is_manual:
            existing_synced = next(
                (
                    v
                    for v in u_state.get("vitals", [])
                    if v.get("metric_type") == metric_type
                    and str(v.get("recorded_at", ""))[:10] == date_prefix
                    and str(v.get("source") or "").lower() not in {"manual", "fitness_manual"}
                ),
                None,
            )
            if existing_synced is not None:
                raise HTTPException(
                    status_code=403,
                    detail=f"Synced {metric_type} record from {existing_synced.get('source')} is read-only",
                )

        row = _upsert_vital(
            u_state,
            metric_type=metric_type,
            value=body.get("value"),
            unit=str(body.get("unit") or ""),
            source=source,
            recorded_at=recorded_at,
            source_name=body.get("source_name"),
            is_manual_override=is_manual,
            extra={
                **({"source_apps": body.get("source_apps")} if body.get("source_apps") else {}),
                **({"recording_method": body.get("recording_method")} if body.get("recording_method") else {}),
                **({"device_model": body.get("device_model")} if body.get("device_model") else {}),
            }
            or None,
        )
        _save_health_state(health_store, effective_health_path)
        return {"success": True, "vital": row}

    @app.delete("/api/health/vitals/{vital_id}")
    async def qa_delete_health_vital(
        vital_id: str,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        u_state = _get_health_user(user)
        vitals = u_state.get("vitals", [])
        target = next((v for v in vitals if v.get("id") == vital_id), None)
        if not target:
            raise HTTPException(status_code=404, detail="Vital not found")
        if str(target.get("source") or "").lower() not in {"manual", "fitness_manual"}:
            raise HTTPException(
                status_code=403,
                detail="Synchronized health records are read-only and cannot be deleted manually",
            )
        u_state["vitals"] = [v for v in vitals if v.get("id") != vital_id]
        _save_health_state(health_store, effective_health_path)
        return {"success": True, "deleted_id": vital_id}

    @app.get("/api/health/vitals")
    async def qa_get_health_vitals(
        limit: int = 100,
        authorization: Optional[str] = Header(default=None),
    ):
        user = resolve_qa_user(authorization)
        u_state = _get_health_user(user)
        return {"vitals": u_state.get("vitals", [])[:limit]}

    @app.get("/api/health/documents")
    async def qa_get_health_documents(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        return {"documents": []}

    @app.get("/api/health/insights")
    async def qa_get_health_insights(authorization: Optional[str] = Header(default=None)):
        user = resolve_qa_user(authorization)
        u_state = _get_health_user(user)
        count = len(u_state.get("vitals", []))
        return {
            "insights": [
                {
                    "id": "ins-qa-1",
                    "title": "Apple Health Sync Active",
                    "summary": (
                        f"{count} fitness & vital metrics synced from Apple Health today."
                        if count > 0
                        else "Connect Apple Health to sync steps, sleep, heart rate, workouts, calories & vitals."
                    ),
                    "severity": "info",
                    "created_at": _now_iso(),
                }
            ]
        }

    @app.get("/api/health/food-recommendations")
    async def qa_get_food_recommendations(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        return {"recommendations": []}

    @app.get("/api/health/disease-profile")
    async def qa_get_disease_profile(authorization: Optional[str] = Header(default=None)):
        resolve_qa_user(authorization)
        return {"profile": {}}

    # ── Clean social stubs to avoid 404 noise on Discover/Profile ───────────

    @app.get("/api/users/{user_id}/following")
    @app.get("/api/users-v2/suggestions")
    @app.get("/api/users/suggestions")
    async def qa_empty_user_lists(authorization: Optional[str] = Header(default=None)):
        if authorization:
            resolve_qa_user(authorization)
        return {"items": [], "users": []}

    @app.get("/api/users/{user_id}/follow-counts")
    async def qa_follow_counts(authorization: Optional[str] = Header(default=None)):
        if authorization:
            resolve_qa_user(authorization)
        return {"followers_count": 12, "following_count": 8}
