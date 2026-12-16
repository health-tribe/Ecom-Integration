import logging
import os
import time
from typing import List, Optional

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile

from auth_deps import get_current_user, get_current_user_optional
from auth_utils import verify_tribe_access
from services.discovery_engine import resolve_safe_profile_avatar_url
from services.moderation_media import validate_media_signature
from storage_service import (
    extract_object_path,
    normalize_public_media_reference,
    public_media_api_url,
    put_object_bytes,
    storage_key,
)
from enums import MemberStatus, PrivacyType
from notification_delivery import create_app_notification
from schemas import (
    CommunityFormData,
    InviteReq,
    JoinResponse,
    MemberInfo,
    RoleUpdateReq,
    Tribe,
    TribeUpdate,
    ValidateTribeReq,
    map_tribe_from_db,
    validate_uuid,
)
from repositories.profiles import profile_table
from repositories.community_compat import community_table
from repositories.tribe_matching import (
    get_archetype_by_tribe_id,
    get_joined_archetype_tribe,
)

logger = logging.getLogger("healthtribe.tribes")
router = APIRouter()

_TRIBE_IMAGE_BUCKET = "media"
_TRIBE_IMAGE_MAX_BYTES = 10 * 1024 * 1024
_TRIBE_IMAGE_MIME = {
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
}


def _normalize_tribe_media(row: dict) -> dict:
    normalized = dict(row)
    for field in ("cover_image", "avatar_image"):
        value = str(normalized.get(field) or "").strip()
        if value:
            normalized[field] = normalize_public_media_reference(
                value,
                _TRIBE_IMAGE_BUCKET,
            )
    return normalized


def _to_portable_tribe_image_ref(value: Optional[str], tribe_id: str) -> Optional[str]:
    if value is None:
        return None
    cleaned = str(value).strip()
    if not cleaned:
        return ""
    if cleaned.startswith(("http://", "https://")) and "/api/v1/media/" not in cleaned and "/storage/v1/object/" not in cleaned:
        return cleaned
    object_path = extract_object_path(cleaned, _TRIBE_IMAGE_BUCKET)
    if not object_path or "\\" in object_path or ".." in object_path.split("/"):
        raise HTTPException(status_code=400, detail="Invalid tribe image reference")
    if object_path.startswith("tribes/") and not object_path.startswith(f"tribes/{tribe_id}/"):
        raise HTTPException(status_code=403, detail="Not authorized to use this tribe image")
    return storage_key(_TRIBE_IMAGE_BUCKET, object_path)


def _profile_summary(user_id: str) -> dict:
    try:
        response = profile_table() \
            .select("id, full_name, avatar_url") \
            .eq("id", user_id).execute()
        if response.data:
            return response.data[0]
    except Exception as error:
        logger.warning("Failed to fetch profile summary for %s: %s", user_id, error)
    return {}


def _tribe_guard_enabled() -> bool:
    return os.getenv("HT_MODERATION_TRIBE_ACCESS_GUARD", "0") == "1"


def _access_service():
    from services.moderation_access import ModerationAccessService
    return ModerationAccessService()


def _require_tribe_view(tribe_id: str, viewer_id: Optional[str]) -> None:
    if _tribe_guard_enabled() and not _access_service().can_view_tribe(viewer_id, tribe_id):
        raise HTTPException(status_code=404, detail="Tribe not found")


def _require_member_listing(tribe_id: str, viewer_id: Optional[str]) -> None:
    if _tribe_guard_enabled() and not _access_service().can_list_tribe_members(viewer_id, tribe_id):
        raise HTTPException(status_code=404, detail="Tribe not found")


def _require_tribe_eligibility(tribe_id: str, user_id: str) -> None:
    if not _tribe_guard_enabled():
        return
    for sanction in _access_service()._repo.get_active_tribe_sanctions(tribe_id, user_id):
        if sanction.get("action") == "BAN":
            raise HTTPException(status_code=403, detail="Tribe membership restricted")


# ========== TRIBE CRUD ==========

