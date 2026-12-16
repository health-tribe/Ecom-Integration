"""Reusable Product Type Templates (PRD-017) built atop commerce_catalog attributes & conditional rules."""
from __future__ import annotations

from typing import Any

from starlette.concurrency import run_in_threadpool

from repositories import commerce_catalog as cat_repo
from repositories.profiles import _get_connection
from services import commerce_catalog as cat_svc

_WARRANTY_RULE = {"field": "has_warranty", "op": "EQUALS", "value": True}
_GUARANTEE_RULE = {"field": "has_guarantee", "op": "EQUALS", "value": True}


def _spec(
    code: str,
    label: str,
    data_type: str,
    display_section: str,
    *,
    unit: str | None = None,
    options: list[str] | None = None,
    attribute_scope: str = "PRODUCT",
    is_variant_axis: bool = False,
    requirement_mode: str = "OPTIONAL",
    is_filterable: bool = False,
    visibility_rule_json: dict[str, Any] | None = None,
    required_rule_json: dict[str, Any] | None = None,
) -> dict[str, Any]:
    return {
        "code": code,
        "label": label,
        "data_type": data_type,
        "unit": unit,
        "options_json": options or [],
        "display_section": display_section,
        "attribute_scope": "SKU" if is_variant_axis else attribute_scope,
        "is_variant_axis": is_variant_axis,
        "requirement_mode": requirement_mode,
        "is_required": requirement_mode == "MANDATORY",
        "is_filterable": is_filterable,
        "is_enabled": True,
        "visibility_rule_json": visibility_rule_json,
        "required_rule_json": required_rule_json,
    }


