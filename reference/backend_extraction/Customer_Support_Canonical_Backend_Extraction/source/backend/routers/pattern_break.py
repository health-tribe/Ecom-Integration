"""
Pattern Break — Game API
Based on class diagram: NpcType, GridPlot, CharState, DialogData, ScenarioData, ScriptStep, callAI
"""

from typing import List, Optional, Dict, Any
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from enum import Enum

from auth_deps import get_current_user
from database import service_client
from repositories.pattern_break import (
    list_npcs as list_npcs_from_rds,
    get_npc as get_npc_from_rds,
    list_scenarios as list_scenarios_from_rds,
    get_scenario as get_scenario_from_rds,
    list_grid_plots as list_grid_plots_from_rds,
    list_dialogs as list_dialogs_from_rds,
)

from google import genai
import os
from repositories.community_compat import batch2_table

# --- GEMINI CLIENT ---
GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")
gemini_client = genai.Client(api_key=GEMINI_API_KEY) if GEMINI_API_KEY else None

router = APIRouter()


# ==================== MODELS ====================

class NpcTypeCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=100)
    trait: str = Field(..., min_length=1, max_length=255)
    color: str = Field(..., min_length=3, max_length=20)  # hex color e.g. "#FF5733"

class NpcTypeUpdate(BaseModel):
    name: Optional[str] = Field(None, min_length=1, max_length=100)
    trait: Optional[str] = Field(None, min_length=1, max_length=255)
    color: Optional[str] = Field(None, min_length=3, max_length=20)

class GridPlotCreate(BaseModel):
    type: str = Field(..., min_length=1, max_length=50)
    subtype: str = Field(..., min_length=1, max_length=50)
    has_event: bool = False
    is_working: bool = False

class GridPlotUpdate(BaseModel):
    type: Optional[str] = Field(None, min_length=1, max_length=50)
    subtype: Optional[str] = Field(None, min_length=1, max_length=50)
    has_event: Optional[bool] = None
    is_working: Optional[bool] = None

class MsgDataCreate(BaseModel):
    role: str = Field(..., min_length=1, max_length=20)  # "user", "npc", "system"
    text: str = Field(..., min_length=1)

class DialogOptionCreate(BaseModel):
    label: str
    value: str

class DialogDataCreate(BaseModel):
    plot_id: int
    npc_id: str
    category: Optional[str] = None
    messages: List[MsgDataCreate] = []
    options: List[DialogOptionCreate] = []

class ScriptStepCreate(BaseModel):
    type: str = Field(..., min_length=1, max_length=50)  # "dialog", "action", "choice"
    speaker: Optional[str] = None
    text: Optional[str] = None
    action: Optional[str] = None
    facing: Optional[str] = None
    options: Optional[List[Dict[str, Any]]] = None
    grid_updates: Optional[List[Dict[str, Any]]] = None
    char_states: Optional[Dict[str, Any]] = None

