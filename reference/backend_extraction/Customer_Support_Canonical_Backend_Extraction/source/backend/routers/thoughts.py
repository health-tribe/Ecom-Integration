import logging
import random
import re
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field, field_validator

from auth_deps import get_current_user_optional
from database import service_client
from routers.admin import require_admin_role
from storage_service import (
    PUBLIC_MEDIA_SOURCE_BUCKETS,
    delete_object,
    resolve_storage_reference,
)
from repositories.thoughts import (
    list_categories as list_categories_from_rds,
    list_signals as list_signals_from_rds,
    list_assets as list_assets_from_rds,
    get_asset as get_asset_from_rds,
    list_thoughts as list_thoughts_from_rds,
    get_thought as get_thought_from_rds,
)
from repositories.community_compat import batch2_table

logger = logging.getLogger("healthtribe.thoughts")

router = APIRouter()

ASSET_CODE_PATTERN = re.compile(r"^([A-Z])([A-Z]{1,4})([0-9]{3})$")
ASSET_FORMATS = {"svg", "lottie"}


class ThoughtImportRow(BaseModel):
    category_id: str = Field(..., min_length=1, max_length=8)
    category_name: str = Field(..., min_length=1, max_length=200)
    signal_id: str = Field(..., min_length=1, max_length=8)
    signal_name: str = Field(..., min_length=1, max_length=200)
    thought_external_id: str = Field(..., min_length=1, max_length=120)
    thought_title: str = Field(..., min_length=1, max_length=500)
    ground: str = Field(..., min_length=1)
    reframe: str = Field(..., min_length=1)
    release: str = Field(..., min_length=1)
    take_action: str = Field(..., min_length=1)
    asset_code: str = Field(..., min_length=1, max_length=32)
    is_active: bool = True

    @field_validator("category_id", "signal_id", "asset_code")
    @classmethod
    def uppercase_code(cls, value: str) -> str:
        return value.strip().upper()


class ImportPayload(BaseModel):
    rows: List[ThoughtImportRow]


class AssetPayload(BaseModel):
    asset_code: str = Field(..., min_length=1, max_length=32)
    asset_url: str = Field(..., min_length=1, max_length=2000)
    asset_format: str = Field(..., min_length=1, max_length=20)
    description: Optional[str] = None

    @field_validator("asset_code")
    @classmethod
    def uppercase_asset_code(cls, value: str) -> str:
        return value.strip().upper()

    @field_validator("asset_format")
    @classmethod
    def valid_asset_format(cls, value: str) -> str:
        normalized = value.strip().lower()
        if normalized not in ASSET_FORMATS:
            raise ValueError("asset_format must be svg or lottie")
        return normalized


class ThoughtDeletePayload(BaseModel):
    ids: List[str]



def slugify(value: str) -> str:
    slug = re.sub(r"[^a-z0-9]+", "-", value.strip().lower()).strip("-")
    return slug or "item"


def parse_asset_code(asset_code: str) -> Dict[str, Any]:
    code = asset_code.strip().upper()
    match = ASSET_CODE_PATTERN.match(code)
    if not match:
        raise HTTPException(status_code=422, detail="asset_code must look like WF001, WAX001, RAN001")
    return {
        "asset_code": code,
        "category_id": match.group(1),
        "signal_id": match.group(2),
        "sequence_number": int(match.group(3)),
    }


def normalize_import_row(row: ThoughtImportRow) -> Dict[str, Any]:
    parsed = parse_asset_code(row.asset_code)
    if parsed["category_id"] != row.category_id or parsed["signal_id"] != row.signal_id:
        raise HTTPException(
            status_code=422,
            detail=f"asset_code {row.asset_code} must start with category_id + signal_id",
        )
    return {
        "category": {
            "category_id": row.category_id,
            "category_name": row.category_name.strip(),
            "slug": slugify(row.category_name),
            "is_active": True,
        },
        "signal": {
            "category_id": row.category_id,
            "signal_id": row.signal_id,
            "signal_name": row.signal_name.strip(),
            "slug": slugify(row.signal_name),
            "is_active": True,
        },
        "thought": {
            "thought_external_id": row.thought_external_id.strip(),
            "category_id": row.category_id,
            "signal_id": row.signal_id,
            "thought_title": row.thought_title.strip(),
            "ground": row.ground.strip(),
            "reframe": row.reframe.strip(),
            "release": row.release.strip(),
            "take_action": row.take_action.strip(),
            "asset_code": parsed["asset_code"],
            "is_active": row.is_active,
        },
    }