@router.post("/", response_model=Tribe, status_code=201)
def create_tribe(
    form_data: CommunityFormData,
    user_id: str = Depends(get_current_user),
):
    """Creates a new tribe. The creator becomes the OWNER in tribe_members."""
    dup_check = community_table("tribes")\
        .select("id")\
        .ilike("name", form_data.name.strip())\
        .execute()
    if dup_check.data:
        raise HTTPException(status_code=409, detail=f"A tribe with the name '{form_data.name.strip()}' already exists")

    tribe_data = {
        "name": form_data.name,
        "description": form_data.description,
        "cover_image": None,
        "avatar_image": None,
        "privacy": form_data.privacy.value,
        "guidelines": form_data.guidelines,
        "member_count": 1,
    }
    tribe_res = community_table("tribes").insert(tribe_data).execute()
    if not tribe_res.data:
        raise HTTPException(status_code=500, detail="Failed to insert tribe")

    tribe_row = tribe_res.data[0]
    tribe_id = tribe_row["id"]

    try:
        community_table("tribe_members").insert({
            "tribe_id": tribe_id,
            "user_id": user_id,
            "role": "OWNER",
            "status": "JOINED",
        }).execute()
    except Exception as member_err:
        logger.warning("Could not add owner to tribe_members: %s", member_err)

    return map_tribe_from_db(_normalize_tribe_media(tribe_row))


@router.get("", response_model=List[Tribe])
def get_all_tribes(
    search: Optional[str] = None,
    page: int = 1,
    limit: int = 10,
    viewer_id: Optional[str] = Depends(get_current_user_optional),
):
    """Fetches all tribes for the Discover/All Tribes tab, with search and pagination."""
    query = community_table("tribes").select("*")
    if search:
        query = query.ilike("name", f"%{search}%")

    start = (page - 1) * limit
    end = start + limit - 1
    query = query.range(start, end)

    response = query.order("created_at", desc=True).execute()
    rows = response.data or []
    if _tribe_guard_enabled():
        access = _access_service()
        rows = [row for row in rows if access.can_view_tribe(viewer_id, str(row["id"]))]
    return [map_tribe_from_db(_normalize_tribe_media(row)) for row in rows]


@router.get("/me", response_model=List[Tribe])
def get_my_tribes(
    type: Optional[str] = None,
    user_id: str = Depends(get_current_user),
):
    """Fetches tribes the user owns or has joined."""
    query = community_table("tribe_members")\
        .select("tribe_id, role")\
        .eq("user_id", user_id)\
        .eq("status", "JOINED")

    if type == "owned":
        query = query.eq("role", "OWNER")
    elif type == "joined":
        query = query.neq("role", "OWNER")

    member_res = query.execute()

    if not member_res.data:
        return []

    tribe_ids = [m["tribe_id"] for m in member_res.data]

    tribes_res = community_table("tribes")\
        .select("*")\
        .in_("id", tribe_ids)\
        .execute()

    return [map_tribe_from_db(_normalize_tribe_media(row)) for row in tribes_res.data]


@router.get("/{tribe_id}", response_model=Tribe)
def get_tribe_detail(tribe_id: str, viewer_id: Optional[str] = Depends(get_current_user_optional)):
    """Fetches details for the TribeDetailScreen."""
    validate_uuid(tribe_id, "tribe_id")
    response = community_table("tribes").select("*").eq("id", tribe_id).execute()
    if not response.data:
        raise HTTPException(status_code=404, detail="Tribe not found")
    _require_tribe_view(tribe_id, viewer_id)
    return map_tribe_from_db(_normalize_tribe_media(response.data[0]))


@router.patch("/{tribe_id}", response_model=Tribe)
def update_tribe(
    tribe_id: str,
    update_data: TribeUpdate,
    user_id: str = Depends(get_current_user),
):
    """Updates a tribe. Only the owner should be able to update."""
    validate_uuid(tribe_id, "tribe_id")

    tribe_check = community_table("tribes").select("id").eq("id", tribe_id).execute()
    if not tribe_check.data:
        raise HTTPException(status_code=404, detail="Tribe not found")

    verify_tribe_access(tribe_id, user_id, ["OWNER", "ADMIN"])

    data_to_update = {}
    if update_data.name is not None:
        data_to_update["name"] = update_data.name
    if update_data.description is not None:
        data_to_update["description"] = update_data.description
    if update_data.coverImage is not None:
        data_to_update["cover_image"] = _to_portable_tribe_image_ref(update_data.coverImage, tribe_id)
    if update_data.avatarImage is not None:
        data_to_update["avatar_image"] = _to_portable_tribe_image_ref(update_data.avatarImage, tribe_id)
    if update_data.privacy is not None:
        data_to_update["privacy"] = update_data.privacy.value
    if update_data.guidelines is not None:
        data_to_update["guidelines"] = update_data.guidelines

    if not data_to_update:
        raise HTTPException(status_code=400, detail="No valid fields to update")

    response = community_table("tribes").update(data_to_update).eq("id", tribe_id).execute()
    if not response.data:
        raise HTTPException(status_code=404, detail="Tribe not found or update failed")

    return map_tribe_from_db(_normalize_tribe_media(response.data[0]))



