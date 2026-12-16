"""
Public Wellness intake router.

Powers the "Celebrate You" wellness page at /wellness/celebrate-you on the
learn-hub web app. Open POST endpoints (no auth) for image extraction and
final submission; admin endpoints for reviewing entries.

Flow:
  1. User uploads or photographs a paper/digital report.
  2. POST /api/events/wellness/extract  → Gemini reads the image, returns
     structured vitals JSON + uploads original to wellness-uploads bucket.
  3. User reviews + edits the auto-filled form, fills in any extras.
  4. POST /api/events/wellness/submit   → backend re-runs Gemini for the
     full analysis (incorporating all uploaded images), stores everything.
"""

import base64
import io
import json
import logging
import re
import time
import uuid as uuid_mod
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, File, HTTPException, Request, UploadFile
from pydantic import BaseModel, Field

from routers.admin import require_admin_role
from repositories.community_compat import final_db_table
from repositories.wellness import insert_wellness_submission, list_wellness_submissions
from google.genai import types as genai_types
from services.moderation_media import validate_media_signature
from storage_service import delete_object, get_object_bytes, presigned_get_url, put_object_bytes
from routers.health import (
    GEMINI_MODEL,
    MAX_IMAGE_SIZE,
    _gemini_generate,
    _require_gemini,
    gemini_client,
)

# Wellness accepts more types than image-only endpoints — paper forms,
# lab PDFs, smart-watch screenshots all welcome.
ALLOWED_WELLNESS_TYPES = {
    "image/jpeg",
    "image/png",
    "image/webp",
    "image/gif",
    "image/heic",
    "image/heif",
    "application/pdf",
}
MAX_WELLNESS_SIZE = 15 * 1024 * 1024  # 15 MB — PDFs can be larger than the image cap

logger = logging.getLogger("healthtribe.wellness")

router = APIRouter()

WELLNESS_BUCKET = "wellness-uploads"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _validate_wellness_signature(contents: bytes, content_type: str) -> None:
    if content_type == "application/pdf":
        if not contents.lstrip().startswith(b"%PDF-"):
            raise HTTPException(status_code=400, detail="Invalid PDF file signature")
        return
    if content_type in {"image/heic", "image/heif"}:
        if len(contents) < 12 or contents[4:8] != b"ftyp":
            raise HTTPException(status_code=400, detail="Invalid HEIC/HEIF file signature")
        return
    is_valid, sig_error = validate_media_signature(contents, content_type)
    if not is_valid:
        raise HTTPException(status_code=400, detail=sig_error or "Invalid file signature")


def _strip_json_fences(text: str) -> str:
    text = (text or "").strip()
    if text.startswith("```"):
        text = text.split("\n", 1)[1] if "\n" in text else text[3:]
    if text.endswith("```"):
        text = text[:-3]
    if text.lower().startswith("json"):
        text = text[4:]
    return text.strip()


def _parse_json_object(text: str) -> Dict[str, Any]:
    """Best-effort: strip fences, find outermost {...}, parse."""
    cleaned = _strip_json_fences(text)
    match = re.search(r"\{[\s\S]*\}", cleaned)
    if not match:
        raise ValueError("No JSON object found in response")
    return json.loads(match.group(0))


def _upload_to_storage(content: bytes, content_type: str, suffix: str = "") -> Optional[str]:
    """Uploads bytes to wellness-uploads, returns storage path. Best-effort."""
    try:
        ext_map = {
            "image/jpeg": ".jpg",
            "image/png": ".png",
            "image/webp": ".webp",
            "image/gif": ".gif",
            "image/heic": ".heic",
            "image/heif": ".heif",
            "application/pdf": ".pdf",
        }
        ext = ext_map.get(content_type, ".bin")
        path = f"{datetime.utcnow().strftime('%Y/%m/%d')}/{uuid_mod.uuid4().hex}{suffix}{ext}"
        put_object_bytes(
            WELLNESS_BUCKET,
            path,
            content,
            content_type,
            private=True,
        )
        return path
    except Exception as e:
        logger.warning("Wellness upload failed: %s", e)
        return None