def flutter_thought(row: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "id": row["thought_external_id"],
        "l0_id": row["category_id"],
        "l1_id": row["signal_id"],
        "title": row["thought_title"],
        "ground": row["ground"],
        "reframe": row["reframe"],
        "release": row["release"],
        "take_action": row.get("take_action"),
        "external_id": row["thought_external_id"],
        "asset_code": row.get("asset_code"),
        "is_active": row.get("is_active", True),
        "created_at": row.get("created_at"),
        "updated_at": row.get("updated_at"),
    }


def link_asset(asset_code: str) -> Optional[str]:
    thought_res = batch2_table("thoughts") \
        .select("thought_external_id") \
        .eq("asset_code", asset_code) \
        .limit(1) \
        .execute()
    linked = thought_res.data[0]["thought_external_id"] if thought_res.data else None
    batch2_table("thought_assets") \
        .update({"linked_thought_id": linked}) \
        .eq("asset_code", asset_code) \
        .execute()
    return linked


def existing_asset_codes() -> set[str]:
    res = batch2_table("thought_assets").select("asset_code").execute()
    return {row["asset_code"] for row in (res.data or []) if row.get("asset_code")}


def _list_thoughts_supabase(
    l0_id: Optional[str] = None,
    l1_id: Optional[str] = None,
) -> List[Dict[str, Any]]:
    q = batch2_table("thoughts").select("*").eq("is_active", True)
    if l0_id:
        q = q.eq("category_id", l0_id.strip().upper())
    if l1_id:
        q = q.eq("signal_id", l1_id.strip().upper())
    res = q.order("created_at", desc=True).execute()
    assets = existing_asset_codes()
    return [
        flutter_thought(row)
        for row in (res.data or [])
        if row.get("asset_code") in assets
    ]


@router.get("/categories")
def list_categories(_uid: Optional[str] = Depends(get_current_user_optional)):
    try:
        return list_categories_from_rds()
    except Exception as exc:
        logger.error("List thought categories error: %s", exc)
        raise HTTPException(status_code=500, detail="Failed to fetch thought categories")
@router.get("/signals")
def list_signals(
    l0_id: Optional[str] = Query(None),
    _uid: Optional[str] = Depends(get_current_user_optional),
):
    try:
        return list_signals_from_rds(l0_id)
    except Exception as exc:
        logger.error("List thought signals error: %s", exc)
        raise HTTPException(status_code=500, detail="Failed to fetch thought signals")
@router.get("/map")
def get_thought_map(_uid: Optional[str] = Depends(get_current_user_optional)):
    categories = list_categories(_uid)
    signals = list_signals(None, _uid)
    thoughts = list_thoughts(None, None, _uid)
    thoughts_by_signal: Dict[str, List[Dict[str, Any]]] = {}
    for thought in thoughts:
        thoughts_by_signal.setdefault(thought["l1_id"], []).append(thought)
    signals_by_category: Dict[str, List[Dict[str, Any]]] = {}
    for signal in signals:
        signals_by_category.setdefault(signal["l0_id"], []).append({
            "l1": signal,
            "thoughts": thoughts_by_signal.get(signal["id"], []),
        })
    return [{"l0": category, "signals": signals_by_category.get(category["id"], [])} for category in categories]


