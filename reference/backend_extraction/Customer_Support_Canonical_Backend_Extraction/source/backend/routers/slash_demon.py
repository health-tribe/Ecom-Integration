

from typing import List, Optional, Dict, Any
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from auth_deps import get_current_user
from database import service_client
from repositories.slash_demon import get_pathways
from repositories.community_compat import batch2_table

router = APIRouter()

# ==================== MODELS ====================

class L3Model(BaseModel):
    ground: str
    reframe: str
    release: str

class ThoughtModel(BaseModel):
    id: str
    text: str
    l3: L3Model

class SignalModel(BaseModel):
    l1_id: str
    label: str
    thoughts: List[ThoughtModel]

class CategoryModel(BaseModel):
    l0_id: str
    label: str
    signals: List[SignalModel]

class ResetRequest(BaseModel):
    metadata: Dict[str, Any]
    database: List[CategoryModel]

# ==================== ENDPOINTS ====================

@router.get("/pathways")
def list_pathways(
    l0_id: Optional[str] = None,
    l1_id: Optional[str] = None,
    user_id: str = Depends(get_current_user)
):
    """List all mapped pathways."""
    return get_pathways(
        l0_id=l0_id,
        l1_id=l1_id,
    )

@router.post("/reset")
def reset_slash_demon(body: ResetRequest, user_id: str = Depends(get_current_user)):
    """
    Reset the Slash Demon mapping matrix.
    Deletes all existing pathways and inserts from the provided JSON.
    """
    # 1. Clear existing
    batch2_table("sd_pathways").delete().neq("id", "00000000-0000-0000-0000-000000000000").execute()

    # 2. Prepare bulk insert
    to_insert = []
    for category in body.database:
        for signal in category.signals:
            for thought in signal.thoughts:
                to_insert.append({
                    "l0_id": category.l0_id,
                    "l0_label": category.label,
                    "l1_id": signal.l1_id,
                    "l1_label": signal.label,
                    "thought_id": thought.id,
                    "text": thought.text,
                    "ground": thought.l3.ground,
                    "reframe": thought.l3.reframe,
                    "release": thought.l3.release
                })

    if not to_insert:
        return {"status": "success", "inserted": 0}

    # 3. Bulk insert
    # Supabase/PostgREST handles bulk insert with list of dicts
    res = batch2_table("sd_pathways").insert(to_insert).execute()
    
    if hasattr(res, 'error') and res.error:
        raise HTTPException(status_code=500, detail=str(res.error))

    return {
        "status": "success",
        "inserted": len(to_insert),
        "version": body.metadata.get("version", "unknown")
    }