def _signed_url(path: str, expires_in_seconds: int = 60 * 60 * 24 * 7) -> Optional[str]:
    """Generate a signed URL (default 7-day) for an admin-only image."""
    try:
        return presigned_get_url(
            WELLNESS_BUCKET,
            path,
            private=True,
            expires_in=expires_in_seconds,
        )
    except Exception as e:
        logger.warning("Wellness signed URL failed for %s: %s", path, e)
        return None


# ---------------------------------------------------------------------------
# Models
# ---------------------------------------------------------------------------

class WellnessExtractResponse(BaseModel):
    extracted: Dict[str, Any] = Field(default_factory=dict)
    image_path: Optional[str] = None


class WellnessSubmitBody(BaseModel):
    event_slug: str = Field(min_length=1, max_length=80)
    # Contact (all optional)
    name: Optional[str] = None
    email: Optional[str] = None
    mobile: Optional[str] = None
    age: Optional[int] = None
    stage: Optional[str] = None
    # Vitals — anything goes; backend stores as JSONB
    vitals: Dict[str, Any] = Field(default_factory=dict)
    # What Gemini already extracted from uploads (merged across images)
    extracted: Dict[str, Any] = Field(default_factory=dict)
    # Storage paths returned from /extract
    image_paths: List[str] = Field(default_factory=list)


class WellnessSubmitResponse(BaseModel):
    id: str
    analysis: Dict[str, Any]


# ---------------------------------------------------------------------------
# Prompts
# ---------------------------------------------------------------------------

EXTRACT_PROMPT = """You are extracting structured health and biometric data from one or more images.
The images may be paper intake forms, lab reports, smart-watch dashboards, fitness app
screenshots, body composition reports, doctor's notes, or wellness worksheets.

Read all numbers and labels carefully. Convert units when needed (lbs -> kg, ft/in -> cm,
mmol/L glucose -> mg/dL, etc.).

Return ONLY a single JSON object — no commentary, no markdown fences. Use this exact shape,
including ONLY the keys for which you found a clear value. Omit keys you didn't find.
DO NOT guess or hallucinate values:

{
  "name": "string (only if visible)",
  "email": "string",
  "mobile": "string",
  "age": number,
  "stage": "Premenopausal | Perimenopausal | Postmenopausal | Pregnant | Breastfeeding | Not applicable",
  "weight_kg": number,
  "height_cm": number,
  "waist_cm": number,
  "hips_cm": number,
  "neck_cm": number,
  "bp_systolic": number,
  "bp_diastolic": number,
  "heart_rate": number,
  "fasting_glucose": number,
  "glucose_fasting": "Yes | No",
  "hba1c": number,
  "cholesterol_total": number,
  "hdl": number,
  "ldl": number,
  "triglycerides": number,
  "vitamin_d": number,
  "hemoglobin": number,
  "tsh": number,
  "sleep_hrs": number,
  "activity": "Sedentary (desk-based) | Lightly active | Moderately active | Very active | Athletic / training daily",
  "hypercholesterolemia": "Yes | No",
  "heart_risk": "Yes | No",
  "back_pain": true | false,
  "diastasis_recti": true | false,
  "knee_pain": true | false,
  "edema": true | false,
  "balance_time_sec": number,
  "wall_squat_time_sec": number,
  "plank_hold_sec": number,
  "notes": "string — pull any conditions, medications, allergies, doctor's notes"
}

Conversions:
- glucose mmol/L -> mg/dL: × 18
- cholesterol/HDL/LDL mmol/L -> mg/dL: × 38.67
- triglycerides mmol/L -> mg/dL: × 88.57
- vitamin D nmol/L -> ng/mL: ÷ 2.5
- hemoglobin g/L -> g/dL: ÷ 10

Return strict, parseable JSON only."""


