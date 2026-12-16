"""Phase O.3B — Conditional rule evaluator, cross-field/DAG validator, preview & publish checks.

Pure in-memory engine (zero DB or FastAPI imports). Reuses Phase O.3A / 1B field validators
from `services.commerce_field_validators`.
"""
from __future__ import annotations

import datetime
import hashlib
import json
import re
import math
from typing import Any, Optional

from services.commerce_document_scanner import is_document_eligible_for_workflow
from services.commerce_field_validators import (
    validate_rule_ast,
    validate_seller_field_value,
)

# Operator compatibility per canonical workbook field_type
ALLOWED_OPERATORS_BY_FIELD_TYPE: dict[str, frozenset[str]] = {
    "TEXT": frozenset({"EQUALS", "NOT_EQUALS", "IN", "NOT_IN", "CONTAINS", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "TEXTAREA": frozenset({"EQUALS", "NOT_EQUALS", "IN", "NOT_IN", "CONTAINS", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "EMAIL": frozenset({"EQUALS", "NOT_EQUALS", "IN", "NOT_IN", "CONTAINS", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "PHONE": frozenset({"EQUALS", "NOT_EQUALS", "IN", "NOT_IN", "CONTAINS", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "URL": frozenset({"EQUALS", "NOT_EQUALS", "IN", "NOT_IN", "CONTAINS", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "NUMBER": frozenset({"EQUALS", "NOT_EQUALS", "IN", "NOT_IN", "GREATER_THAN", "LESS_THAN", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "DATE": frozenset({"EQUALS", "NOT_EQUALS", "GREATER_THAN", "LESS_THAN", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "BOOLEAN": frozenset({"EQUALS", "NOT_EQUALS", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "CHECKBOX": frozenset({"EQUALS", "NOT_EQUALS", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "DROPDOWN": frozenset({"EQUALS", "NOT_EQUALS", "IN", "NOT_IN", "IS_EMPTY", "IS_NOT_EMPTY"}),
    "MULTI_SELECT": frozenset({"CONTAINS", "IN", "NOT_IN", "IS_EMPTY", "IS_NOT_EMPTY"}),
    # Never allow literal secret/file/group comparisons in admin rule JSON
    "SECURE_TEXT": frozenset({"IS_EMPTY", "IS_NOT_EMPTY"}),
    "DOCUMENT": frozenset({"IS_EMPTY", "IS_NOT_EMPTY"}),
    "IMAGE": frozenset({"IS_EMPTY", "IS_NOT_EMPTY"}),
    "REPEATABLE_GROUP": frozenset({"IS_EMPTY", "IS_NOT_EMPTY"}),
}

_REDACTED_MASK = "***REDACTED***"


def _is_empty_value(val: Any) -> bool:
    if val is None:
        return True
    if isinstance(val, str):
        return not val.strip()
    if isinstance(val, list):
        return len(val) == 0
    if isinstance(val, dict):
        return len(val) == 0
    # Strict: False and 0 are NOT empty
    return False


def extract_rule_field_refs(rule: Optional[dict[str, Any]]) -> list[str]:
    if not rule:
        return []
    refs: list[str] = []

    def _walk(node: dict[str, Any]) -> None:
        if "conditions" in node:
            for child in node["conditions"]:
                _walk(child)
        elif "field" in node:
            refs.append(node["field"])

    _walk(rule)
    return refs


def _iter_rule_leaves(rule: dict[str, Any]):
    if "conditions" in rule:
        for child in rule["conditions"]:
            yield from _iter_rule_leaves(child)
    else:
        yield rule


def _validate_leaf_against_target(
    leaf: dict[str, Any],
    target: dict[str, Any],
    context_label: str,
) -> Optional[str]:
    op = leaf["op"]
    val = leaf.get("value")
    ftype = target["field_type"]
    fcode = target["field_code"]

    allowed_ops = ALLOWED_OPERATORS_BY_FIELD_TYPE.get(ftype, frozenset())
    if op not in allowed_ops:
        return f"{context_label}: operator '{op}' is incompatible with field '{fcode}' ({ftype})"

    if op in ("IS_EMPTY", "IS_NOT_EMPTY"):
        return None

    if ftype in ("BOOLEAN", "CHECKBOX"):
        if type(val) is not bool:
            return f"{context_label}: field '{fcode}' ({ftype}) requires a boolean comparison value"
        return None

    if ftype == "NUMBER":
        if op in ("IN", "NOT_IN"):
            if not all(not isinstance(x, bool) and isinstance(x, (int, float)) and math.isfinite(float(x)) for x in val):
                return f"{context_label}: field '{fcode}' (NUMBER) requires numeric values for '{op}'"
        else:
            if isinstance(val, bool) or not isinstance(val, (int, float)) or not math.isfinite(float(val)):
                return f"{context_label}: field '{fcode}' (NUMBER) requires a finite numeric value for '{op}'"
        return None

    if ftype == "DATE":
        if not isinstance(val, str):
            return f"{context_label}: field '{fcode}' (DATE) requires an ISO YYYY-MM-DD date string"
        try:
            datetime.date.fromisoformat(val)
        except ValueError:
            return f"{context_label}: field '{fcode}' (DATE) has invalid ISO date '{val}'"
        return None

    if ftype in ("DROPDOWN", "MULTI_SELECT"):
        enabled_codes = {
            o["code"] for o in (target.get("options_json") or []) if o.get("is_enabled", True)
        }
        if op in ("IN", "NOT_IN"):
            if not all(isinstance(x, str) and x in enabled_codes for x in val):
                return f"{context_label}: field '{fcode}' ({ftype}) '{op}' references unknown/disabled option(s)"
        else:
            if not isinstance(val, str) or val not in enabled_codes:
                return f"{context_label}: field '{fcode}' ({ftype}) '{op}' references unknown/disabled option '{val}'"
        return None

    # TEXT / TEXTAREA / EMAIL / PHONE / URL
    if op in ("IN", "NOT_IN"):
        if not all(isinstance(x, str) for x in val):
            return f"{context_label}: field '{fcode}' ({ftype}) requires string values for '{op}'"
    else:
        if not isinstance(val, str):
            return f"{context_label}: field '{fcode}' ({ftype}) requires a string value for '{op}'"
    return None


def _detect_cycles(graph: dict[str, list[str]]) -> list[list[str]]:
    WHITE, GRAY, BLACK = 0, 1, 2
    color: dict[str, int] = {node: WHITE for node in graph}
    stack: list[str] = []
    cycles: list[list[str]] = []

    def _dfs(node: str) -> None:
        color[node] = GRAY
        stack.append(node)
        for nxt in graph.get(node, []):
            if nxt not in color:
                continue
            if color[nxt] == GRAY:
                idx = stack.index(nxt)
                cycles.append(stack[idx:] + [nxt])
            elif color[nxt] == WHITE:
                _dfs(nxt)
        stack.pop()
        color[node] = BLACK

    for n in sorted(graph.keys()):
        if color[n] == WHITE:
            _dfs(n)
    return cycles


def _topological_order(nodes: list[str], deps: dict[str, list[str]]) -> list[str]:
    """Return nodes ordered so dependencies are evaluated before dependents (stable fallback on cycle)."""
    visited: set[str] = set()
    active: set[str] = set()
    order: list[str] = []

    def _visit(n: str) -> None:
        if n in visited or n in active:
            return
        active.add(n)
        for d in deps.get(n, []):
            if d in deps:
                _visit(d)
        active.remove(n)
        visited.add(n)
        order.append(n)

    for n in nodes:
        _visit(n)
    return order


def validate_form_schema_for_publish(version_tree: dict[str, Any]) -> dict[str, Any]:
    """Complete publish-time validation: structure, cross-field refs, operator types, DAG cycles, protected guards."""
    errors: list[dict[str, Any]] = []

    def _add_err(code: str, message: str, *, section_code: Optional[str] = None, field_code: Optional[str] = None) -> None:
        err: dict[str, Any] = {"code": code, "message": message}
        if section_code:
            err["section_code"] = section_code
        if field_code:
            err["field_code"] = field_code
        errors.append(err)

    sections = version_tree.get("sections") or []
    enabled_sections = [s for s in sections if s.get("is_enabled", True)]
    if not enabled_sections:
        _add_err("EMPTY_FORM", "Form version must have at least one enabled section before publication")
        return {"is_publishable": False, "errors": errors}

    # Index enabled top-level fields and per-group enabled child fields
    enabled_top_fields: dict[str, dict[str, Any]] = {}
    all_top_fields: dict[str, dict[str, Any]] = {}
    section_of_top: dict[str, dict[str, Any]] = {}
    group_children_enabled: dict[str, dict[str, dict[str, Any]]] = {}

    for sec in sections:
        sec_enabled = bool(sec.get("is_enabled", True))
        for fld in sec.get("fields") or []:
            fcode = fld["field_code"]
            all_top_fields[fcode] = fld
            section_of_top[fcode] = sec
            if sec_enabled and fld.get("is_enabled", True):
                enabled_top_fields[fcode] = fld
            if fld["field_type"] == "REPEATABLE_GROUP":
                cmap: dict[str, dict[str, Any]] = {}
                for ch in fld.get("children") or []:
                    if sec_enabled and fld.get("is_enabled", True) and ch.get("is_enabled", True):
                        cmap[ch["field_code"]] = ch
                group_children_enabled[fcode] = cmap

    if not enabled_top_fields:
        _add_err("EMPTY_FORM", "Form version must have at least one enabled field in an enabled section")
        return {"is_publishable": False, "errors": errors}

    # Dependency graph nodes:
    # - section:<section_code>
    # - field:<field_code>
    # - child:<group_code>.<child_code>
    graph: dict[str, list[str]] = {}
    for sec in enabled_sections:
        graph[f"section:{sec['section_code']}"] = []
    for fcode in enabled_top_fields:
        graph[f"field:{fcode}"] = []
    for gcode, cmap in group_children_enabled.items():
        for ccode in cmap:
            graph[f"child:{gcode}.{ccode}"] = []

    def _validate_rule_in_scope(
        rule: Optional[dict[str, Any]],
        *,
        owner_node: str,
        context_label: str,
        section_code: str,
        field_code: Optional[str],
        group_code: Optional[str] = None,
    ) -> None:
        if rule is None:
            return
        try:
            validate_rule_ast(rule, forbid_self_field_code=field_code)
        except ValueError as exc:
            _add_err("INVALID_RULE_AST", f"{context_label}: {exc}", section_code=section_code, field_code=field_code)
            return

        sibling_map = group_children_enabled.get(group_code, {}) if group_code else {}
        for leaf in _iter_rule_leaves(rule):
            ref_code = leaf["field"]
            target: Optional[dict[str, Any]] = None
            target_node: Optional[str] = None
            if group_code and ref_code in sibling_map:
                target = sibling_map[ref_code]
                target_node = f"child:{group_code}.{ref_code}"
            elif ref_code in enabled_top_fields:
                target = enabled_top_fields[ref_code]
                target_node = f"field:{ref_code}"

            if target is None or target_node is None:
                _add_err(
                    "BROKEN_RULE_REFERENCE",
                    f"{context_label}: referenced field '{ref_code}' does not exist or is disabled in scope",
                    section_code=section_code,
                    field_code=field_code,
                )
                continue

            compat_err = _validate_leaf_against_target(leaf, target, context_label)
            if compat_err:
                _add_err("INCOMPATIBLE_RULE_OPERATOR", compat_err, section_code=section_code, field_code=field_code)

            graph.setdefault(owner_node, []).append(target_node)

    # Validate sections, fields, repeatable groups, and protected-field invariants
    for sec in sections:
        scode = sec["section_code"]
        sec_enabled = bool(sec.get("is_enabled", True))
        sec_vis = sec.get("visibility_rule_json")
        sec_node = f"section:{scode}"

        if sec_enabled and sec_vis is not None:
            _validate_rule_in_scope(
                sec_vis,
                owner_node=sec_node,
                context_label=f"Section '{scode}' visibility_rule_json",
                section_code=scode,
                field_code=None,
            )

        for fld in sec.get("fields") or []:
            fcode = fld["field_code"]
            ftype = fld["field_type"]
            f_enabled = bool(fld.get("is_enabled", True))
            f_protected = bool(fld.get("system_protected", False))
            req_mode = fld["requirement_mode"]
            f_node = f"field:{fcode}"

            if f_protected:
                if not sec_enabled or not f_enabled:
                    _add_err(
                        "PROTECTED_FIELD_DISABLED",
                        f"System-protected field '{fcode}' and its parent section '{scode}' must be enabled",
                        section_code=scode,
                        field_code=fcode,
                    )
                if req_mode == "MANDATORY":
                    if fld.get("visibility_rule_json") is not None:
                        _add_err(
                            "PROTECTED_FIELD_HIDDEN",
                            f"Top-level system-protected MANDATORY field '{fcode}' cannot define visibility_rule_json",
                            section_code=scode,
                            field_code=fcode,
                        )
                    if sec_vis is not None:
                        _add_err(
                            "PROTECTED_FIELD_HIDDEN",
                            f"Section '{scode}' containing top-level system-protected MANDATORY field '{fcode}' cannot define visibility_rule_json",
                            section_code=scode,
                            field_code=fcode,
                        )

            if not (sec_enabled and f_enabled):
                continue

            # Field transitively depends on its section's visibility
            graph.setdefault(f_node, []).append(sec_node)

            _validate_rule_in_scope(
                fld.get("visibility_rule_json"),
                owner_node=f_node,
                context_label=f"Field '{fcode}' visibility_rule_json",
                section_code=scode,
                field_code=fcode,
            )
            _validate_rule_in_scope(
                fld.get("required_rule_json"),
                owner_node=f_node,
                context_label=f"Field '{fcode}' required_rule_json",
                section_code=scode,
                field_code=fcode,
            )

            # Check match_field_code reference
            vrules = fld.get("validation_rules_json") or {}
            match_ref = vrules.get("match_field_code")
            if match_ref:
                mt = enabled_top_fields.get(match_ref)
                if not mt or mt["field_type"] not in ("TEXT", "SECURE_TEXT"):
                    _add_err(
                        "BROKEN_MATCH_FIELD",
                        f"Field '{fcode}' match_field_code '{match_ref}' must reference an enabled TEXT/SECURE_TEXT field",
                        section_code=scode,
                        field_code=fcode,
                    )

            # Repeatable group checks (bounds, children, parent visibility, protected child invariants)
            if ftype == "REPEATABLE_GROUP":
                children = fld.get("children") or []
                enabled_children = [c for c in children if c.get("is_enabled", True)]
                if not enabled_children:
                    _add_err(
                        "EMPTY_REPEATABLE_GROUP",
                        f"Enabled REPEATABLE_GROUP '{fcode}' must define at least one enabled child field",
                        section_code=scode,
                        field_code=fcode,
                    )

                min_items = int(vrules.get("min_items", 0))
                max_items = int(vrules.get("max_items", 0))
                if min_items < 0 or max_items < 1 or min_items > max_items:
                    _add_err(
                        "INVALID_GROUP_BOUNDS",
                        f"REPEATABLE_GROUP '{fcode}' has invalid min_items/max_items bounds",
                        section_code=scode,
                        field_code=fcode,
                    )

                has_protected_child = any(bool(c.get("system_protected", False)) for c in children)
                if (req_mode in ("MANDATORY", "CONDITIONAL") or f_protected or has_protected_child) and min_items < 1:
                    _add_err(
                        "PROTECTED_GROUP_CARDINALITY",
                        f"REPEATABLE_GROUP '{fcode}' requires min_items >= 1 when mandatory, conditional, or containing protected fields",
                        section_code=scode,
                        field_code=fcode,
                    )
                if has_protected_child and req_mode == "OPTIONAL":
                    _add_err(
                        "PROTECTED_GROUP_REQUIREMENT",
                        f"REPEATABLE_GROUP '{fcode}' containing system-protected child fields cannot have requirement_mode OPTIONAL",
                        section_code=scode,
                        field_code=fcode,
                    )
                if has_protected_child and req_mode == "MANDATORY":
                    if fld.get("visibility_rule_json") is not None or sec_vis is not None:
                        _add_err(
                            "PROTECTED_GROUP_HIDDEN",
                            f"MANDATORY REPEATABLE_GROUP '{fcode}' containing protected children cannot be conditionally hidden",
                            section_code=scode,
                            field_code=fcode,
                        )

                for ch in children:
                    ccode = ch["field_code"]
                    c_enabled = bool(ch.get("is_enabled", True))
                    c_protected = bool(ch.get("system_protected", False))
                    if c_protected and not c_enabled:
                        _add_err(
                            "PROTECTED_FIELD_DISABLED",
                            f"System-protected child field '{fcode}.{ccode}' must be enabled",
                            section_code=scode,
                            field_code=f"{fcode}.{ccode}",
                        )
                    if not c_enabled:
                        continue

                    c_node = f"child:{fcode}.{ccode}"
                    graph.setdefault(c_node, []).append(f_node)
                    _validate_rule_in_scope(
                        ch.get("visibility_rule_json"),
                        owner_node=c_node,
                        context_label=f"Child field '{fcode}.{ccode}' visibility_rule_json",
                        section_code=scode,
                        field_code=f"{fcode}.{ccode}",
                        group_code=fcode,
                    )
                    _validate_rule_in_scope(
                        ch.get("required_rule_json"),
                        owner_node=c_node,
                        context_label=f"Child field '{fcode}.{ccode}' required_rule_json",
                        section_code=scode,
                        field_code=f"{fcode}.{ccode}",
                        group_code=fcode,
                    )

    for cycle in _detect_cycles(graph):
        _add_err(
            "CIRCULAR_RULE_DEPENDENCY",
            f"Circular conditional dependency detected: {' -> '.join(cycle)}",
        )

    return {"is_publishable": len(errors) == 0, "errors": errors}


def compute_form_schema_sha256(version_tree: dict[str, Any]) -> str:
    """Deterministic SHA-256 over immutable form structure (excludes UUIDs/timestamps/version_lock)."""

    def _canon_field(f: dict[str, Any]) -> dict[str, Any]:
        out = {
            "field_code": f["field_code"],
            "field_label": f["field_label"],
            "field_type": f["field_type"],
            "requirement_mode": f["requirement_mode"],
            "required_rule_json": f.get("required_rule_json"),
            "visibility_rule_json": f.get("visibility_rule_json"),
            "is_enabled": bool(f.get("is_enabled", True)),
            "display_order": int(f.get("display_order", 0)),
            "help_text": f.get("help_text"),
            "placeholder": f.get("placeholder"),
            "options_json": f.get("options_json") or [],
            "min_length": f.get("min_length"),
            "max_length": f.get("max_length"),
            "min_value": f.get("min_value"),
            "max_value": f.get("max_value"),
            "regex_pattern": f.get("regex_pattern"),
            "validation_rules_json": f.get("validation_rules_json") or {},
            "allowed_mime_types": f.get("allowed_mime_types") or [],
            "max_file_size_bytes": f.get("max_file_size_bytes"),
            "requires_expiry_date": bool(f.get("requires_expiry_date", False)),
            "requires_manual_verification": bool(f.get("requires_manual_verification", False)),
            "verification_instructions": f.get("verification_instructions"),
            "sensitivity": f["sensitivity"],
            "system_protected": bool(f.get("system_protected", False)),
        }
        if f["field_type"] == "REPEATABLE_GROUP":
            out["children"] = [_canon_field(c) for c in (f.get("children") or [])]
        return out

    canonical = {
        "form_code": version_tree["form_code"],
        "version_number": int(version_tree["version_number"]),
        "title": version_tree["title"],
        "description": version_tree.get("description"),
        "sections": [
            {
                "section_code": s["section_code"],
                "title": s["title"],
                "description": s.get("description"),
                "display_order": int(s.get("display_order", 0)),
                "is_enabled": bool(s.get("is_enabled", True)),
                "visibility_rule_json": s.get("visibility_rule_json"),
                "fields": [_canon_field(f) for f in (s.get("fields") or [])],
            }
            for s in (version_tree.get("sections") or [])
        ],
    }
    blob = json.dumps(canonical, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(blob).hexdigest()


# ---------------------------------------------------------------------------
# Conditional Rule Evaluator & Authoritative Form Evaluation
# ---------------------------------------------------------------------------

def _scalar_eq(a: Any, b: Any) -> bool:
    if type(a) is bool or type(b) is bool:
        return type(a) is type(b) and a == b
    if isinstance(a, (int, float)) and isinstance(b, (int, float)):
        return float(a) == float(b)
    return a == b


def _compare_order(actual: Any, target: Any) -> Optional[int]:
    if isinstance(actual, bool) or isinstance(target, bool):
        return None
    if isinstance(actual, (int, float)) and isinstance(target, (int, float)):
        fa, ft = float(actual), float(target)
        return -1 if fa < ft else (1 if fa > ft else 0)
    if isinstance(actual, str) and isinstance(target, str):
        try:
            da = datetime.date.fromisoformat(actual.strip())
            dt = datetime.date.fromisoformat(target.strip())
            return -1 if da < dt else (1 if da > dt else 0)
        except ValueError:
            return None
    return None


def evaluate_rule(rule: Optional[dict[str, Any]], values: dict[str, Any]) -> bool:
    """Evaluate a validated O.3A/O.3B conditional rule AST against effective field values."""
    if rule is None:
        return True

    if "conditions" in rule:
        results = [evaluate_rule(child, values) for child in rule["conditions"]]
        return all(results) if rule["match"] == "ALL" else any(results)

    field_code = rule["field"]
    op = rule["op"]
    expected = rule.get("value")
    actual = values.get(field_code)

    if op == "IS_EMPTY":
        return _is_empty_value(actual)
    if op == "IS_NOT_EMPTY":
        return not _is_empty_value(actual)

    if _is_empty_value(actual):
        return False

    if op == "EQUALS":
        return _scalar_eq(actual, expected)
    if op == "NOT_EQUALS":
        return not _scalar_eq(actual, expected)
    if op == "IN":
        if isinstance(actual, list):
            return any(any(_scalar_eq(x, e) for e in expected) for x in actual)
        return any(_scalar_eq(actual, e) for e in expected)
    if op == "NOT_IN":
        if isinstance(actual, list):
            return not any(any(_scalar_eq(x, e) for e in expected) for x in actual)
        return not any(_scalar_eq(actual, e) for e in expected)
    if op == "CONTAINS":
        if isinstance(actual, list):
            return any(_scalar_eq(x, expected) for x in actual)
        if isinstance(actual, str) and isinstance(expected, str):
            return expected.lower() in actual.lower()
        return False
    if op == "GREATER_THAN":
        cmp_res = _compare_order(actual, expected)
        return cmp_res is not None and cmp_res > 0
    if op == "LESS_THAN":
        cmp_res = _compare_order(actual, expected)
        return cmp_res is not None and cmp_res < 0
    return False


def evaluate_form_submission(
    version_tree: dict[str, Any],
    answers: dict[str, Any],
    *,
    as_of_date: Optional[datetime.date] = None,
    include_raw_normalized: bool = False,
    stored_mode: bool = False,
) -> dict[str, Any]:
    """Authoritative in-memory evaluation of visibility, M/O/C requirements, missing/invalid/hidden/unknown answers.

    `normalized_answers` is ALWAYS redacted for SECURE_TEXT and RESTRICTED fields (safe for preview/API responses).
    When `include_raw_normalized=True` (server-internal persistence only), `_internal_normalized_answers` is also
    returned so the application repository can encrypt restricted values without ever mixing raw secrets into
    redacted preview output.
    """
    if not isinstance(answers, dict):
        raise ValueError("answers must be a JSON object")

    sections = version_tree.get("sections") or []
    sec_by_code: dict[str, dict[str, Any]] = {s["section_code"]: s for s in sections}
    top_fields_by_code: dict[str, dict[str, Any]] = {}
    top_sec_code_by_field: dict[str, str] = {}
    for s in sections:
        for f in s.get("fields") or []:
            top_fields_by_code[f["field_code"]] = f
            top_sec_code_by_field[f["field_code"]] = s["section_code"]

    # Build topological evaluation order for sections + top-level fields
    node_list: list[str] = [f"section:{s['section_code']}" for s in sections] + [
        f"field:{fc}" for fc in top_fields_by_code
    ]
    deps: dict[str, list[str]] = {n: [] for n in node_list}
    for s in sections:
        sn = f"section:{s['section_code']}"
        for ref in extract_rule_field_refs(s.get("visibility_rule_json")):
            if f"field:{ref}" in deps:
                deps[sn].append(f"field:{ref}")
    for fc, f in top_fields_by_code.items():
        fn = f"field:{fc}"
        deps[fn].append(f"section:{top_sec_code_by_field[fc]}")
        for ref in extract_rule_field_refs(f.get("visibility_rule_json")) + extract_rule_field_refs(
            f.get("required_rule_json")
        ):
            if f"field:{ref}" in deps:
                deps[fn].append(f"field:{ref}")
        match_ref = (f.get("validation_rules_json") or {}).get("match_field_code")
        if match_ref and f"field:{match_ref}" in deps:
            deps[fn].append(f"field:{match_ref}")

    eval_order = _topological_order(node_list, deps)

    section_visible: dict[str, bool] = {}
    field_state: dict[str, dict[str, Any]] = {}
    effective_values: dict[str, Any] = {}  # Visible validated/raw values for downstream rule evaluation
    normalized_answers: dict[str, Any] = {}
    raw_normalized_answers: dict[str, Any] = {}

    missing_fields: list[dict[str, Any]] = []
    invalid_fields: list[dict[str, Any]] = []
    hidden_fields: list[dict[str, Any]] = []
    quarantined_fields: list[dict[str, Any]] = []
    unknown_fields: list[str] = sorted(k for k in answers.keys() if k not in top_fields_by_code)

    for node in eval_order:
        if node.startswith("section:"):
            scode = node.split(":", 1)[1]
            sec = sec_by_code[scode]
            vis = bool(sec.get("is_enabled", True)) and evaluate_rule(sec.get("visibility_rule_json"), effective_values)
            section_visible[scode] = vis
            continue

        fcode = node.split(":", 1)[1]
        fld = top_fields_by_code[fcode]
        scode = top_sec_code_by_field[fcode]
        ftype = fld["field_type"]
        req_mode = fld["requirement_mode"]

        vis = (
            section_visible.get(scode, False)
            and bool(fld.get("is_enabled", True))
            and evaluate_rule(fld.get("visibility_rule_json"), effective_values)
        )

        raw_present = fcode in answers and answers[fcode] is not None
        raw_val = answers.get(fcode)

        if not vis:
            field_state[fcode] = {
                "section_code": scode,
                "field_code": fcode,
                "field_type": ftype,
                "requirement_mode": req_mode,
                "visible": False,
                "required": False,
            }
            if raw_present and not _is_empty_value(raw_val):
                hidden_fields.append(
                    {
                        "section_code": scode,
                        "field_code": fcode,
                        "message": f"Field '{fcode}' is hidden or disabled and must not receive a value",
                    }
                )
            continue

        if req_mode == "MANDATORY":
            is_req = True
        elif req_mode == "OPTIONAL":
            is_req = False
        else:
            is_req = evaluate_rule(fld.get("required_rule_json"), effective_values)

        field_state[fcode] = {
            "section_code": scode,
            "field_code": fcode,
            "field_type": ftype,
            "requirement_mode": req_mode,
            "visible": True,
            "required": is_req,
        }

        if ftype == "REPEATABLE_GROUP":
            if _is_empty_value(raw_val):
                vrules = fld.get("validation_rules_json") or {}
                min_items = int(vrules.get("min_items", 0))
                if is_req or min_items >= 1:
                    if is_req:
                        missing_fields.append(
                            {
                                "section_code": scode,
                                "field_code": fcode,
                                "message": f"Required repeatable group '{fcode}' is missing",
                            }
                        )
                continue
            if not isinstance(raw_val, list):
                invalid_fields.append(
                    {
                        "section_code": scode,
                        "field_code": fcode,
                        "message": f"Field '{fcode}' must be a list of items",
                    }
                )
                continue

            vrules = fld.get("validation_rules_json") or {}
            min_items = int(vrules.get("min_items", 0))
            max_items = int(vrules.get("max_items", 100))
            effective_min = max(min_items, 1) if is_req else min_items
            if len(raw_val) < effective_min:
                invalid_fields.append(
                    {
                        "section_code": scode,
                        "field_code": fcode,
                        "message": f"Field '{fcode}' requires at least {effective_min} item(s)",
                    }
                )
            if len(raw_val) > max_items:
                invalid_fields.append(
                    {
                        "section_code": scode,
                        "field_code": fcode,
                        "message": f"Field '{fcode}' allows at most {max_items} item(s)",
                    }
                )

            children = fld.get("children") or []
            child_by_code = {c["field_code"]: c for c in children}
            c_nodes = [c["field_code"] for c in children]
            c_deps: dict[str, list[str]] = {c: [] for c in c_nodes}
            for c in children:
                for ref in extract_rule_field_refs(c.get("visibility_rule_json")) + extract_rule_field_refs(
                    c.get("required_rule_json")
                ):
                    if ref in c_deps:
                        c_deps[c["field_code"]].append(ref)
            c_order = _topological_order(c_nodes, c_deps)

            norm_items: list[dict[str, Any]] = []
            raw_items: list[dict[str, Any]] = []
            seen_item_ids: set[str] = set()
            for idx, item in enumerate(raw_val):
                if not isinstance(item, dict):
                    invalid_fields.append(
                        {
                            "section_code": scode,
                            "field_code": f"{fcode}[{idx}]",
                            "message": f"Item {idx} of '{fcode}' must be an object",
                        }
                    )
                    continue
                for uk in sorted(k for k in item.keys() if k not in child_by_code and k != "_item_id"):
                    unknown_fields.append(f"{fcode}[{idx}].{uk}")

                item_eff: dict[str, Any] = dict(effective_values)
                norm_item: dict[str, Any] = {}
                raw_item: dict[str, Any] = {}
                if "_item_id" in item and item["_item_id"] is not None:
                    raw_iid = item["_item_id"]
                    if not isinstance(raw_iid, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", raw_iid):
                        invalid_fields.append(
                            {
                                "section_code": scode,
                                "field_code": f"{fcode}[{idx}]._item_id",
                                "message": "Repeatable item _item_id must match ^[A-Za-z0-9_-]{1,64}$",
                            }
                        )
                    elif raw_iid in seen_item_ids:
                        invalid_fields.append(
                            {
                                "section_code": scode,
                                "field_code": f"{fcode}[{idx}]._item_id",
                                "message": f"Duplicate repeatable item _item_id '{raw_iid}' in '{fcode}'",
                            }
                        )
                    else:
                        seen_item_ids.add(raw_iid)
                        norm_item["_item_id"] = raw_iid
                        raw_item["_item_id"] = raw_iid
                for ccode in c_order:
                    ch = child_by_code[ccode]
                    c_vis = bool(ch.get("is_enabled", True)) and evaluate_rule(
                        ch.get("visibility_rule_json"), item_eff
                    )
                    c_path = f"{fcode}[{idx}].{ccode}"
                    c_present = ccode in item and item[ccode] is not None
                    c_val = item.get(ccode)

                    if not c_vis:
                        if c_present and not _is_empty_value(c_val):
                            hidden_fields.append(
                                {
                                    "section_code": scode,
                                    "field_code": c_path,
                                    "message": f"Field '{c_path}' is hidden or disabled and must not receive a value",
                                }
                            )
                        continue

                    c_mode = ch["requirement_mode"]
                    c_req = (
                        True
                        if c_mode == "MANDATORY"
                        else (False if c_mode == "OPTIONAL" else evaluate_rule(ch.get("required_rule_json"), item_eff))
                    )
                    if _is_empty_value(c_val):
                        if c_req:
                            missing_fields.append(
                                {
                                    "section_code": scode,
                                    "field_code": c_path,
                                    "message": f"Required field '{c_path}' is missing",
                                }
                            )
                        continue

                    cok, cnorm, cerr = validate_seller_field_value(ch, c_val, today=as_of_date)
                    if not cok:
                        invalid_fields.append(
                            {"section_code": scode, "field_code": c_path, "message": cerr}
                        )
                    else:
                        if ch["field_type"] in ("DOCUMENT", "IMAGE") and isinstance(cnorm, dict):
                            scan_st = cnorm.get("scan_status")
                            doc_st = cnorm.get("status") or ("ACTIVE" if scan_st == "CLEAN" else "QUARANTINED")
                            if scan_st and not is_document_eligible_for_workflow(status=doc_st, scan_status=scan_st):
                                quarantined_fields.append(
                                    {
                                        "section_code": scode,
                                        "field_code": c_path,
                                        "scan_status": scan_st,
                                        "message": f"Document '{c_path}' is quarantined pending CLEAN malware scan",
                                    }
                                )
                        item_eff[ccode] = cnorm
                        raw_item[ccode] = cnorm
                        is_child_sensitive = (
                            ch["field_type"] == "SECURE_TEXT" or ch.get("sensitivity") in ("PERSONAL", "RESTRICTED")
                        )
                        norm_item[ccode] = _REDACTED_MASK if is_child_sensitive else cnorm

                norm_items.append(norm_item)
                raw_items.append(raw_item)

            effective_values[fcode] = raw_val
            normalized_answers[fcode] = norm_items
            raw_normalized_answers[fcode] = raw_items
            continue

        # Scalar / Option / Upload fields
        if _is_empty_value(raw_val):
            vrules = fld.get("validation_rules_json") or {}
            match_ref = vrules.get("match_field_code")
            if stored_mode and vrules.get("is_transient") and match_ref and match_ref in effective_values:
                continue
            if is_req:
                missing_fields.append(
                    {
                        "section_code": scode,
                        "field_code": fcode,
                        "message": f"Required field '{fcode}' is missing",
                    }
                )
            continue

        ok, norm_val, err = validate_seller_field_value(fld, raw_val, today=as_of_date)
        if not ok:
            invalid_fields.append({"section_code": scode, "field_code": fcode, "message": err})
            continue

        effective_values[fcode] = norm_val
        raw_normalized_answers[fcode] = norm_val
        if ftype in ("DOCUMENT", "IMAGE") and isinstance(norm_val, dict):
            scan_st = norm_val.get("scan_status")
            doc_st = norm_val.get("status") or ("ACTIVE" if scan_st == "CLEAN" else "QUARANTINED")
            if scan_st and not is_document_eligible_for_workflow(status=doc_st, scan_status=scan_st):
                quarantined_fields.append(
                    {
                        "section_code": scode,
                        "field_code": fcode,
                        "scan_status": scan_st,
                        "message": f"Document '{fcode}' is quarantined pending CLEAN malware scan",
                    }
                )
        is_sensitive = ftype == "SECURE_TEXT" or fld.get("sensitivity") in ("PERSONAL", "RESTRICTED")
        normalized_answers[fcode] = _REDACTED_MASK if is_sensitive else norm_val

    # Secondary check: match_field_code equality (e.g., confirm_account_number == account_number)
    for fcode, fld in top_fields_by_code.items():
        if not field_state.get(fcode, {}).get("visible"):
            continue
        match_ref = (fld.get("validation_rules_json") or {}).get("match_field_code")
        if match_ref and fcode in effective_values and match_ref in effective_values:
            if effective_values[fcode] != effective_values[match_ref]:
                invalid_fields.append(
                    {
                        "section_code": top_sec_code_by_field[fcode],
                        "field_code": fcode,
                        "message": f"Field '{fcode}' must match '{match_ref}'",
                    }
                )

    section_summaries = [
        {
            "section_code": s["section_code"],
            "title": s["title"],
            "is_enabled": bool(s.get("is_enabled", True)),
            "visible": section_visible.get(s["section_code"], False),
        }
        for s in sections
    ]
    field_summaries = [
        field_state[f["field_code"]]
        for s in sections
        for f in (s.get("fields") or [])
        if f["field_code"] in field_state
    ]

    is_valid = not (missing_fields or invalid_fields or hidden_fields or unknown_fields or quarantined_fields)
    result: dict[str, Any] = {
        "is_valid": is_valid,
        "sections": section_summaries,
        "fields": field_summaries,
        "missing_fields": missing_fields,
        "invalid_fields": invalid_fields,
        "hidden_fields": hidden_fields,
        "quarantined_fields": quarantined_fields,
        "unknown_fields": unknown_fields,
        "normalized_answers": normalized_answers,
    }
    if include_raw_normalized:
        result["_internal_normalized_answers"] = raw_normalized_answers
    return result