PRODUCT_TYPE_TEMPLATES: dict[str, dict[str, Any]] = {
    "food_and_nutrition": {
        "key": "food_and_nutrition",
        "name": "Food and Nutrition",
        "description": "Packaged healthy foods, beverages, and nutrition essentials with ingredients, allergens, nutrition, FSSAI, and variant options.",
        "attributes": [
            _spec("highlights", "Key Highlights", "LIST", "HIGHLIGHTS"),
            _spec("net_quantity", "Net Quantity", "TEXT", "SPECIFICATIONS", requirement_mode="MANDATORY"),
            _spec("ingredients", "Ingredients", "TEXTAREA", "NUTRITION", requirement_mode="MANDATORY"),
            _spec("nutrition_facts", "Nutrition Facts", "TEXTAREA", "NUTRITION"),
            _spec("allergens", "Allergens", "TEXT", "NUTRITION"),
            _spec("shelf_life", "Shelf Life", "TEXT", "NUTRITION", requirement_mode="MANDATORY"),
            _spec("storage_instructions", "Storage Instructions", "TEXTAREA", "USAGE_AND_CARE"),
            _spec("fssai_license", "FSSAI License Number", "TEXT", "MANUFACTURER_INFO"),
            _spec("manufacturer_name", "Manufacturer Name", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("country_of_origin", "Country of Origin", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("flavour", "Flavour", "ENUM", "SPECIFICATIONS", options=["Unflavoured", "Chocolate", "Vanilla", "Mango", "Berry"], is_variant_axis=True, is_filterable=True),
            _spec("pack_size", "Pack Size", "ENUM", "SPECIFICATIONS", options=["250g", "500g", "1kg", "Pack of 1", "Pack of 2"], is_variant_axis=True, is_filterable=True),
        ],
    },
    "nutritional_supplements": {
        "key": "nutritional_supplements",
        "name": "Nutritional Supplements",
        "description": "Vitamins, protein powders, probiotics, and dietary supplements with dosage, safety warnings, nutrition, and FSSAI details.",
        "attributes": [
            _spec("highlights", "Key Highlights", "LIST", "HIGHLIGHTS"),
            _spec("net_quantity", "Net Quantity", "TEXT", "SPECIFICATIONS", requirement_mode="MANDATORY"),
            _spec("dosage_instructions", "Dosage / Serving Instructions", "TEXTAREA", "USAGE_AND_CARE", requirement_mode="MANDATORY"),
            _spec("ingredients", "Active Ingredients", "TEXTAREA", "NUTRITION", requirement_mode="MANDATORY"),
            _spec("nutrition_facts", "Supplement / Nutrition Facts", "TEXTAREA", "NUTRITION"),
            _spec("allergens", "Allergens", "TEXT", "NUTRITION"),
            _spec("shelf_life", "Shelf Life", "TEXT", "NUTRITION", requirement_mode="MANDATORY"),
            _spec("storage_instructions", "Storage Instructions", "TEXTAREA", "USAGE_AND_CARE"),
            _spec("safety_warnings", "Safety Warnings", "TEXTAREA", "MANUFACTURER_INFO"),
            _spec("fssai_license", "FSSAI License Number", "TEXT", "MANUFACTURER_INFO"),
            _spec("manufacturer_name", "Manufacturer Name", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("country_of_origin", "Country of Origin", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("flavour", "Flavour", "ENUM", "SPECIFICATIONS", options=["Unflavoured", "Chocolate", "Vanilla", "Mango", "Berry"], is_variant_axis=True, is_filterable=True),
            _spec("pack_size", "Pack Size", "ENUM", "SPECIFICATIONS", options=["250g", "500g", "1kg", "30 Capsules", "60 Capsules"], is_variant_axis=True, is_filterable=True),
        ],
    },
    "smart_devices": {
        "key": "smart_devices",
        "name": "Smart Devices",
        "description": "Connected wellness devices and smart bottles with connectivity, battery, care instructions, and conditional warranty/guarantee rules.",
        "attributes": [
            _spec("highlights", "Key Highlights", "LIST", "HIGHLIGHTS"),
            _spec("model_name", "Model Name", "TEXT", "SPECIFICATIONS", requirement_mode="MANDATORY"),
            _spec("material", "Material", "ENUM", "SPECIFICATIONS", options=["Stainless Steel", "Plastic", "Silicone", "Aluminium"]),
            _spec("battery_life", "Battery Life", "TEXT", "SPECIFICATIONS"),
            _spec("bluetooth", "Bluetooth", "BOOLEAN", "SPECIFICATIONS", is_filterable=True),
            _spec("supported_features", "Supported Features", "MULTI_ENUM", "SPECIFICATIONS", options=["Hydration Reminder", "LED Display", "Temperature Sensor", "App Connectivity"]),
            _spec("care_instructions", "Care Instructions", "TEXTAREA", "USAGE_AND_CARE"),
            _spec("has_warranty", "Has Warranty", "BOOLEAN", "WARRANTY"),
            _spec("warranty_duration", "Warranty Duration", "TEXT", "WARRANTY", requirement_mode="CONDITIONAL", visibility_rule_json=_WARRANTY_RULE, required_rule_json=_WARRANTY_RULE),
            _spec("warranty_coverage", "Warranty Coverage", "TEXTAREA", "WARRANTY", requirement_mode="CONDITIONAL", visibility_rule_json=_WARRANTY_RULE, required_rule_json=_WARRANTY_RULE),
            _spec("warranty_exclusions", "Warranty Exclusions", "TEXTAREA", "WARRANTY", visibility_rule_json=_WARRANTY_RULE),
            _spec("warranty_claim_process", "Warranty Claim Process", "TEXTAREA", "WARRANTY", visibility_rule_json=_WARRANTY_RULE),
            _spec("has_guarantee", "Has Guarantee", "BOOLEAN", "GUARANTEE"),
            _spec("guarantee_duration", "Guarantee Duration", "TEXT", "GUARANTEE", requirement_mode="CONDITIONAL", visibility_rule_json=_GUARANTEE_RULE, required_rule_json=_GUARANTEE_RULE),
            _spec("guarantee_terms", "Guarantee Terms", "TEXTAREA", "GUARANTEE", visibility_rule_json=_GUARANTEE_RULE),
            _spec("manufacturer_name", "Manufacturer Name", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("country_of_origin", "Country of Origin", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("colour", "Colour", "ENUM", "SPECIFICATIONS", options=["Black", "White", "Blue"], is_variant_axis=True, is_filterable=True),
        ],
    },
    "fitness_equipment": {
        "key": "fitness_equipment",
        "name": "Fitness Equipment",
        "description": "Strength, yoga, and home workout equipment with dimensions, load capacity, safety warnings, and conditional warranty.",
        "attributes": [
            _spec("highlights", "Key Highlights", "LIST", "HIGHLIGHTS"),
            _spec("material", "Material", "ENUM", "SPECIFICATIONS", options=["Stainless Steel", "Plastic", "Rubber", "TPE Foam"]),
            _spec("dimensions_text", "Dimensions", "TEXT", "SPECIFICATIONS"),
            _spec("max_weight_capacity", "Max Weight Capacity", "NUMBER", "SPECIFICATIONS", unit="kg"),
            _spec("care_instructions", "Care Instructions", "TEXTAREA", "USAGE_AND_CARE"),
            _spec("safety_warnings", "Safety & Usage Warnings", "TEXTAREA", "MANUFACTURER_INFO"),
            _spec("has_warranty", "Has Warranty", "BOOLEAN", "WARRANTY"),
            _spec("warranty_duration", "Warranty Duration", "TEXT", "WARRANTY", requirement_mode="CONDITIONAL", visibility_rule_json=_WARRANTY_RULE, required_rule_json=_WARRANTY_RULE),
            _spec("warranty_coverage", "Warranty Coverage", "TEXTAREA", "WARRANTY", visibility_rule_json=_WARRANTY_RULE),
            _spec("manufacturer_name", "Manufacturer Name", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("country_of_origin", "Country of Origin", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("size", "Size", "ENUM", "SPECIFICATIONS", options=["Small", "Medium", "Large", "Standard"], is_variant_axis=True, is_filterable=True),
            _spec("colour", "Colour", "ENUM", "SPECIFICATIONS", options=["Black", "White", "Blue"], is_variant_axis=True, is_filterable=True),
        ],
    },
    "general_accessories": {
        "key": "general_accessories",
        "name": "General Accessories",
        "description": "Everyday wellness and lifestyle accessories with material, care, manufacturer details, optional warranty, and size/colour variants.",
        "attributes": [
            _spec("highlights", "Key Highlights", "LIST", "HIGHLIGHTS"),
            _spec("material", "Material", "ENUM", "SPECIFICATIONS", options=["Stainless Steel", "Plastic", "Cotton", "Silicone"]),
            _spec("care_instructions", "Care Instructions", "TEXTAREA", "USAGE_AND_CARE"),
            _spec("has_warranty", "Has Warranty", "BOOLEAN", "WARRANTY"),
            _spec("warranty_duration", "Warranty Duration", "TEXT", "WARRANTY", requirement_mode="CONDITIONAL", visibility_rule_json=_WARRANTY_RULE, required_rule_json=_WARRANTY_RULE),
            _spec("manufacturer_name", "Manufacturer Name", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("country_of_origin", "Country of Origin", "TEXT", "MANUFACTURER_INFO", requirement_mode="MANDATORY"),
            _spec("size", "Size", "ENUM", "SPECIFICATIONS", options=["Small", "Medium", "Large", "One Size"], is_variant_axis=True, is_filterable=True),
            _spec("colour", "Colour", "ENUM", "SPECIFICATIONS", options=["Black", "White", "Blue"], is_variant_axis=True, is_filterable=True),
        ],
    },
}


def _match_template_key(text: str) -> str:
    low = (text or "").lower()
    if any(k in low for k in ("supplement", "protein powder", "vitamin", "mineral", "ayurved", "herbs", "omega", "probiotic", "capsule")):
        return "nutritional_supplements"
    if any(k in low for k in ("tea", "food", "nutrition", "snack", "bar", "grain", "superfood", "seed", "beverage", "drink")):
        return "food_and_nutrition"
    if any(k in low for k in ("smart", "tracker", "scale", "wearable", "ring", "electronics", "device")):
        return "smart_devices"
    if any(k in low for k in ("fitness", "yoga", "resistance", "band", "weight", "dumbbell", "kettlebell", "recovery", "mobility", "equipment")):
        return "fitness_equipment"
    return "general_accessories"


def get_suggested_attributes_for_category(
    category_id: str | None = None,
    *,
    category_name: str | None = None,
) -> dict[str, Any]:
    """Return non-binding suggested attributes & variation axes matched from PRODUCT_TYPE_TEMPLATES."""
    search_tokens: list[str] = []
    if category_name:
        search_tokens.append(category_name)
    if category_id:
        conn = _get_connection()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    WITH RECURSIVE chain AS (
                        SELECT id, parent_id, name, slug FROM public.commerce_categories
                         WHERE id = %s::uuid AND deleted_at IS NULL
                        UNION ALL
                        SELECT p.id, p.parent_id, p.name, p.slug FROM public.commerce_categories p
                          JOIN chain c ON c.parent_id = p.id
                         WHERE p.deleted_at IS NULL
                    )
                    SELECT name, slug FROM chain
                    """,
                    (category_id,),
                )
                for row in cur.fetchall():
                    if row[0]:
                        search_tokens.append(str(row[0]))
                    if row[1]:
                        search_tokens.append(str(row[1]).replace("-", " "))
        finally:
            conn.close()

    tmpl_key = _match_template_key(" ".join(search_tokens))
    tmpl = PRODUCT_TYPE_TEMPLATES[tmpl_key]
    suggested_specs = [
        {
            "code": a["code"],
            "name": a["label"],
            "unit": a.get("unit"),
            "display_section": a["display_section"],
            "data_type": a["data_type"],
            "options": list(a.get("options_json") or []),
            "is_recommended": a.get("requirement_mode") == "MANDATORY",
        }
        for a in tmpl["attributes"]
        if not a.get("is_variant_axis")
    ]
    suggested_variant_axes = [
        {
            "code": a["code"],
            "label": a["label"],
            "options": list(a.get("options_json") or []),
        }
        for a in tmpl["attributes"]
        if a.get("is_variant_axis")
    ]
    return {
        "template_key": tmpl["key"],
        "template_name": tmpl["name"],
        "suggested_attributes": suggested_specs,
        "suggested_variant_axes": suggested_variant_axes,
    }


def list_product_type_templates() -> list[dict[str, Any]]:
    return [
        {
            "key": t["key"],
            "name": t["name"],
            "description": t["description"],
            "attribute_count": len(t["attributes"]),
            "attributes": t["attributes"],
        }
        for t in PRODUCT_TYPE_TEMPLATES.values()
    ]


def _inspect_category_for_template(category_id: str, template_key: str) -> dict[str, Any]:
    tmpl = PRODUCT_TYPE_TEMPLATES.get(template_key)
    if not tmpl:
        raise cat_repo.CommerceNotFound(
            "COMMERCE_VALIDATION_ERROR",
            f"Unknown product type template '{template_key}'",
        )
    category = cat_repo.get_category(category_id, include_deleted=False)
    resolved = cat_repo.get_category_attributes(category_id, include_inherited=True)
    direct = list(resolved.get("direct_attributes") or [])
    effective = list(resolved.get("effective_attributes") or [])

    conn = _get_connection()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT id::text AS id, code, label, data_type, unit, options_json, is_active
                  FROM public.commerce_attribute_definitions
                 WHERE deleted_at IS NULL
                """
            )
            existing_defs = {
                r[1].lower(): {
                    "id": r[0],
                    "code": r[1],
                    "label": r[2],
                    "data_type": r[3],
                    "unit": r[4],
                    "options_json": list(r[5] or []),
                    "is_active": bool(r[6]),
                }
                for r in cur.fetchall()
            }
            cur.execute(
                """
                WITH RECURSIVE descendants AS (
                    SELECT id FROM public.commerce_categories WHERE id = %s::uuid AND deleted_at IS NULL
                    UNION ALL
                    SELECT c.id FROM public.commerce_categories c
                      JOIN descendants d ON c.parent_id = d.id
                     WHERE c.deleted_at IS NULL
                )
                SELECT count(*)::int
                  FROM public.commerce_products p
                 WHERE p.category_id IN (SELECT id FROM descendants)
                   AND p.deleted_at IS NULL
                   AND (p.status = 'ACTIVE' OR p.approval_status IN ('APPROVED', 'SUBMITTED'))
                """,
                (category_id,),
            )
            active_product_count = int(cur.fetchone()[0])
    finally:
        conn.close()

    effective_codes = {a["code"].lower(): a for a in effective}
    to_create_definitions: list[dict[str, Any]] = []
    to_add_mappings: list[dict[str, Any]] = []
    already_mapped: list[dict[str, Any]] = []
    warnings: list[str] = []

    if active_product_count > 0:
        warnings.append(
            f"This category has {active_product_count} active/submitted product(s). "
            "New template fields will be added as OPTIONAL so existing products stay valid; "
            "any new variant axes are skipped when SKUs already exist."
        )

    for spec in tmpl["attributes"]:
        code_low = spec["code"].lower()
        existing_def = existing_defs.get(code_low)
        if not existing_def:
            to_create_definitions.append(
                {
                    "code": spec["code"],
                    "label": spec["label"],
                    "data_type": spec["data_type"],
                    "unit": spec["unit"],
                    "options_json": spec["options_json"],
                    "default_display_section": spec["display_section"],
                }
            )
        elif not existing_def["is_active"]:
            warnings.append(f"Existing attribute '{spec['code']}' is inactive and will be skipped.")
            continue

        if code_low in effective_codes:
            already_mapped.append(
                {
                    "code": spec["code"],
                    "label": effective_codes[code_low]["label"],
                    "preserved": True,
                }
            )
            continue

        proposed = dict(spec)
        if active_product_count > 0:
            if proposed["is_variant_axis"]:
                warnings.append(
                    f"Variant axis '{proposed['code']}' skipped because existing products cannot have new variant axes retroactively."
                )
                continue
            if proposed["requirement_mode"] == "MANDATORY":
                proposed["requirement_mode"] = "OPTIONAL"
                proposed["is_required"] = False

        to_add_mappings.append(proposed)

    return {
        "template": {
            "key": tmpl["key"],
            "name": tmpl["name"],
            "description": tmpl["description"],
        },
        "category_id": category_id,
        "category_name": category["name"],
        "category_version": category["version"],
        "existing_active_product_count": active_product_count,
        "to_create_definitions": to_create_definitions,
        "to_add_mappings": to_add_mappings,
        "already_mapped": already_mapped,
        "warnings": warnings,
        "_direct": direct,
        "_existing_defs": existing_defs,
    }


async def preview_template_for_category(category_id: str, template_key: str) -> dict[str, Any]:
    res = await run_in_threadpool(_inspect_category_for_template, category_id, template_key)
    return {k: v for k, v in res.items() if not k.startswith("_")}


async def apply_template_to_category(
    category_id: str, template_key: str, admin_id: str, *, expected_version: int
) -> dict[str, Any]:
    actor = cat_svc._canonical_admin_id(admin_id)
    plan = await run_in_threadpool(_inspect_category_for_template, category_id, template_key)
    if int(plan["category_version"]) != expected_version:
        raise cat_repo.CommerceConflict(
            "COMMERCE_VERSION_CONFLICT",
            f"Version conflict: expected {expected_version}, current is {plan['category_version']}",
        )

    existing_defs = dict(plan["_existing_defs"])
    for new_def in plan["to_create_definitions"]:
        created = await run_in_threadpool(cat_repo.create_attribute, actor, new_def)
        existing_defs[created["code"].lower()] = created

    merged_attributes: list[dict[str, Any]] = []
    for idx, d in enumerate(plan["_direct"]):
        merged_attributes.append(
            {
                "attribute_id": d["attribute_id"],
                "is_required": bool(d.get("is_required")),
                "is_filterable": bool(d.get("is_filterable")),
                "is_variant_axis": bool(d.get("is_variant_axis")),
                "display_order": d.get("display_order", idx),
                "attribute_scope": d.get("attribute_scope") or ("SKU" if d.get("is_variant_axis") else "PRODUCT"),
                "requirement_mode": d.get("requirement_mode") or ("MANDATORY" if d.get("is_required") else "OPTIONAL"),
                "display_section": d.get("display_section") or d.get("default_display_section") or "SPECIFICATIONS",
                "is_enabled": d.get("is_enabled", True),
                "visibility_rule_json": d.get("visibility_rule_json"),
                "required_rule_json": d.get("required_rule_json"),
            }
        )

    next_order = len(merged_attributes)
    for add in plan["to_add_mappings"]:
        ad = existing_defs.get(add["code"].lower())
        if not ad:
            continue
        merged_attributes.append(
            {
                "attribute_id": ad["id"],
                "is_required": add["requirement_mode"] == "MANDATORY",
                "is_filterable": add["is_filterable"],
                "is_variant_axis": add["is_variant_axis"],
                "display_order": next_order,
                "attribute_scope": add["attribute_scope"],
                "requirement_mode": add["requirement_mode"],
                "display_section": add["display_section"],
                "is_enabled": True,
                "visibility_rule_json": add["visibility_rule_json"],
                "required_rule_json": add["required_rule_json"],
            }
        )
        next_order += 1

    result = await run_in_threadpool(
        cat_repo.set_category_attributes,
        category_id,
        actor,
        expected_version=expected_version,
        attributes=merged_attributes,
    )
    return {
        **result,
        "applied_template": template_key,
        "added_count": len(plan["to_add_mappings"]),
        "preserved_count": len(plan["already_mapped"]),
        "warnings": plan["warnings"],
    }