def _compute_metrics(vitals: Dict[str, Any], extracted: Dict[str, Any]) -> Dict[str, Any]:
    """Compute derived metrics server-side so Gemini has hard numbers to reference."""
    def n(*keys: str) -> Optional[float]:
        for k in keys:
            for src in (vitals, extracted):
                v = src.get(k) if isinstance(src, dict) else None
                if isinstance(v, (int, float)):
                    return float(v)
                if isinstance(v, str):
                    try:
                        return float(v)
                    except (TypeError, ValueError):
                        continue
        return None

    weight = n("weight_kg")
    height = n("height_cm")
    waist = n("waist_cm")
    hips = n("hips_cm")

    metrics: Dict[str, Any] = {}
    if weight and height and height > 0:
        bmi = round(weight / ((height / 100) ** 2), 1)
        metrics["bmi"] = bmi
        if bmi < 18.5:
            metrics["bmi_band"] = "underweight"
        elif bmi < 25:
            metrics["bmi_band"] = "healthy"
        elif bmi < 30:
            metrics["bmi_band"] = "overweight"
        else:
            metrics["bmi_band"] = "obese"
    if waist and hips and hips > 0:
        metrics["whr"] = round(waist / hips, 2)
    if waist and height and height > 0:
        metrics["whtr"] = round(waist / height, 2)

    bp_sys = n("bp_systolic")
    bp_dia = n("bp_diastolic")
    if bp_sys and bp_dia:
        if bp_sys < 120 and bp_dia < 80:
            metrics["bp_band"] = "normal"
        elif bp_sys < 130 and bp_dia < 80:
            metrics["bp_band"] = "elevated"
        elif bp_sys < 140 or bp_dia < 90:
            metrics["bp_band"] = "stage1_hypertension"
        else:
            metrics["bp_band"] = "stage2_hypertension"

    glu = n("fasting_glucose")
    if glu:
        if glu < 100:
            metrics["glucose_band"] = "normal"
        elif glu < 126:
            metrics["glucose_band"] = "prediabetic"
        else:
            metrics["glucose_band"] = "diabetic_range"

    hba1c = n("hba1c")
    if hba1c:
        if hba1c < 5.7:
            metrics["hba1c_band"] = "normal"
        elif hba1c < 6.5:
            metrics["hba1c_band"] = "prediabetic"
        else:
            metrics["hba1c_band"] = "diabetic_range"

    chol = n("cholesterol_total")
    if chol:
        metrics["cholesterol_band"] = "desirable" if chol < 200 else ("borderline" if chol < 240 else "high")

    return metrics


