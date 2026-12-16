"""Pure field-value, option, regex, and conditional-rule validators shared across Phase 1B and O.3A.

Zero database or FastAPI dependencies so callers can safely reuse scalar/enum primitives
without coupling seller onboarding to product catalog tables.
"""
from __future__ import annotations

import datetime
import math
import re
try:
    from re import _parser as _re_parser  # Python 3.11+
except ImportError:
    import sre_parse as _re_parser  # type: ignore[no-redef]
from typing import Any, Optional
from urllib.parse import urlparse
from uuid import UUID

_CODE_RE = re.compile(r"^[a-z0-9_]{2,64}$")
_EMAIL_RE = re.compile(r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$")
_PHONE_RE = re.compile(r"^\+[1-9]\d{6,14}$")
_ISO_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
MAX_REGEX_REPEAT_BOUND = 256

SELLER_FIELD_TYPES: tuple[str, ...] = (
    "TEXT",
    "TEXTAREA",
    "NUMBER",
    "BOOLEAN",
    "DROPDOWN",
    "MULTI_SELECT",
    "EMAIL",
    "PHONE",
    "URL",
    "DATE",
    "CHECKBOX",
    "DOCUMENT",
    "IMAGE",
    "SECURE_TEXT",
    "REPEATABLE_GROUP",
)

TEXT_LIKE_FIELD_TYPES: frozenset[str] = frozenset(
    {"TEXT", "TEXTAREA", "EMAIL", "PHONE", "URL", "SECURE_TEXT"}
)
OPTION_FIELD_TYPES: frozenset[str] = frozenset({"DROPDOWN", "MULTI_SELECT"})
UPLOAD_FIELD_TYPES: frozenset[str] = frozenset({"DOCUMENT", "IMAGE"})
RESTRICTED_DEFAULT_FIELD_TYPES: frozenset[str] = frozenset({"DOCUMENT", "SECURE_TEXT"})

REQUIREMENT_MODES: tuple[str, ...] = ("MANDATORY", "OPTIONAL", "CONDITIONAL")
REQUIREMENT_MODE_RANK: dict[str, int] = {"OPTIONAL": 1, "CONDITIONAL": 2, "MANDATORY": 3}
SENSITIVITY_LEVELS: tuple[str, ...] = ("BUSINESS", "PERSONAL", "RESTRICTED")
SENSITIVITY_RANK: dict[str, int] = {"BUSINESS": 1, "PERSONAL": 2, "RESTRICTED": 3}

RULE_GROUP_MATCHES: frozenset[str] = frozenset({"ALL", "ANY"})
RULE_OPERATORS: tuple[str, ...] = (
    "EQUALS",
    "NOT_EQUALS",
    "IN",
    "NOT_IN",
    "CONTAINS",
    "IS_EMPTY",
    "IS_NOT_EMPTY",
    "GREATER_THAN",
    "LESS_THAN",
)
_RULE_OPERATOR_SET: frozenset[str] = frozenset(RULE_OPERATORS)
MAX_RULE_DEPTH = 3
MAX_RULE_CONDITIONS = 20

# Aligned with routers/health.py (_validate_document_signature) & services/moderation_media.py
SERVER_DOCUMENT_MIME_ALLOWLIST: frozenset[str] = frozenset(
    {"application/pdf", "image/jpeg", "image/png", "image/webp"}
)
SERVER_IMAGE_MIME_ALLOWLIST: frozenset[str] = frozenset(
    {"image/jpeg", "image/png", "image/webp"}
)
SERVER_MAX_FILE_SIZE_BYTES = 10 * 1024 * 1024  # 10 MB hard server security cap
MAX_REGEX_LENGTH = 256
MAX_REGEX_INPUT_LEN = 2000  # shortcut: bounds polynomial NFA backtracking on stdlib re; upgrade to google-re2 if complex patterns are allowed


def contains_nul(value: Any) -> bool:
    if isinstance(value, str):
        return "\x00" in value
    if isinstance(value, dict):
        return any(contains_nul(k) or contains_nul(v) for k, v in value.items())
    if isinstance(value, list):
        return any(contains_nul(item) for item in value)
    return False


# ---------------------------------------------------------------------------
# Phase 1B Reusable Primitives (preserved behavior for catalog attributes)
# ---------------------------------------------------------------------------

def validate_option_labels(options: list[str], *, max_len: int = 120) -> list[str]:
    """Normalize and deduplicate string option labels (reused by Phase 1B)."""
    cleaned: list[str] = []
    seen_lower: set[str] = set()
    for raw in options:
        if not isinstance(raw, str) or "\x00" in raw:
            raise ValueError("options_json item contains invalid characters")
        item = raw.strip()
        if not item:
            raise ValueError("options_json item must not be blank")
        if len(item) > max_len:
            raise ValueError(f"options_json item exceeds maximum length of {max_len}")
        low = item.lower()
        if low in seen_lower:
            raise ValueError(f"Duplicate option in options_json: {item}")
        seen_lower.add(low)
        cleaned.append(item)
    return cleaned


def validate_catalog_attr_value(
    data_type: str,
    code: str,
    value: Any,
    options: list[str],
    validation_rules: Optional[dict[str, Any]] = None,
) -> tuple[bool, Any, Optional[str]]:
    """Core Phase 1B scalar & enum validator reused by commerce_catalog and seller forms."""
    rules = validation_rules or {}
    if data_type in ("TEXT", "TEXTAREA"):
        if not isinstance(value, str) or not value.strip() or "\x00" in value:
            return False, None, f"Attribute '{code}' must be a non-empty string"
        cleaned = value.strip()
        min_len = rules.get("min_length")
        max_len = rules.get("max_length") or (5000 if data_type == "TEXTAREA" else 500)
        if min_len is not None and len(cleaned) < int(min_len):
            return False, None, f"Attribute '{code}' must be at least {min_len} characters"
        if len(cleaned) > int(max_len):
            return False, None, f"Attribute '{code}' must be at most {max_len} characters"
        regex_pat = rules.get("regex_pattern")
        if regex_pat and len(cleaned) <= MAX_REGEX_INPUT_LEN:
            if not re.match(regex_pat, cleaned):
                return False, None, f"Attribute '{code}' does not match required format"
        return True, cleaned, None
    if data_type == "NUMBER":
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(float(value)):
            return False, None, f"Attribute '{code}' must be a finite number"
        min_val = rules.get("min_value")
        max_val = rules.get("max_value")
        if min_val is not None and float(value) < float(min_val):
            return False, None, f"Attribute '{code}' must be >= {min_val}"
        if max_val is not None and float(value) > float(max_val):
            return False, None, f"Attribute '{code}' must be <= {max_val}"
        return True, value, None
    if data_type == "BOOLEAN":
        if type(value) is not bool:
            return False, None, f"Attribute '{code}' must be a boolean"
        return True, value, None
    if data_type == "DATE":
        if not isinstance(value, str) or not _ISO_DATE_RE.match(value.strip()):
            return False, None, f"Attribute '{code}' must be an ISO YYYY-MM-DD date"
        try:
            datetime.date.fromisoformat(value.strip())
        except ValueError:
            return False, None, f"Attribute '{code}' is not a valid calendar date"
        return True, value.strip(), None
    if data_type == "LIST":
        if not isinstance(value, list) or not value:
            return False, None, f"Attribute '{code}' must be a non-empty list of text items"
        cleaned_list: list[str] = []
        for item in value[:50]:
            if not isinstance(item, str) or "\x00" in item:
                return False, None, f"Attribute '{code}' items must be valid strings"
            s = item.strip()
            if s:
                cleaned_list.append(s)
        if not cleaned_list:
            return False, None, f"Attribute '{code}' must contain at least one non-empty item"
        return True, cleaned_list, None
    if data_type == "ENUM":
        if not isinstance(value, str) or value not in options:
            return False, None, f"Attribute '{code}' must be one of {options}"
        return True, value, None
    if data_type == "MULTI_ENUM":
        if not isinstance(value, list) or not value:
            return False, None, f"Attribute '{code}' must be a non-empty list of allowed values"
        seen: set[str] = set()
        out: list[str] = []
        for item in value:
            if not isinstance(item, str) or item not in options:
                return False, None, f"Attribute '{code}' contains invalid option {item!r}"
            if item not in seen:
                seen.add(item)
                out.append(item)
        return True, out, None
    return False, None, f"Unsupported attribute data_type '{data_type}'"


# ---------------------------------------------------------------------------
# Phase O.3A Admin Configuration Validators (Regex, Rules, Options, Uploads)
# ---------------------------------------------------------------------------

def _walk_regex_ast(items: Any, *, in_repeat: bool) -> None:
    prev_unbounded = False
    for op, av in items:
        op_name = str(op)
        if op_name in ("GROUPREF", "GROUPREF_EXISTS", "GROUPREF_IGNORE", "GROUPREF_LOC_IGNORE", "GROUPREF_UNI_IGNORE"):
            raise ValueError("regex_pattern must not contain backreferences")
        if op_name in ("ASSERT", "ASSERT_NOT"):
            raise ValueError("regex_pattern must not contain lookahead or lookbehind assertions")
        if op_name in ("MAX_REPEAT", "MIN_REPEAT"):
            min_rep, max_rep, sub = av
            is_unbounded = max_rep == _re_parser.MAXREPEAT
            if in_repeat:
                raise ValueError("regex_pattern must not contain nested quantifiers")
            if not is_unbounded and max_rep > MAX_REGEX_REPEAT_BOUND:
                raise ValueError(f"regex_pattern repeat bound exceeds maximum of {MAX_REGEX_REPEAT_BOUND}")
            if is_unbounded and prev_unbounded:
                raise ValueError("regex_pattern must not contain consecutive unbounded quantifiers")
            _walk_regex_ast(sub, in_repeat=True)
            prev_unbounded = is_unbounded
            continue
        prev_unbounded = False
        if op_name == "SUBPATTERN":
            # av = (group_id, add_flags, del_flags, subpattern)
            _walk_regex_ast(av[3], in_repeat=in_repeat)
        elif op_name == "BRANCH":
            if in_repeat:
                raise ValueError("regex_pattern must not contain alternation inside a quantified group")
            for branch in av[1]:
                _walk_regex_ast(branch, in_repeat=in_repeat)


def validate_safe_regex(pattern: str) -> str:
    if not isinstance(pattern, str) or not pattern or "\x00" in pattern:
        raise ValueError("regex_pattern must be a non-empty string without NUL characters")
    if len(pattern) > MAX_REGEX_LENGTH:
        raise ValueError(f"regex_pattern exceeds maximum length of {MAX_REGEX_LENGTH}")
    try:
        parsed = _re_parser.parse(pattern)
        _walk_regex_ast(parsed, in_repeat=False)
        re.compile(pattern)
    except re.error as exc:
        raise ValueError(f"Invalid regex_pattern: {exc}") from exc
    return pattern


def validate_allowed_mime_types(field_type: str, mime_types: list[str]) -> list[str]:
    if field_type not in UPLOAD_FIELD_TYPES:
        if mime_types:
            raise ValueError(f"allowed_mime_types is not supported for {field_type} fields")
        return []
    allowlist = (
        SERVER_DOCUMENT_MIME_ALLOWLIST if field_type == "DOCUMENT" else SERVER_IMAGE_MIME_ALLOWLIST
    )
    if not mime_types:
        raise ValueError(f"{field_type} requires at least one allowed MIME type")
    cleaned: list[str] = []
    seen: set[str] = set()
    for raw in mime_types:
        if not isinstance(raw, str) or "\x00" in raw:
            raise ValueError("Invalid MIME type entry")
        mt = raw.strip().lower()
        if mt not in allowlist:
            raise ValueError(
                f"MIME type '{mt}' is not permitted for {field_type}; allowed: {sorted(allowlist)}"
            )
        if mt not in seen:
            seen.add(mt)
            cleaned.append(mt)
    return cleaned


def _is_scalar(val: Any) -> bool:
    if type(val) is bool:
        return True
    if isinstance(val, (int, float)):
        return math.isfinite(float(val))
    if isinstance(val, str):
        return "\x00" not in val
    return False


def validate_rule_ast(
    rule: dict[str, Any],
    *,
    max_depth: int = MAX_RULE_DEPTH,
    max_conditions: int = MAX_RULE_CONDITIONS,
    forbid_self_field_code: Optional[str] = None,
) -> dict[str, Any]:
    """Structurally validate an O.3A conditional rule AST (no executable expressions)."""
    if not isinstance(rule, dict):
        raise ValueError("Rule must be a JSON object")
    if contains_nul(rule):
        raise ValueError("Rule must not contain NUL characters")

    leaf_count = 0
    forbidden_lower = forbid_self_field_code.lower() if forbid_self_field_code else None

    def _walk(node: Any, depth: int) -> None:
        nonlocal leaf_count
        if not isinstance(node, dict):
            raise ValueError("Rule node must be a JSON object")

        if "match" in node or "conditions" in node:
            if depth > max_depth:
                raise ValueError(f"Rule nesting exceeds maximum depth of {max_depth}")
            if set(node.keys()) != {"match", "conditions"}:
                raise ValueError("Rule group must contain only 'match' and 'conditions'")
            if node["match"] not in RULE_GROUP_MATCHES:
                raise ValueError("Rule group 'match' must be 'ALL' or 'ANY'")
            conds = node["conditions"]
            if not isinstance(conds, list) or not conds:
                raise ValueError("Rule group 'conditions' must be a non-empty list")
            for child in conds:
                _walk(child, depth + 1)
            return

        # Leaf predicate
        leaf_count += 1
        if leaf_count > max_conditions:
            raise ValueError(f"Rule exceeds maximum of {max_conditions} conditions")

        keys = set(node.keys())
        if not keys.issubset({"field", "op", "value"}) or not {"field", "op"}.issubset(keys):
            raise ValueError("Rule condition must contain 'field', 'op', and optional 'value' only")

        field_ref = node["field"]
        op = node["op"]
        has_val = "value" in node
        val = node.get("value")

        if not isinstance(field_ref, str) or not _CODE_RE.match(field_ref):
            raise ValueError(f"Rule condition 'field' must be a valid snake_case code: {field_ref!r}")
        if forbidden_lower and field_ref.lower() == forbidden_lower:
            raise ValueError(f"Field '{field_ref}' cannot reference itself in a conditional rule")
        if not isinstance(op, str) or op not in _RULE_OPERATOR_SET:
            raise ValueError(f"Unsupported rule operator: {op!r}")

        if op in ("IS_EMPTY", "IS_NOT_EMPTY"):
            if has_val and val is not None:
                raise ValueError(f"Operator '{op}' does not accept a value")
        elif op in ("IN", "NOT_IN"):
            if not isinstance(val, list) or not val or not all(_is_scalar(x) for x in val):
                raise ValueError(f"Operator '{op}' requires a non-empty list of scalar values")
        elif op in ("GREATER_THAN", "LESS_THAN"):
            is_num = not isinstance(val, bool) and isinstance(val, (int, float)) and math.isfinite(float(val))
            is_date = isinstance(val, str) and bool(_ISO_DATE_RE.match(val))
            if is_date:
                try:
                    datetime.date.fromisoformat(val)
                except ValueError as exc:
                    raise ValueError(f"Operator '{op}' date value is not a valid calendar date") from exc
            if not (is_num or is_date):
                raise ValueError(f"Operator '{op}' requires a finite number or ISO YYYY-MM-DD date")
        elif op == "CONTAINS":
            if not isinstance(val, str) or not val.strip():
                raise ValueError("Operator 'CONTAINS' requires a non-empty string value")
        else:  # EQUALS / NOT_EQUALS
            if not has_val or val is None or not _is_scalar(val):
                raise ValueError(f"Operator '{op}' requires a non-null scalar value")

    _walk(rule, 1)
    return rule


# ---------------------------------------------------------------------------
# Phase O.3A Extended Field-Value Validator (reuses Phase 1B primitives)
# ---------------------------------------------------------------------------

def validate_seller_field_value(
    field_spec: dict[str, Any],
    value: Any,
    *,
    today: Optional[datetime.date] = None,
) -> tuple[bool, Any, Optional[str]]:
    """Validate a single seller registration input against a field definition dict.

    Reuses Phase 1B `validate_catalog_attr_value` for TEXT/NUMBER/BOOLEAN/ENUM/MULTI_ENUM
    and extends it cleanly for all 15 workbook seller registration field types.
    Never includes raw SECURE_TEXT values in error messages.
    """
    ftype = field_spec["field_type"]
    code = field_spec["field_code"]
    rules = field_spec.get("validation_rules_json") or {}
    min_len = field_spec.get("min_length")
    max_len = field_spec.get("max_length")
    min_val = field_spec.get("min_value")
    max_val = field_spec.get("max_value")
    regex_pattern = field_spec.get("regex_pattern")

    if ftype in ("TEXT", "TEXTAREA", "SECURE_TEXT"):
        ok, norm, err = validate_catalog_attr_value("TEXT", code, value, [])
        if not ok:
            return False, None, f"Field '{code}' must be a non-empty string"
        # Preserve leading zeros / internal chars for SECURE_TEXT while rejecting blank strings
        checked = norm
        if min_len is not None and len(checked) < min_len:
            return False, None, f"Field '{code}' must be at least {min_len} characters"
        if max_len is not None and len(checked) > max_len:
            return False, None, f"Field '{code}' must be at most {max_len} characters"
        if regex_pattern:
            if len(checked) > MAX_REGEX_INPUT_LEN:
                return False, None, f"Field '{code}' exceeds maximum regex validation length"
            if not re.fullmatch(regex_pattern, checked):
                return False, None, f"Field '{code}' does not match required format"
        return True, checked, None

    if ftype == "NUMBER":
        ok, norm, err = validate_catalog_attr_value("NUMBER", code, value, [])
        if not ok:
            return False, None, f"Field '{code}' must be a finite number"
        if rules.get("integer_only") and not isinstance(norm, int):
            return False, None, f"Field '{code}' must be an integer"
        if min_val is not None and float(norm) < float(min_val):
            return False, None, f"Field '{code}' must be >= {min_val}"
        if max_val is not None and float(norm) > float(max_val):
            return False, None, f"Field '{code}' must be <= {max_val}"
        return True, norm, None

    if ftype == "BOOLEAN":
        ok, norm, _ = validate_catalog_attr_value("BOOLEAN", code, value, [])
        if not ok:
            return False, None, f"Field '{code}' must be a boolean"
        return True, norm, None

    if ftype == "CHECKBOX":
        ok, norm, _ = validate_catalog_attr_value("BOOLEAN", code, value, [])
        if not ok:
            return False, None, f"Field '{code}' must be a boolean"
        if rules.get("must_be_true") and norm is not True:
            return False, None, f"Field '{code}' must be accepted (true)"
        return True, norm, None

    if ftype == "DROPDOWN":
        enabled_codes = [
            o["code"] for o in (field_spec.get("options_json") or []) if o.get("is_enabled", True)
        ]
        ok, norm, _ = validate_catalog_attr_value("ENUM", code, value, enabled_codes)
        if not ok:
            return False, None, f"Field '{code}' must be one of {enabled_codes}"
        return True, norm, None

    if ftype == "MULTI_SELECT":
        enabled_codes = [
            o["code"] for o in (field_spec.get("options_json") or []) if o.get("is_enabled", True)
        ]
        ok, norm, err = validate_catalog_attr_value("MULTI_ENUM", code, value, enabled_codes)
        if not ok:
            return False, None, (err or "").replace("Attribute ", "Field ")
        min_sel = rules.get("min_select")
        max_sel = rules.get("max_select")
        if min_sel is not None and len(norm) < int(min_sel):
            return False, None, f"Field '{code}' requires at least {min_sel} selections"
        if max_sel is not None and len(norm) > int(max_sel):
            return False, None, f"Field '{code}' allows at most {max_sel} selections"
        return True, norm, None

    if ftype == "EMAIL":
        ok, norm, _ = validate_catalog_attr_value("TEXT", code, value, [])
        if not ok or len(norm) > 254 or not _EMAIL_RE.fullmatch(norm):
            return False, None, f"Field '{code}' must be a valid email address"
        if min_len is not None and len(norm) < min_len:
            return False, None, f"Field '{code}' must be at least {min_len} characters"
        if max_len is not None and len(norm) > max_len:
            return False, None, f"Field '{code}' must be at most {max_len} characters"
        if regex_pattern and not re.fullmatch(regex_pattern, norm):
            return False, None, f"Field '{code}' does not match required format"
        return True, norm.lower(), None

    if ftype == "PHONE":
        ok, norm, _ = validate_catalog_attr_value("TEXT", code, value, [])
        if not ok:
            return False, None, f"Field '{code}' must be a valid phone number with country code"
        compact = re.sub(r"[\s\-()]", "", norm)
        if not _PHONE_RE.fullmatch(compact):
            return False, None, f"Field '{code}' must be in E.164 format (+<country><number>)"
        if min_len is not None and len(compact) < min_len:
            return False, None, f"Field '{code}' must be at least {min_len} characters"
        if max_len is not None and len(compact) > max_len:
            return False, None, f"Field '{code}' must be at most {max_len} characters"
        if regex_pattern and not re.fullmatch(regex_pattern, compact):
            return False, None, f"Field '{code}' does not match required format"
        return True, compact, None

    if ftype == "URL":
        ok, norm, _ = validate_catalog_attr_value("TEXT", code, value, [])
        if not ok:
            return False, None, f"Field '{code}' must be a valid HTTP/HTTPS URL"
        cap = max_len if max_len is not None else 2048
        if len(norm) > cap:
            return False, None, f"Field '{code}' exceeds maximum URL length of {cap}"
        if min_len is not None and len(norm) < min_len:
            return False, None, f"Field '{code}' must be at least {min_len} characters"
        parsed = urlparse(norm)
        if parsed.scheme.lower() not in ("http", "https") or not parsed.netloc:
            return False, None, f"Field '{code}' must be a valid HTTP/HTTPS URL"
        if regex_pattern and not re.fullmatch(regex_pattern, norm):
            return False, None, f"Field '{code}' does not match required format"
        return True, norm, None

    if ftype == "DATE":
        ok, norm, _ = validate_catalog_attr_value("TEXT", code, value, [])
        if not ok or not _ISO_DATE_RE.fullmatch(norm):
            return False, None, f"Field '{code}' must be an ISO date (YYYY-MM-DD)"
        try:
            parsed_date = datetime.date.fromisoformat(norm)
        except ValueError:
            return False, None, f"Field '{code}' is not a valid calendar date"
        ref_today = today or datetime.date.today()
        if rules.get("date_not_future") and parsed_date > ref_today:
            return False, None, f"Field '{code}' cannot be a future date"
        if rules.get("date_not_past") and parsed_date < ref_today:
            return False, None, f"Field '{code}' cannot be a past date"
        return True, norm, None

    if ftype in ("DOCUMENT", "IMAGE"):
        if not isinstance(value, dict):
            return False, None, f"Field '{code}' must be a document reference object"
        doc_id = value.get("document_id")
        try:
            UUID(str(doc_id))
        except (TypeError, ValueError):
            return False, None, f"Field '{code}' requires a valid UUID 'document_id'"
        allowed_mimes = set(field_spec.get("allowed_mime_types") or [])
        mime = value.get("mime_type")
        if mime is not None:
            if not isinstance(mime, str) or mime.lower() not in allowed_mimes:
                return False, None, f"Field '{code}' mime_type is not allowed"
        size_bytes = value.get("size_bytes")
        max_size = field_spec.get("max_file_size_bytes")
        if size_bytes is not None:
            if isinstance(size_bytes, bool) or not isinstance(size_bytes, int) or size_bytes <= 0:
                return False, None, f"Field '{code}' size_bytes must be a positive integer"
            if max_size is not None and size_bytes > max_size:
                return False, None, f"Field '{code}' exceeds max file size of {max_size} bytes"
        if field_spec.get("requires_expiry_date"):
            exp = value.get("expiry_date")
            exp_ok, _, _ = validate_seller_field_value(
                {"field_type": "DATE", "field_code": f"{code}.expiry_date", "validation_rules_json": {}},
                exp,
                today=today,
            )
            if not exp_ok:
                return False, None, f"Field '{code}' requires a valid ISO 'expiry_date' (YYYY-MM-DD)"
        return True, value, None

    if ftype == "REPEATABLE_GROUP":
        if not isinstance(value, list):
            return False, None, f"Field '{code}' must be a list of items"
        min_items = int(rules.get("min_items", 0))
        max_items = int(rules.get("max_items", 50))
        if len(value) < min_items:
            return False, None, f"Field '{code}' requires at least {min_items} items"
        if len(value) > max_items:
            return False, None, f"Field '{code}' allows at most {max_items} items"
        children = {c["field_code"]: c for c in (field_spec.get("children") or []) if c.get("is_enabled", True)}
        normalized_items: list[dict[str, Any]] = []
        for idx, item in enumerate(value):
            if not isinstance(item, dict):
                return False, None, f"Field '{code}[{idx}]' must be an object"
            norm_item: dict[str, Any] = {}
            for k, v in item.items():
                cspec = children.get(k)
                if cspec is None:
                    return False, None, f"Field '{code}[{idx}]' contains unknown child field '{k}'"
                cok, cval, cerr = validate_seller_field_value(cspec, v, today=today)
                if not cok:
                    return False, None, f"{code}[{idx}]: {cerr}"
                norm_item[k] = cval
            normalized_items.append(norm_item)
        return True, normalized_items, None

    return False, None, f"Unsupported field_type '{ftype}'"