class ScenarioDataCreate(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: Optional[str] = None
    category: str = Field(..., min_length=1, max_length=100)
    npc_id: str
    script: List[ScriptStepCreate] = []

class ScenarioDataUpdate(BaseModel):
    title: Optional[str] = Field(None, min_length=1, max_length=255)
    description: Optional[str] = None
    category: Optional[str] = Field(None, min_length=1, max_length=100)
    npc_id: Optional[str] = None
    script: Optional[List[ScriptStepCreate]] = None

class CallAIRequest(BaseModel):
    npc_role: str = Field(..., min_length=1)
    category: str = Field(..., min_length=1)
    history: List[MsgDataCreate] = []
    user_msg: str = Field(..., min_length=1)

class DialogSendRequest(BaseModel):
    message: str = Field(..., min_length=1)
    category: Optional[str] = None

class GameStateUpdate(BaseModel):
    zen: Optional[float] = None
    influence: Optional[int] = None
    score: Optional[int] = None
    day_count: Optional[int] = None
    is_on_break: Optional[bool] = None
    active_tool: Optional[str] = None
    game_state: Optional[str] = None


# ==================== NPC TYPES ====================

@router.get("/npcs")
def list_npcs(user_id: str = Depends(get_current_user)):
    """List all NPC types."""
    return list_npcs_from_rds()
@router.get("/npcs/{npc_id}")
def get_npc(npc_id: str, user_id: str = Depends(get_current_user)):
    """Get a single NPC type."""
    row = get_npc_from_rds(npc_id)
    if not row:
        raise HTTPException(status_code=404, detail="NPC not found")
    return row
@router.post("/npcs", status_code=201)
def create_npc(body: NpcTypeCreate, user_id: str = Depends(get_current_user)):
    """Create a new NPC type."""
    data = {"name": body.name, "trait": body.trait, "color": body.color}
    res = batch2_table("pb_npc_types").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create NPC")
    return res.data[0]

@router.put("/npcs/{npc_id}")
def update_npc(npc_id: str, body: NpcTypeUpdate, user_id: str = Depends(get_current_user)):
    """Update an NPC type."""
    update_data = {k: v for k, v in body.model_dump(exclude_none=True).items()}
    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")
    res = batch2_table("pb_npc_types").update(update_data).eq("id", npc_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="NPC not found")
    return res.data[0]

@router.delete("/npcs/{npc_id}")
def delete_npc(npc_id: str, user_id: str = Depends(get_current_user)):
    """Delete an NPC type."""
    batch2_table("pb_npc_types").delete().eq("id", npc_id).execute()
    return {"status": "deleted", "id": npc_id}


# ==================== GRID PLOTS ====================

@router.get("/grid")
def list_grid_plots(user_id: str = Depends(get_current_user)):
    """List all grid plots for the user's current game."""
    return list_grid_plots_from_rds(user_id)
@router.post("/grid", status_code=201)
def create_grid_plot(body: GridPlotCreate, user_id: str = Depends(get_current_user)):
    """Create a grid plot."""
    data = {
        "user_id": user_id,
        "type": body.type,
        "subtype": body.subtype,
        "has_event": body.has_event,
        "is_working": body.is_working,
    }
    res = batch2_table("pb_grid_plots").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create grid plot")
    return res.data[0]

@router.put("/grid/{plot_id}")
def update_grid_plot(plot_id: str, body: GridPlotUpdate, user_id: str = Depends(get_current_user)):
    """Update a grid plot."""
    update_data = {k: v for k, v in body.model_dump(exclude_none=True).items()}
    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")
    res = batch2_table("pb_grid_plots").update(update_data) \
        .eq("id", plot_id).eq("user_id", user_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Grid plot not found")
    return res.data[0]

@router.post("/grid/bulk")
def bulk_update_grid(plots: List[Dict[str, Any]], user_id: str = Depends(get_current_user)):
    """Bulk update multiple grid plots (for grid state sync)."""
    results = []
    for plot in plots:
        plot_id = plot.pop("id", None)
        if not plot_id:
            continue
        res = batch2_table("pb_grid_plots").update(plot) \
            .eq("id", plot_id).eq("user_id", user_id).execute()
        if res.data:
            results.append(res.data[0])
    return results


# ==================== SCENARIOS ====================

@router.get("/scenarios")
def list_scenarios(
    category: Optional[str] = None,
    user_id: str = Depends(get_current_user),
):
    """List all scenarios, optionally filtered by category."""
    return list_scenarios_from_rds(category)
@router.get("/scenarios/{scenario_id}")
def get_scenario(scenario_id: str, user_id: str = Depends(get_current_user)):
    """Get a scenario with its script steps and NPC data."""
    row = get_scenario_from_rds(scenario_id)
    if not row:
        raise HTTPException(status_code=404, detail="Scenario not found")
    return row
@router.post("/scenarios", status_code=201)
def create_scenario(body: ScenarioDataCreate, user_id: str = Depends(get_current_user)):
    """Create a scenario with script steps."""
    data = {
        "title": body.title,
        "description": body.description,
        "category": body.category,
        "npc_id": body.npc_id,
        "script": [step.model_dump() for step in body.script],
    }
    res = batch2_table("pb_scenarios").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create scenario")
    return res.data[0]

@router.put("/scenarios/{scenario_id}")
def update_scenario(scenario_id: str, body: ScenarioDataUpdate, user_id: str = Depends(get_current_user)):
    """Update a scenario."""
    update_data = {}
    for field, value in body.model_dump(exclude_none=True).items():
        if field == "script" and value is not None:
            update_data["script"] = [step if isinstance(step, dict) else step.model_dump() for step in value]
        else:
            update_data[field] = value
    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")
    res = batch2_table("pb_scenarios").update(update_data).eq("id", scenario_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Scenario not found")
    return res.data[0]

@router.delete("/scenarios/{scenario_id}")
def delete_scenario(scenario_id: str, user_id: str = Depends(get_current_user)):
    """Delete a scenario."""
    batch2_table("pb_scenarios").delete().eq("id", scenario_id).execute()
    return {"status": "deleted", "id": scenario_id}


# ==================== DIALOGS ====================

@router.get("/dialogs")
def list_dialogs(user_id: str = Depends(get_current_user)):
    """List all active dialogs for the user."""
    return list_dialogs_from_rds(user_id)
@router.post("/dialogs", status_code=201)
def create_dialog(body: DialogDataCreate, user_id: str = Depends(get_current_user)):
    """Create/open a new dialog with an NPC."""
    data = {
        "user_id": user_id,
        "plot_id": body.plot_id,
        "npc_id": body.npc_id,
        "category": body.category,
        "messages": [m.model_dump() for m in body.messages],
        "options": [o.model_dump() for o in body.options],
        "resolved": False,
    }
    res = batch2_table("pb_dialogs").insert(data).execute()
    if not res.data:
        raise HTTPException(status_code=500, detail="Failed to create dialog")
    return res.data[0]

@router.post("/dialogs/{dialog_id}/send")
def send_dialog_message(dialog_id: str, body: DialogSendRequest, user_id: str = Depends(get_current_user)):
    """Send a message in a dialog and get AI response."""
    # Fetch dialog
    dialog_res = (
        batch2_table("pb_dialogs")
        .select("*")
        .eq("id", dialog_id)
        .eq("user_id", user_id)
        .execute()
    )

    if not dialog_res.data:
        raise HTTPException(status_code=404, detail="Dialog not found")

    dialog = dialog_res.data[0]

    npc = {}
    npc_id = dialog.get("npc_id")

    if npc_id:
        npc_res = (
            batch2_table("pb_npc_types")
            .select("id, name, trait, color")
            .eq("id", npc_id)
            .execute()
        )

        if npc_res.data:
            npc = npc_res.data[0]

    dialog["pb_npc_types"] = npc
    messages = dialog.get("messages") or []

    # Add user message
    messages.append({"role": "user", "text": body.message})

    # Call AI
    category = body.category or dialog.get("category") or "general"
    ai_response = _call_ai(
        npc_role=npc.get("trait", "helpful colleague"),
        category=category,
        history=messages,
        user_msg=body.message,
    )

    # Add AI response
    messages.append({"role": "npc", "text": ai_response})

    # Update dialog
    batch2_table("pb_dialogs").update({
        "messages": messages,
        "category": category,
    }).eq("id", dialog_id).execute()

    return {"message": ai_response, "messages": messages}

@router.put("/dialogs/{dialog_id}/resolve")
def resolve_dialog(dialog_id: str, user_id: str = Depends(get_current_user)):
    """Mark a dialog as resolved."""
    res = batch2_table("pb_dialogs").update({"resolved": True}) \
        .eq("id", dialog_id).eq("user_id", user_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Dialog not found")
    return res.data[0]

@router.post("/dialogs/{dialog_id}/category")
def select_dialog_category(dialog_id: str, category: str = Query(...), user_id: str = Depends(get_current_user)):
    """Set the category for a dialog."""
    res = batch2_table("pb_dialogs").update({
        "category": category,
        "has_selected_category": True,
    }).eq("id", dialog_id).eq("user_id", user_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Dialog not found")
    return res.data[0]


# ==================== GAME STATE ====================

@router.get("/state")
def get_game_state(user_id: str = Depends(get_current_user)):
    """Get or create the user's game state."""
    res = batch2_table("pb_game_state").select("*").eq("user_id", user_id).execute()
    if res.data:
        return res.data[0]
    # Create default state
    default = {
        "user_id": user_id,
        "zen": 50.0,
        "influence": 0,
        "score": 0,
        "day_count": 1,
        "is_on_break": False,
        "active_tool": "observe",
        "game_state": "playing",
    }
    create_res = batch2_table("pb_game_state").insert(default).execute()
    if not create_res.data:
        raise HTTPException(status_code=500, detail="Failed to create game state")
    return create_res.data[0]

@router.put("/state")
def update_game_state(body: GameStateUpdate, user_id: str = Depends(get_current_user)):
    """Update the user's game state."""
    update_data = {k: v for k, v in body.model_dump(exclude_none=True).items()}
    if not update_data:
        raise HTTPException(status_code=400, detail="No fields to update")
    res = batch2_table("pb_game_state").update(update_data).eq("user_id", user_id).execute()
    if not res.data:
        raise HTTPException(status_code=404, detail="Game state not found")
    return res.data[0]

@router.post("/state/rewards")
def apply_rewards(zen_delta: int = Query(0), influence_delta: int = Query(0), user_id: str = Depends(get_current_user)):
    """Apply rewards (zen + influence deltas) to game state."""
    state_res = batch2_table("pb_game_state").select("zen, influence, score").eq("user_id", user_id).execute()
    if not state_res.data:
        raise HTTPException(status_code=404, detail="Game state not found")
    state = state_res.data[0]
    new_zen = max(0, min(100, (state.get("zen") or 50) + zen_delta))
    new_influence = max(0, (state.get("influence") or 0) + influence_delta)
    new_score = (state.get("score") or 0) + abs(influence_delta)
    res = batch2_table("pb_game_state").update({
        "zen": new_zen,
        "influence": new_influence,
        "score": new_score,
    }).eq("user_id", user_id).execute()
    return res.data[0] if res.data else {"zen": new_zen, "influence": new_influence, "score": new_score}


# ==================== AI SERVICE ====================

@router.post("/ai/chat")
def ai_chat(body: CallAIRequest, user_id: str = Depends(get_current_user)):
    """Call AI for NPC dialog response."""
    response = _call_ai(
        npc_role=body.npc_role,
        category=body.category,
        history=[m.model_dump() for m in body.history],
        user_msg=body.user_msg,
    )
    return {"response": response}


def _call_ai(npc_role: str, category: str, history: list, user_msg: str) -> str:
    """Internal AI call using Gemini."""
    try:
        if not gemini_client:
            return "I'm having trouble thinking right now. Try again later."

        system_prompt = f"""You are an NPC in a workplace simulation game called "Pattern Break".
Your role/personality: {npc_role}
The current conversation category: {category}

Rules:
- Stay in character as a workplace colleague
- Keep responses concise (1-3 sentences)
- Be realistic but engaging
- React to the player's choices naturally
- Never break the fourth wall
- If the category is about a workplace issue, provide realistic workplace dialog"""

        contents = []
        for msg in history:
            role = msg.get("role", "user")
            text = msg.get("text", "")
            contents.append(genai.types.Content(
                role="user" if role == "user" else "model",
                parts=[genai.types.Part(text=text)],
            ))
        contents.append(genai.types.Content(
            role="user",
            parts=[genai.types.Part(text=user_msg)],
        ))

        response = gemini_client.models.generate_content(
            model="gemini-flash-latest",
            contents=contents,
            config=genai.types.GenerateContentConfig(
                system_instruction=system_prompt,
            ),
        )
        return response.text.strip()
    except Exception as e:
        print(f"Pattern Break AI error: {e}")
        return "Hmm, let me think about that... Can you try again?"