def _build_analysis_prompt(payload: Dict[str, Any], computed: Dict[str, Any]) -> str:
    return f"""You are a warm, knowledgeable wellness companion writing for a Mother's Day
self-care experience. Tone: informative, balanced, gentle — never alarmist or preachy.
Address the person warmly but briefly. Use plain non-clinical language.

CRITICAL: Your output MUST be data-driven. Every observation must reference a specific
number from the input. Do not produce generic wellness fluff. If a value is borderline or
out-of-range, say so clearly with the actual reading. If a value is healthy, name it.

Here is what they have shared:

{json.dumps(payload, indent=2, default=str)}

Server has pre-computed these derived metrics (use them verbatim where applicable):

{json.dumps(computed, indent=2)}

Return ONLY a single JSON object (no markdown, no commentary), in exactly this shape:

{{
  "greeting": "Short, warm 1-line greeting (use the name if given, else 'Hello, lovely').",
  "headline": "1-line summary of the overall picture (<=14 words). Reference at least one specific reading.",
  "metrics": [
    {{ "label": "BMI", "value": "24.5", "unit": "kg/m²", "tag": "good|watch|attn|neutral", "note": "<=10 words referencing the number" }}
  ],
  "highlights": [
    "3-6 observations. Each MUST cite an actual number from the data (e.g. 'Your **BP of 128/82** is in the elevated band'). Strengths first, then notes. Each <=24 words. Use **bold** for the key term."
  ],
  "metabolic_screening": "3-5 sentences interpreting the metabolic picture using actual values (glucose, HbA1c, lipids, BP, BMI, WHR). Reference numbers, name bands (normal/borderline/high), and explain in plain language what the pattern suggests. Do not diagnose.",
  "metabolic_risks": [
    "2-5 specific risk patterns the data flags (e.g. 'Insulin resistance signal — fasting glucose 105 + HbA1c 5.7 + WHR 0.84 together suggest early prediabetes'). Each <=28 words. Cite the numbers."
  ],
  "food_recommendations": {{
    "include_more": ["6-10 specific foods, each with a 4-8 word reason tied to data (e.g. 'Lentils — steady energy + iron for low Hb 11.2')"],
    "moderate": ["3-6 specific foods/categories with a brief reason tied to data"],
    "hydration_note": "1-2 sentence hydration suggestion calibrated to their activity level"
  }},
  "exercise": [
    "5-7 movement suggestions. MUST cover: (1) the role of STRENGTH TRAINING for muscle, bone density, metabolic health — especially relevant for women in peri/postmenopausal stages — with concrete progression (frequency, sets, intensity); (2) NEAT (Non-Exercise Activity Thermogenesis) — daily walking, taking stairs, standing, fidgeting — explicitly named with at least one bullet on increasing daily steps / breaks from sitting; (3) cardio appropriate to activity level; (4) mobility / flexibility if symptoms present. Calibrate to the user's activity level, life stage AND reported symptoms (back pain, knee pain, diastasis recti, edema). Each <=26 words. Cite symptom/value if relevant."
  ],
  "sleep": [
    "4-6 sleep practices. MUST cover sleep CONSISTENCY (same wake time daily), duration vs the recommended 7-9 hrs, sleep hygiene (light/screen/temperature), and the link between sleep and metabolic markers if HbA1c/glucose/cortisol-stress hints are present. Each <=24 words. Cite the user's sleep_hrs and stress level if reported."
  ],
  "sunlight": [
    "4-5 sunlight practices. MUST cover: morning bright-light exposure for CIRCADIAN regulation; midday direct skin exposure for VITAMIN D synthesis (with India-appropriate timing — early morning + late afternoon to balance UV); how sunlight supports MOOD + sleep cycle; rough duration guidance by skin tone. Each <=24 words."
  ],
  "vitamin_d": {{
    "status": "1-line read on their vitamin D status using the actual ng/mL value if provided, or 'unknown' note if not",
    "foods": ["4-6 vitamin D-rich foods relevant to Indian/vegetarian diets where applicable (e.g. fortified milk, mushrooms exposed to sun, eggs, fatty fish)"],
    "sun_exposure": "1-2 sentence guidance on direct sun exposure timing and duration",
    "supplementation_note": "1-2 sentence non-medical guidance on when supplementation conversations with a doctor make sense, referencing the specific reading if available"
  }},
  "other_insights": [
    "2-5 additional data-driven insights that don't fit elsewhere — life-stage hormones, hydration patterns, posture/symptom links, recovery markers. Each <=24 words. Cite specific data."
  ],
  "follow_up": ["0-5 items worth discussing with a doctor IF the data warrants it. Reference the specific reading. Be specific but non-alarmist. Empty array if nothing stands out."],
  "closing": "A warm 1-2 sentence closing note honouring the Mother's Day spirit."
}}

Tag rules for metrics array:
- "good" = within healthy/optimal range
- "watch" = borderline / worth keeping an eye on
- "attn" = clearly outside typical range (use only when warranted)
- "neutral" = informational / not categorisable

REQUIREMENTS:
- Compute and include BMI, Waist-to-Hip Ratio, and Waist-to-Height Ratio whenever inputs allow
- Always include BP, HR, glucose, HbA1c, lipids, sleep as metrics if values are present
- For each metric, include unit and a one-line note that references the actual value
- Highlights MUST reference specific numbers, not vague phrases
- Where data is missing, omit that metric — never fabricate
- Output ONLY valid JSON, no markdown fences, no leading commentary
- This is a wellness companion, NOT a medical diagnosis"""


# ---------------------------------------------------------------------------
# Public endpoints
# ---------------------------------------------------------------------------

