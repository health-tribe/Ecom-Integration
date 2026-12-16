"""Service layer for Phase O.3A — Dynamic Seller Registration Form Foundation."""
from __future__ import annotations

from typing import Any, Optional

from starlette.concurrency import run_in_threadpool

from repositories import commerce_seller_form as repo
from services.commerce_catalog import _canonical_admin_id
from services.commerce_field_validators import (
    MAX_REGEX_LENGTH,
    MAX_RULE_CONDITIONS,
    MAX_RULE_DEPTH,
    REQUIREMENT_MODES,
    RULE_OPERATORS,
    SELLER_FIELD_TYPES,
    SENSITIVITY_LEVELS,
    SERVER_DOCUMENT_MIME_ALLOWLIST,
    SERVER_IMAGE_MIME_ALLOWLIST,
    SERVER_MAX_FILE_SIZE_BYTES,
)


def get_form_metadata() -> dict[str, Any]:
    return {
        "field_types": list(SELLER_FIELD_TYPES),
        "requirement_modes": list(REQUIREMENT_MODES),
        "sensitivity_levels": list(SENSITIVITY_LEVELS),
        "rule_group_matches": ["ALL", "ANY"],
        "rule_operators": list(RULE_OPERATORS),
        "max_rule_depth": MAX_RULE_DEPTH,
        "max_rule_conditions": MAX_RULE_CONDITIONS,
        "max_regex_length": MAX_REGEX_LENGTH,
        "document_mime_allowlist": sorted(SERVER_DOCUMENT_MIME_ALLOWLIST),
        "image_mime_allowlist": sorted(SERVER_IMAGE_MIME_ALLOWLIST),
        "max_file_size_limit_bytes": SERVER_MAX_FILE_SIZE_BYTES,
    }


async def create_draft_version(
    admin_id: str,
    *,
    form_code: str,
    title: str,
    description: Optional[str],
    clone_from_version_id: Optional[str],
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.create_draft_version,
        form_code=form_code,
        title=title,
        description=description,
        clone_from_version_id=clone_from_version_id,
        actor_user_id=actor,
        reason=reason,
    )


async def list_form_versions(
    *,
    form_code: Optional[str] = None,
    status: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.list_form_versions,
        form_code=form_code,
        status=status,
        limit=limit,
        offset=offset,
    )


async def get_form_version(version_id: str) -> dict[str, Any]:
    return await run_in_threadpool(repo.get_form_version, version_id)


async def update_draft_version(
    version_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    patch: dict[str, Any],
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.update_draft_version,
        version_id,
        expected_version_lock=expected_version_lock,
        patch=patch,
        actor_user_id=actor,
        reason=reason,
    )


async def create_section(
    version_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    section_code: str,
    title: str,
    description: Optional[str],
    display_order: int,
    is_enabled: bool,
    visibility_rule_json: Optional[dict[str, Any]],
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.create_section,
        version_id,
        expected_version_lock=expected_version_lock,
        section_code=section_code,
        title=title,
        description=description,
        display_order=display_order,
        is_enabled=is_enabled,
        visibility_rule_json=visibility_rule_json,
        actor_user_id=actor,
        reason=reason,
    )


async def update_section(
    version_id: str,
    section_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    patch: dict[str, Any],
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.update_section,
        version_id,
        section_id,
        expected_version_lock=expected_version_lock,
        patch=patch,
        actor_user_id=actor,
        reason=reason,
    )


async def reorder_sections(
    version_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    section_ids: list[str],
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.reorder_sections,
        version_id,
        expected_version_lock=expected_version_lock,
        section_ids=section_ids,
        actor_user_id=actor,
        reason=reason,
    )


async def delete_section(
    version_id: str,
    section_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.delete_section,
        version_id,
        section_id,
        expected_version_lock=expected_version_lock,
        actor_user_id=actor,
        reason=reason,
    )


async def create_field(
    version_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    payload: dict[str, Any],
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.create_field,
        version_id,
        expected_version_lock=expected_version_lock,
        payload=payload,
        actor_user_id=actor,
        reason=reason,
    )


async def update_field(
    version_id: str,
    field_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    patch: dict[str, Any],
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.update_field,
        version_id,
        field_id,
        expected_version_lock=expected_version_lock,
        patch=patch,
        actor_user_id=actor,
        reason=reason,
    )


async def reorder_fields(
    version_id: str,
    section_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    parent_field_id: Optional[str],
    field_ids: list[str],
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.reorder_fields,
        version_id,
        section_id,
        expected_version_lock=expected_version_lock,
        parent_field_id=parent_field_id,
        field_ids=field_ids,
        actor_user_id=actor,
        reason=reason,
    )


async def delete_field(
    version_id: str,
    field_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    reason: Optional[str],
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.delete_field,
        version_id,
        field_id,
        expected_version_lock=expected_version_lock,
        actor_user_id=actor,
        reason=reason,
    )


async def list_audit_logs(
    version_id: str,
    *,
    entity_type: Optional[str] = None,
    entity_id: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
) -> dict[str, Any]:
    return await run_in_threadpool(
        repo.list_audit_logs,
        version_id,
        entity_type=entity_type,
        entity_id=entity_id,
        limit=limit,
        offset=offset,
    )


async def preview_form_version(
    version_id: str,
    *,
    answers: dict[str, Any],
    as_of_date: Optional[str] = None,
) -> dict[str, Any]:
    import datetime as _dt
    from services.commerce_seller_form_rules import (
        evaluate_form_submission,
        validate_form_schema_for_publish,
    )

    tree = await run_in_threadpool(repo.get_form_version, version_id)
    schema_validation = validate_form_schema_for_publish(tree)
    parsed_date = _dt.date.fromisoformat(as_of_date) if as_of_date else None
    evaluation = evaluate_form_submission(tree, answers, as_of_date=parsed_date)
    return {
        "form_version_id": tree["id"],
        "form_code": tree["form_code"],
        "version_number": tree["version_number"],
        "status": tree["status"],
        "version_lock": tree["version_lock"],
        "schema_validation": schema_validation,
        "evaluation": evaluation,
    }


async def publish_draft_version(
    version_id: str,
    admin_id: str,
    *,
    expected_version_lock: int,
    reason: Optional[str] = None,
) -> dict[str, Any]:
    actor = _canonical_admin_id(admin_id)
    return await run_in_threadpool(
        repo.publish_draft_version,
        version_id,
        expected_version_lock=expected_version_lock,
        actor_user_id=actor,
        reason=reason,
    )