@router.post("/{tribe_id}/image")
async def upload_tribe_image(
    tribe_id: str,
    file: UploadFile = File(...),
    kind: str = Form(...),
    user_id: str = Depends(get_current_user),
):
    """Upload a tribe cover/avatar through the authenticated backend."""
    validate_uuid(tribe_id, "tribe_id")

    tribe_check = community_table("tribes").select("id").eq("id", tribe_id).execute()
    if not tribe_check.data:
        raise HTTPException(status_code=404, detail="Tribe not found")

    verify_tribe_access(tribe_id, user_id, ["OWNER", "ADMIN"])

    normalized_kind = kind.strip().lower()
    if normalized_kind not in {"cover", "avatar"}:
        raise HTTPException(status_code=400, detail="kind must be cover or avatar")

    if not file or not file.filename:
        raise HTTPException(status_code=400, detail="No file provided")

    content_type = (file.content_type or "").lower()
    ext = _TRIBE_IMAGE_MIME.get(content_type)
    if ext is None:
        raise HTTPException(
            status_code=400,
            detail="Only JPEG, PNG, or WebP images allowed",
        )

    contents = await file.read()
    if not contents:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(contents) > _TRIBE_IMAGE_MAX_BYTES:
        raise HTTPException(status_code=400, detail="Image too large (max 10MB)")
    sig_ok, sig_err = validate_media_signature(contents, content_type)
    if not sig_ok:
        raise HTTPException(status_code=400, detail=sig_err or "Invalid image signature")

    timestamp = int(time.time() * 1000)
    object_path = (
        f"tribes/{tribe_id}/{normalized_kind}-{timestamp}.{ext}"
    )

    try:
        put_object_bytes(
            _TRIBE_IMAGE_BUCKET,
            object_path,
            contents,
            content_type,
            private=False,
        )
        api_url = public_media_api_url(
            _TRIBE_IMAGE_BUCKET,
            object_path,
        )
    except Exception as error:
        logger.error(
            "Tribe image upload failed for tribe %s: %s",
            tribe_id,
            error,
        )
        raise HTTPException(
            status_code=500,
            detail="Failed to upload tribe image",
        )

    return {
        "url": api_url,
        "path": object_path,
        "kind": normalized_kind,
        "size_bytes": len(contents),
        "content_type": content_type,
    }

@router.delete("/{tribe_id}")
def delete_tribe(
    tribe_id: str,
    user_id: str = Depends(get_current_user),
):
    """Deletes a tribe. Only the owner can delete. CASCADE deletes tribe_members."""
    validate_uuid(tribe_id, "tribe_id")

    tribe_check = community_table("tribes").select("id").eq("id", tribe_id).execute()
    if not tribe_check.data:
        raise HTTPException(status_code=404, detail="Tribe not found")

    requester_role = verify_tribe_access(tribe_id, user_id, ["OWNER", "ADMIN"])
    if requester_role == "ADMIN":
        active_owners = community_table("tribe_members").select("id").match({"tribe_id": tribe_id, "role": "OWNER"}).execute()
        if active_owners.data:
            raise HTTPException(status_code=403, detail="Admins cannot delete a tribe that has an active OWNER.")

    resp = community_table("tribes").delete().eq("id", tribe_id).execute()

    if not resp.data:
        raise HTTPException(status_code=403, detail="Cannot delete tribe. Check RLS policies for DELETE on tribes table.")

    return {"status": "deleted", "tribe_id": tribe_id}