@router.post("/extract", response_model=WellnessExtractResponse)
async def wellness_extract(image: UploadFile = File(...)):
    """Public — uploads one image, returns Gemini-extracted vitals JSON.

    Also stores the original image in the wellness-uploads bucket so the admin
    view + the analysis pass can reference it later.
    """
    _require_gemini()

    content_type = image.content_type
    if not content_type or content_type not in ALLOWED_WELLNESS_TYPES:
        raise HTTPException(
            status_code=400,
            detail=f"Unsupported file type: {content_type}. Use JPG/PNG/WebP/HEIC images or PDF.",
        )

    image_bytes = await image.read()
    if not image_bytes:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(image_bytes) > MAX_WELLNESS_SIZE:
        raise HTTPException(status_code=400, detail="File too large. Max 15 MB.")
    _validate_wellness_signature(image_bytes, content_type)

    storage_path = _upload_to_storage(image_bytes, content_type, suffix="-extract")

    try:
        b64 = base64.b64encode(image_bytes).decode("utf-8")
        response = _gemini_generate(
            GEMINI_MODEL,
            [
                {
                    "role": "user",
                    "parts": [
                        genai_types.Part.from_bytes(data=image_bytes, mime_type=content_type),
                        {"text": EXTRACT_PROMPT},
                    ],
                }
            ],
        )
        text = (response.text or "").strip()
        try:
            extracted = _parse_json_object(text)
        except Exception:
            logger.warning("Wellness extract: AI returned non-JSON: %s", text[:300])
            extracted = {}
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Wellness extract Gemini error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to read image")

    # Drop empty/null values
    if isinstance(extracted, dict):
        extracted = {
            k: v for k, v in extracted.items()
            if v not in (None, "", [], {}) and not (isinstance(v, float) and v != v)
        }
    else:
        extracted = {}

    return WellnessExtractResponse(extracted=extracted, image_path=storage_path)


@router.post("/submit", response_model=WellnessSubmitResponse, status_code=201)
def wellness_submit(body: WellnessSubmitBody, request: Request):
    """Public — runs Gemini wellness analysis on the combined data and stores it."""
    _require_gemini()

    # Build the payload Gemini will see for analysis
    computed = _compute_metrics(body.vitals or {}, body.extracted or {})
    analysis_input = {
        "name": body.name,
        "age": body.age,
        "stage": body.stage,
        "vitals": body.vitals,
        "extracted_from_images": body.extracted,
        "image_count": len(body.image_paths or []),
    }

    prompt = _build_analysis_prompt(analysis_input, computed)

    clean_paths: List[str] = []
    for raw_path in (body.image_paths or [])[:6]:
        p = str(raw_path or "").strip().lstrip("/")
        if p.startswith(f"{WELLNESS_BUCKET}/"):
            p = p[len(f"{WELLNESS_BUCKET}/"):]
        if not p or "\\" in p or ".." in p.split("/"):
            raise HTTPException(status_code=400, detail="Invalid wellness image path")
        clean_paths.append(p)

    # Optionally re-feed the uploaded images into the analysis call for richer context.
    contents: List[Any] = []
    parts: List[Any] = []
    for path in clean_paths:  # cap at 6 images for token safety
        try:
            data = get_object_bytes(WELLNESS_BUCKET, path, private=True, max_bytes=MAX_WELLNESS_SIZE)
            mime = "image/jpeg"
            if path.endswith(".png"):
                mime = "image/png"
            elif path.endswith(".webp"):
                mime = "image/webp"
            elif path.endswith(".gif"):
                mime = "image/gif"
            elif path.endswith(".heic"):
                mime = "image/heic"
            elif path.endswith(".heif"):
                mime = "image/heif"
            elif path.endswith(".pdf"):
                mime = "application/pdf"
            parts.append(genai_types.Part.from_bytes(data=data, mime_type=mime))
        except Exception as e:
            logger.warning("Wellness analysis: re-download of %s failed: %s", path, e)
    parts.append({"text": prompt})
    contents.append({"role": "user", "parts": parts})

    try:
        response = _gemini_generate(GEMINI_MODEL, contents)
        text = (response.text or "").strip()
        analysis = _parse_json_object(text)
    except HTTPException:
        raise
    except Exception as e:
        logger.error("Wellness analysis Gemini error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to generate analysis")

    payload = {
        "event_slug": body.event_slug,
        "name": (body.name or "").strip() or None,
        "email": (body.email or "").strip() or None,
        "mobile": re.sub(r"\D", "", body.mobile or "")[:15] or None,
        "age": body.age,
        "stage": (body.stage or "").strip() or None,
        "vitals": body.vitals or {},
        "extracted": body.extracted or {},
        "analysis": analysis,
        "image_paths": clean_paths,
        "user_agent": (request.headers.get("user-agent") or "")[:500],
        "ip_address": (request.client.host if request.client else None),
    }

    # Save to DB — but never let a save failure swallow the analysis we already
    # generated for the user. Log and continue with a synthetic ID instead.
    submission_id: Optional[str] = None
    try:
        submission_id = insert_wellness_submission(payload)
    except Exception as e:
        logger.error("Wellness DB insert error (returning analysis anyway): %s", e)

    return WellnessSubmitResponse(
        id=submission_id or f"unsaved-{uuid_mod.uuid4().hex[:12]}",
        analysis=analysis,
    )