@router.get("/search")
def search_thoughts(
    query: str = Query(..., min_length=1),
    _uid: Optional[str] = Depends(get_current_user_optional),
):
    rows = list_thoughts(None, None, _uid)
    needle = query.strip().lower()
    return [
        {**row, "rank": 1}
        for row in rows
        if needle in row.get("title", "").lower()
        or needle in row.get("ground", "").lower()
        or needle in row.get("reframe", "").lower()
        or needle in row.get("release", "").lower()
    ]


@router.get("/random")
def random_thought(
    l0_id: Optional[str] = Query(None),
    l1_id: Optional[str] = Query(None),
    _uid: Optional[str] = Depends(get_current_user_optional),
):
    rows = list_thoughts(l0_id, l1_id, _uid)
    if not rows:
        raise HTTPException(status_code=404, detail="No thoughts match the filter")
    return random.choice(rows)


@router.post("/bulk")
def bulk_fetch_thoughts(
    body: Dict[str, List[str]],
    _uid: Optional[str] = Depends(get_current_user_optional),
):
    thought_ids = body.get("thought_ids") or []
    if not thought_ids:
        raise HTTPException(status_code=422, detail="thought_ids is required")
    res = batch2_table("thoughts") \
        .select("*") \
        .in_("thought_external_id", thought_ids) \
        .eq("is_active", True) \
        .execute()
    assets = existing_asset_codes()
    return [flutter_thought(row) for row in (res.data or []) if row.get("asset_code") in assets]


@router.post("/recommend")
def recommend_thoughts(
    body: Dict[str, Any],
    _uid: Optional[str] = Depends(get_current_user_optional),
):
    rows = _list_thoughts_supabase(body.get("l0_id"), body.get("l1_id"))
    return [{**row, "score": 1.0} for row in rows[:10]]



@router.get("/admin/thoughts")
def admin_list_thoughts(_admin: str = Depends(require_admin_role)):
    """List all thoughts for the admin console, including inactive rows."""
    try:
        res = batch2_table("thoughts") \
            .select("*") \
            .order("created_at", desc=True) \
            .execute()

        return [
            flutter_thought(row)
            for row in (res.data or [])
        ]
    except Exception as exc:
        logger.error("Admin list thoughts error: %s", exc)
        raise HTTPException(
            status_code=500,
            detail="Failed to fetch admin thoughts",
        )


@router.get("/export")
def export_thoughts(_admin: str = Depends(require_admin_role)):
    """Export thoughts in the learn-hub import/export shape."""
    try:
        category_res = batch2_table("thought_categories") \
            .select("*") \
            .execute()

        signal_res = batch2_table("thought_signals") \
            .select("*") \
            .execute()

        thought_res = batch2_table("thoughts") \
            .select("*") \
            .order("created_at", desc=False) \
            .execute()

        category_names = {
            row["category_id"]: row.get("category_name") or row["category_id"]
            for row in (category_res.data or [])
            if row.get("category_id")
        }

        signal_names = {
            (
                row.get("category_id"),
                row.get("signal_id"),
            ): row.get("signal_name") or row.get("signal_id")
            for row in (signal_res.data or [])
            if row.get("signal_id")
        }

        return [
            {
                "category_id": row.get("category_id"),
                "category_name": category_names.get(
                    row.get("category_id"),
                    row.get("category_id"),
                ),
                "signal_id": row.get("signal_id"),
                "signal_name": signal_names.get(
                    (
                        row.get("category_id"),
                        row.get("signal_id"),
                    ),
                    row.get("signal_id"),
                ),
                "thought_external_id": row.get("thought_external_id"),
                "thought_title": row.get("thought_title"),
                "ground": row.get("ground"),
                "reframe": row.get("reframe"),
                "release": row.get("release"),
                "take_action": row.get("take_action"),
                "lottie_url": row.get("lottie_url"),
                "asset_code": row.get("asset_code"),
                "is_active": row.get("is_active", True),
            }
            for row in (thought_res.data or [])
        ]
    except Exception as exc:
        logger.error("Export thoughts error: %s", exc)
        raise HTTPException(
            status_code=500,
            detail="Failed to export thoughts",
        )