@router.patch("/{tribe_id}/members/{target_user_id}/role")
def update_member_role(
    tribe_id: str,
    target_user_id: str,
    req: RoleUpdateReq,
    user_id: str = Depends(get_current_user),
):
    """Updates a member's role. Restricted to OWNER or ADMIN."""
    validate_uuid(tribe_id, "tribe_id")
    validate_uuid(target_user_id, "target_user_id")

    if req.role not in ["ADMIN", "MEMBER"]:
        raise HTTPException(status_code=400, detail="Role must be ADMIN or MEMBER")

    verify_tribe_access(tribe_id, user_id, ["OWNER", "ADMIN"])

    target_res = community_table("tribe_members").select("id, role").match({"tribe_id": tribe_id, "user_id": target_user_id}).execute()
    if not target_res.data:
        raise HTTPException(status_code=404, detail="Target user not found in tribe")

    target_current_role = target_res.data[0].get("role")
    if target_current_role == "OWNER":
        raise HTTPException(status_code=400, detail="Cannot change role of a tribe OWNER")

    updated = community_table("tribe_members").update({"role": req.role}).match({"tribe_id": tribe_id, "user_id": target_user_id}).execute()
    if not updated.data:
        raise HTTPException(status_code=500, detail="Failed to update role")

    return {"status": "success", "user_id": target_user_id, "new_role": req.role}


# ========== MEMBERSHIP ==========

@router.post("/{tribe_id}/join", response_model=JoinResponse)
def join_tribe(
    tribe_id: str,
    user_id: str = Depends(get_current_user),
):
    """Join or request to join a tribe."""
    validate_uuid(tribe_id, "tribe_id")

    tribe_res = community_table("tribes")\
        .select("id, privacy, member_count")\
        .eq("id", tribe_id)\
        .execute()
    if not tribe_res.data:
        raise HTTPException(status_code=404, detail="Tribe not found")

    tribe = tribe_res.data[0]
    _require_tribe_eligibility(tribe_id, user_id)

    # Official Health Tribe users may belong to only one archetype tribe at a time.
    target_archetype = get_archetype_by_tribe_id(tribe_id)

    if target_archetype:
        current_tribe = get_joined_archetype_tribe(user_id)

        if (
            current_tribe
            and str(current_tribe["tribe_id"]) != tribe_id
        ):
            raise HTTPException(
                status_code=409,
                detail={
                    "code": "ALREADY_IN_ANOTHER_HEALTH_TRIBE",
                    "message": (
                        "You can belong to only one Health Tribe "
                        "at a time."
                    ),
                    "current_tribe_id": str(
                        current_tribe["tribe_id"]
                    ),
                    "current_tribe_name": current_tribe[
                        "tribe_name"
                    ],
                },
            )

    existing = community_table("tribe_members")\
        .select("id, status")\
        .eq("tribe_id", tribe_id)\
        .eq("user_id", user_id)\
        .execute()

    if existing.data:
        current_status = existing.data[0].get("status")
        if current_status == "JOINED":
            raise HTTPException(status_code=409, detail="Already a member of this tribe")
        if current_status == "REQUESTED":
            raise HTTPException(status_code=409, detail="Join request already pending")

    privacy = tribe.get("privacy", "PUBLIC")
    if _tribe_guard_enabled() and privacy == "INVITE_ONLY" and not (
        existing.data and existing.data[0].get("status") == "INVITED"
    ):
        raise HTTPException(status_code=403, detail="Invitation required")
    if privacy in ["PRIVATE", "INVITE_ONLY"]:
        join_status = "REQUESTED"
    else:
        join_status = "JOINED"

    if _tribe_guard_enabled() and existing.data and existing.data[0].get("status") == "INVITED":
        join_status = "JOINED"
    if existing.data and existing.data[0].get("status") == "INVITED":
        # User was invited — update existing row instead of inserting a duplicate
        community_table("tribe_members")\
            .update({"status": join_status})\
            .eq("tribe_id", tribe_id)\
            .eq("user_id", user_id)\
            .execute()
    else:
        community_table("tribe_members").insert({
            "tribe_id": tribe_id,
            "user_id": user_id,
            "role": "MEMBER",
            "status": join_status,
        }).execute()

    if join_status == "JOINED":
        new_count = (tribe.get("member_count") or 0) + 1
        community_table("tribes")\
            .update({"member_count": new_count})\
            .eq("id", tribe_id)\
            .execute()

    return JoinResponse(status=MemberStatus(join_status))