# ---------------------------------------------------------------------------
# Admin endpoints
# ---------------------------------------------------------------------------

@router.get("/admin")
def admin_list_wellness(
    event_slug: str = "celebrate-you-2026",
    user_id: str = Depends(require_admin_role),
):
    """Admin-only ? list all wellness submissions for the event."""
    try:
        rows = list_wellness_submissions(event_slug)
    except Exception as e:
        logger.error("Admin wellness list error: %s", e)
        msg = str(e)
        table_missing = "wellness_submissions" in msg and (
            "does not exist" in msg
            or "PGRST" in msg
            or "schema cache" in msg
        )
        return {
            "event_slug": event_slug,
            "submission_count": 0,
            "submissions": [],
            "warning": (
                "Run the wellness_submissions migration to enable storage."
                if table_missing
                else "Could not load submissions."
            ),
        }

    return {
        "event_slug": event_slug,
        "submission_count": len(rows),
        "submissions": rows,
    }

@router.get("/admin/{submission_id}")
def admin_get_wellness(submission_id: str, user_id: str = Depends(require_admin_role)):
    """Admin-only — single submission with signed image URLs."""
    try:
        res = (
            final_db_table("wellness_submissions")
            .select("*")
            .eq("id", submission_id)
            .limit(1)
            .execute()
        )
    except Exception as e:
        logger.error("Admin wellness detail error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to load submission")

    if not res.data:
        raise HTTPException(status_code=404, detail="Submission not found")

    row = res.data[0]
    image_urls: List[str] = []
    for path in row.get("image_paths") or []:
        url = _signed_url(path)
        if url:
            image_urls.append(url)
    row["image_urls"] = image_urls
    return row


@router.delete("/admin/{submission_id}")
def admin_delete_wellness(submission_id: str, user_id: str = Depends(require_admin_role)):
    """Admin-only — delete a wellness submission (and its uploaded images)."""
    try:
        existing = (
            final_db_table("wellness_submissions")
            .select("image_paths")
            .eq("id", submission_id)
            .limit(1)
            .execute()
        )
        paths = (existing.data[0].get("image_paths") if existing.data else None) or []
        final_db_table("wellness_submissions").delete().eq("id", submission_id).execute()

        if paths:
            remaining_rows = (
                final_db_table("wellness_submissions")
                .select("image_paths")
                .execute()
                .data
                or []
            )
            still_referenced = {
                ref_path
                for row in remaining_rows
                for ref_path in (row.get("image_paths") or [])
            }
            for path in paths:
                if path in still_referenced:
                    continue
                try:
                    delete_object(WELLNESS_BUCKET, path, private=True)
                except Exception as e:
                    logger.warning("Wellness image cleanup failed for %s: %s", path, e)
    except Exception as e:
        logger.error("Admin wellness delete error: %s", e)
        raise HTTPException(status_code=500, detail="Failed to delete submission")

    return {"deleted": True, "id": submission_id}