@router.post("/admin/delete")
def admin_delete_thoughts(
    payload: ThoughtDeletePayload,
    _admin: str = Depends(require_admin_role),
):
    """Soft-delete thoughts and unlink connected thought assets."""
    thought_ids = list({
        value.strip()
        for value in payload.ids
        if value and value.strip()
    })

    if not thought_ids:
        raise HTTPException(
            status_code=422,
            detail="ids is required",
        )

    try:
        existing_res = batch2_table("thoughts") \
            .select("thought_external_id") \
            .in_("thought_external_id", thought_ids) \
            .execute()

        existing_ids = {
            row["thought_external_id"]
            for row in (existing_res.data or [])
            if row.get("thought_external_id")
        }

        active_res = batch2_table("thoughts") \
            .select("thought_external_id") \
            .in_("thought_external_id", thought_ids) \
            .eq("is_active", True) \
            .execute()

        active_ids = {
            row["thought_external_id"]
            for row in (active_res.data or [])
            if row.get("thought_external_id")
        }

        if active_ids:
            batch2_table("thoughts") \
                .update({"is_active": False}) \
                .in_("thought_external_id", list(active_ids)) \
                .execute()

            batch2_table("thought_assets") \
                .update({"linked_thought_id": None}) \
                .in_("linked_thought_id", list(active_ids)) \
                .execute()

        return {
            "requested": len(thought_ids),
            "deleted": len(active_ids),
            "missing": [
                thought_id
                for thought_id in thought_ids
                if thought_id not in existing_ids
            ],
        }

    except Exception as exc:
        logger.error("Admin delete thoughts error: %s", exc)
        raise HTTPException(
            status_code=500,
            detail="Failed to delete thoughts",
        )


@router.get("/assets")
def list_assets(_uid: Optional[str] = Depends(get_current_user_optional)):
    try:
        return list_assets_from_rds()
    except Exception as exc:
        logger.error("List thought assets error: %s", exc)
        raise HTTPException(status_code=500, detail="Failed to fetch thought assets")
@router.get("/assets/{asset_code}")
def get_asset(asset_code: str, _uid: Optional[str] = Depends(get_current_user_optional)):
    try:
        row = get_asset_from_rds(asset_code)
        if not row:
            raise HTTPException(status_code=404, detail="Asset not found")
        return row
    except HTTPException:
        raise
    except Exception as exc:
        logger.error("Get thought asset error: %s", exc)
        raise HTTPException(status_code=500, detail="Failed to fetch thought asset")
@router.get("/")
def list_thoughts(
    l0_id: Optional[str] = Query(None),
    l1_id: Optional[str] = Query(None),
    _uid: Optional[str] = Depends(get_current_user_optional),
):
    try:
        return list_thoughts_from_rds(l0_id, l1_id)
    except Exception as exc:
        logger.error("List thoughts error: %s", exc)
        raise HTTPException(status_code=500, detail="Failed to fetch thoughts")

@router.delete("/assets/{asset_code}")
def delete_thought_asset(
    asset_code: str,
    _admin: str = Depends(require_admin_role),
):
    """Delete an unused thought asset from public media S3 and RDS."""
    code = asset_code.strip().upper()

    try:
        active_res = batch2_table("thoughts") \
            .select("thought_external_id") \
            .eq("asset_code", code) \
            .eq("is_active", True) \
            .execute()

        if active_res.data:
            raise HTTPException(
                status_code=409,
                detail="Cannot delete asset connected to an active thought",
            )

        asset_res = batch2_table("thought_assets") \
            .select("*") \
            .eq("asset_code", code) \
            .limit(1) \
            .execute()

        if not asset_res.data:
            raise HTTPException(
                status_code=404,
                detail="Thought asset not found",
            )

        asset = asset_res.data[0]
        asset_url = asset.get("asset_url")
        storage_deleted = 0

        if asset_url:
            resolved = resolve_storage_reference(asset_url)

            if resolved:
                source_bucket, object_path = resolved

                if source_bucket not in PUBLIC_MEDIA_SOURCE_BUCKETS:
                    raise HTTPException(
                        status_code=400,
                        detail="Thought asset is not public media",
                    )

                delete_object(
                    source_bucket,
                    object_path,
                    private=False,
                )
                storage_deleted = 1

        batch2_table("thought_assets") \
            .delete() \
            .eq("asset_code", code) \
            .execute()

        return {
            "requested": 1,
            "deleted": 1,
            "storage_deleted": storage_deleted,
            "missing": [],
        }

    except HTTPException:
        raise
    except Exception as exc:
        logger.error(
            "Delete thought asset error for %s: %s",
            code,
            exc,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to delete thought asset",
        )