@router.get("/{tribe_id}/status")
def get_member_status(
    tribe_id: str,
    user_id: str = Depends(get_current_user),
):
    """Returns the user's membership status for a specific tribe."""
    validate_uuid(tribe_id, "tribe_id")

    tribe_check = community_table("tribes").select("id").eq("id", tribe_id).execute()
    if not tribe_check.data:
        raise HTTPException(status_code=404, detail="Tribe not found")

    member_res = community_table("tribe_members")\
        .select("role, status")\
        .eq("tribe_id", tribe_id)\
        .eq("user_id", user_id)\
        .execute()

    if not member_res.data:
        return {"status": "NONE"}

    row = member_res.data[0]
    if row.get("role") == "OWNER":
        return {"status": "OWNER"}
    return {"status": row.get("status", "NONE")}


@router.get("/{tribe_id}/members", response_model=List[MemberInfo])
def get_tribe_members(tribe_id: str, viewer_id: Optional[str] = Depends(get_current_user_optional)):
    """Fetches member list for a tribe, joining with profiles for user info."""
    validate_uuid(tribe_id, "tribe_id")

    tribe_check = community_table("tribes").select("id").eq("id", tribe_id).execute()
    if not tribe_check.data:
        raise HTTPException(status_code=404, detail="Tribe not found")

    _require_member_listing(tribe_id, viewer_id)

    members_res = community_table("tribe_members")\
        .select("user_id, role, status")\
        .eq("tribe_id", tribe_id)\
        .execute()

    if not members_res.data:
        return []

    member_rows = members_res.data
    if _tribe_guard_enabled():
        member_rows = [m for m in member_rows if m.get("status") == "JOINED"]
    if not member_rows:
        return []
    user_ids = [m["user_id"] for m in member_rows]
    profiles = {}
    try:
        profile_res = profile_table()\
            .select("id, full_name, email, metadata")\
            .in_("id", user_ids)\
            .execute()
        profiles = {p["id"]: p for p in profile_res.data}
    except Exception as e:
        logger.warning("Failed to fetch member profiles for tribe %s: %s", tribe_id, e)

    result = []
    for m in member_rows:
        uid = m["user_id"]
        profile = profiles.get(uid, {})
        result.append(MemberInfo(
            userId=uid,
            role=m.get("role", "MEMBER"),
            status=m.get("status", "JOINED"),
            fullName=profile.get("full_name"),
            email=profile.get("email"),
            metadata=profile.get("metadata", {}),
        ))
    return result


@router.delete("/{tribe_id}/leave")
def leave_tribe(
    tribe_id: str,
    user_id: str = Depends(get_current_user),
):
    """Leave a tribe. Owners cannot leave (must delete or transfer ownership)."""
    validate_uuid(tribe_id, "tribe_id")

    member_res = community_table("tribe_members")\
        .select("id, role")\
        .eq("tribe_id", tribe_id)\
        .eq("user_id", user_id)\
        .execute()

    if not member_res.data:
        raise HTTPException(status_code=404, detail="You are not a member of this tribe")

    if member_res.data[0].get("role") == "OWNER":
        raise HTTPException(
            status_code=403,
            detail="Owners cannot leave their tribe. Delete the tribe or transfer ownership first.",
        )

    community_table("tribe_members")\
        .delete()\
        .eq("tribe_id", tribe_id)\
        .eq("user_id", user_id)\
        .execute()

    tribe_res = community_table("tribes")\
        .select("member_count")\
        .eq("id", tribe_id)\
        .execute()
    if tribe_res.data:
        new_count = max(0, (tribe_res.data[0].get("member_count") or 1) - 1)
        community_table("tribes")\
            .update({"member_count": new_count})\
            .eq("id", tribe_id)\
            .execute()

    return {"status": "left", "tribe_id": tribe_id}