@router.get("/{thought_id}")
def get_thought(thought_id: str, _uid: Optional[str] = Depends(get_current_user_optional)):
    try:
        row = get_thought_from_rds(thought_id)

        if not row:
            raise HTTPException(status_code=404, detail="Thought not found")

        if row.get("__missing_asset__"):
            raise HTTPException(status_code=404, detail="Thought asset not found")

        return row
    except HTTPException:
        raise
    except Exception as exc:
        logger.error("Get thought error: %s", exc)
        raise HTTPException(status_code=500, detail="Failed to fetch thought")
@router.post("/import")
def import_thoughts(payload: ImportPayload, _admin: str = Depends(require_admin_role)):
    result = {
        "categories_created": 0,
        "categories_updated": 0,
        "signals_created": 0,
        "signals_updated": 0,
        "thoughts_created": 0,
        "thoughts_updated": 0,
        "asset_references_processed": 0,
        "skipped": 0,
        "errors": [],
    }

    for index, row in enumerate(payload.rows, start=2):
        try:
            normalized = normalize_import_row(row)
            category = normalized["category"]
            signal = normalized["signal"]
            thought = normalized["thought"]

            existing_category = batch2_table("thought_categories") \
                .select("category_id") \
                .eq("category_id", category["category_id"]) \
                .limit(1) \
                .execute()
            batch2_table("thought_categories").upsert(category, on_conflict="category_id").execute()
            result["categories_updated" if existing_category.data else "categories_created"] += 1

            existing_signal = batch2_table("thought_signals") \
                .select("id") \
                .eq("category_id", signal["category_id"]) \
                .eq("signal_id", signal["signal_id"]) \
                .limit(1) \
                .execute()
            batch2_table("thought_signals").upsert(signal, on_conflict="category_id,signal_id").execute()
            result["signals_updated" if existing_signal.data else "signals_created"] += 1

            existing_thought = batch2_table("thoughts") \
                .select("thought_external_id") \
                .eq("thought_external_id", thought["thought_external_id"]) \
                .limit(1) \
                .execute()
            batch2_table("thoughts").upsert(thought, on_conflict="thought_external_id").execute()
            result["thoughts_updated" if existing_thought.data else "thoughts_created"] += 1

            link_asset(thought["asset_code"])
            result["asset_references_processed"] += 1
        except Exception as exc:
            result["skipped"] += 1
            message = exc.detail if isinstance(exc, HTTPException) else str(exc)
            result["errors"].append({"row": index, "message": message})

    return result


@router.post("/assets")
def upsert_asset(payload: AssetPayload, _admin: str = Depends(require_admin_role)):
    parsed = parse_asset_code(payload.asset_code)
    row = {
        **parsed,
        "asset_url": payload.asset_url,
        "asset_format": payload.asset_format,
        "description": payload.description,
    }
    try:
        batch2_table("thought_assets").upsert(row, on_conflict="asset_code").execute()
        linked = link_asset(parsed["asset_code"])
        return {**row, "linked_thought_id": linked}
    except Exception as exc:
        logger.error("Upsert thought asset error: %s", exc)
        raise HTTPException(status_code=500, detail="Failed to save thought asset")