@router.delete("/{tribe_id}/members/{target_user_id}")
def remove_member(
    tribe_id: str,
    target_user_id: str,
    user_id: str = Depends(get_current_user),
):
    """Remove a member from a tribe."""
    validate_uuid(tribe_id, "tribe_id")
    validate_uuid(target_user_id, "target_user_id")

    requester_role = verify_tribe_access(tribe_id, user_id, ["OWNER", "ADMIN"])

    target_res = community_table("tribe_members").select("role").match({"tribe_id": tribe_id, "user_id": target_user_id}).execute()
    if not target_res.data:
        raise HTTPException(status_code=404, detail="Target user is not a member of this tribe")

    target_role = target_res.data[0].get("role")

    if target_role == "OWNER":
        raise HTTPException(status_code=403, detail="Cannot remove the OWNER of the tribe.")

    if requester_role == "ADMIN" and target_role == "ADMIN":
        raise HTTPException(status_code=403, detail="An ADMIN cannot remove another ADMIN.")

    community_table("tribe_members").delete().match({"tribe_id": tribe_id, "user_id": target_user_id}).execute()

    tribe_res = community_table("tribes").select("member_count").eq("id", tribe_id).execute()
    if tribe_res.data:
        new_count = max(0, (tribe_res.data[0].get("member_count") or 1) - 1)
        community_table("tribes").update({"member_count": new_count}).eq("id", tribe_id).execute()

    return {"status": "removed", "target_user_id": target_user_id}


@router.post("/{tribe_id}/invites")
def invite_to_tribe(
    tribe_id: str,
    req: InviteReq,
    user_id: str = Depends(get_current_user),
):
    """Invite users to a tribe. Only OWNER or ADMIN can invite."""
    validate_uuid(tribe_id, "tribe_id")

    verify_tribe_access(tribe_id, user_id, ["OWNER", "ADMIN"])

    if not req.userIds:
        raise HTTPException(status_code=400, detail="userIds list cannot be empty")

    tribe_check = community_table("tribes").select("id, name").eq("id", tribe_id).execute()
    if not tribe_check.data:
        raise HTTPException(status_code=404, detail="Tribe not found")
    tribe = tribe_check.data[0]
    tribe_name = tribe.get("name") or "a tribe"
    inviter = _profile_summary(user_id)
    inviter_name = inviter.get("full_name") or "Someone"

    invited = []
    already_members = []
    for uid in req.userIds:
        try:
            validate_uuid(uid, "userIds")
        except HTTPException:
            continue

        if _tribe_guard_enabled():
            try:
                _require_tribe_eligibility(tribe_id, uid)
                if _access_service().check_user_block(user_id, uid):
                    continue
            except HTTPException:
                continue

        existing = community_table("tribe_members")\
            .select("id")\
            .eq("tribe_id", tribe_id)\
            .eq("user_id", uid)\
            .execute()

        if existing.data:
            already_members.append(uid)
            continue

        member_res = community_table("tribe_members").insert({
            "tribe_id": tribe_id,
            "user_id": uid,
            "role": "MEMBER",
            "status": "INVITED",
        }).execute()
        member = member_res.data[0] if member_res.data else {}
        action_payload = {
            "user_id": uid,
            "from_user_id": user_id,
            "user_name": inviter_name,
            "avatar_uri": resolve_safe_profile_avatar_url(inviter.get("avatar_url")),
            "status": "PENDING",
        }
        if member.get("id"):
            action_payload["id"] = member["id"]

        create_app_notification(
            user_id=uid,
            actor_id=user_id,
            notification_type="ACTIVITY_INVITE",
            title="New tribe invite",
            body=f"{inviter_name} invited you to {tribe_name}.",
            action_status="PENDING",
            action_table="ap_invite_items",
            action_payload=action_payload,
            push_data={"tribe_id": str(tribe_id)},
        )
        invited.append(uid)

    return {
        "status": "success",
        "invited": invited,
        "alreadyMembers": already_members,
    }


# ========== VALIDATION ==========

@router.post("/validate")
def validate_tribe(req: ValidateTribeReq):
    """Validates tribe name (uniqueness + length) and description."""
    errors = []

    name = req.name.strip()
    desc = req.description.strip()

    if not name:
        errors.append("Name is required")
    elif len(name) < 3:
        errors.append("Name must be at least 3 characters")
    elif len(name) > 100:
        errors.append("Name must be 100 characters or fewer")
    else:
        dup_check = community_table("tribes")\
            .select("id")\
            .ilike("name", name)\
            .execute()
        if dup_check.data:
            errors.append(f"A tribe with the name '{name}' already exists")

    if len(desc) > 2000:
        errors.append("Description must be 2000 characters or fewer")

    if errors:
        return {"valid": False, "errors": errors}

    return {"valid": True}
