"""Phase 4C Domain Models: Context-First Conversational Flows, Intent Rules, Quick Actions & Confirmation (Python 3.9)."""
from dataclasses import dataclass, field
import re
from typing import Any, Dict, FrozenSet, List, Optional, Sequence, Tuple

from customer_support.domain.enums import (
    ChatIntentRuleStatus,
    ChatMessageResponseType,
    ChatSenderType,
    ChatSessionStatus,
    DomainCategory,
)
from customer_support.domain.errors import ValidationError
from customer_support.domain.models import validate_non_empty_text, validate_safe_id


ALLOWED_CHAT_LOCALES: FrozenSet[str] = frozenset({"en", "en-IN", "hi", "hi-IN", "hi-Latn", "hinglish"})
_UNSAFE_CODE_RE = re.compile(r"(__import__|eval\s*\(|exec\s*\(|lambda\s*:|<script|;\s*drop\s+table)", re.IGNORECASE)

# Allowlisted internal Intent-to-API handlers ONLY (zero arbitrary URLs or exec/eval)
ALLOWLISTED_CHAT_HANDLERS: Dict[str, Dict[str, Any]] = {
    "order.status": {
        "handler_id": "order.status",
        "classification": "READ_ONLY",
        "required_entity": "ORDER",
        "capability_id": "order.read_status",
        "requires_confirmation": False,
        "canonical_api": "GET /api/commerce/orders/{order_id}",
    },
    "shipment.status": {
        "handler_id": "shipment.status",
        "classification": "READ_ONLY",
        "required_entity": "ORDER",
        "capability_id": "shipment.track_basic",
        "requires_confirmation": False,
        "canonical_api": "public.commerce_shipments",
    },
    "order.cancel_eligibility": {
        "handler_id": "order.cancel_eligibility",
        "classification": "READ_ONLY",
        "required_entity": "ORDER",
        "capability_id": "order.cancel_eligibility_check",
        "requires_confirmation": False,
        "canonical_api": "services/commerce_orders.py::get_user_order",
    },
    "order.cancel_request": {
        "handler_id": "order.cancel_request",
        "classification": "CONSEQUENTIAL",
        "required_entity": "ORDER",
        "capability_id": "order.cancel_full",
        "requires_confirmation": True,
        "canonical_api": "POST /api/v1/support/customer/tickets/{ticket_id}/cancel-request",
    },
    "order.partial_cancel_review": {
        "handler_id": "order.partial_cancel_review",
        "classification": "CONSEQUENTIAL",
        "required_entity": "ORDER",
        "capability_id": "order.cancel_partial",
        "requires_confirmation": True,
        "canonical_api": "POST /api/v1/support/customer/tickets",
    },
    "order.return_or_replacement_review": {
        "handler_id": "order.return_or_replacement_review",
        "classification": "CONSEQUENTIAL",
        "required_entity": "ORDER",
        "capability_id": "order.replacement_create",
        "requires_confirmation": True,
        "canonical_api": "POST /api/v1/support/customer/tickets",
    },
    "refund.status": {
        "handler_id": "refund.status",
        "classification": "READ_ONLY",
        "required_entity": "ORDER",
        "capability_id": "refund.read_status",
        "requires_confirmation": False,
        "canonical_api": "services/commerce_orders.py::get_user_order_refund",
    },
    "payment.status": {
        "handler_id": "payment.status",
        "classification": "READ_ONLY",
        "required_entity": "PAYMENT",
        "capability_id": "payment.read_and_recover",
        "requires_confirmation": False,
        "canonical_api": "services/commerce_orders.py::recover_checkout_payment",
    },
    "wallet.status": {
        "handler_id": "wallet.status",
        "classification": "READ_ONLY",
        "required_entity": "WALLET",
        "capability_id": "wallet.read_history",
        "requires_confirmation": False,
        "canonical_api": "GET /api/wallet/balance",
    },
    "wallet.credit_review": {
        "handler_id": "wallet.credit_review",
        "classification": "CONSEQUENTIAL",
        "required_entity": "WALLET",
        "capability_id": "wallet.credit_adjustment",
        "requires_confirmation": True,
        "canonical_api": "POST /api/v1/support/customer/tickets",
    },
    "challenge.progress": {
        "handler_id": "challenge.progress",
        "classification": "READ_ONLY",
        "required_entity": "CHALLENGE",
        "capability_id": "challenge.read_progress",
        "requires_confirmation": False,
        "canonical_api": "GET /api/challenges-v2/official/{challenge_id}/progress",
    },
    "activity.sync_status": {
        "handler_id": "activity.sync_status",
        "classification": "READ_ONLY",
        "required_entity": "ACTIVITY_SYNC",
        "capability_id": "activity.read_sync_status",
        "requires_confirmation": False,
        "canonical_api": "GET /api/v1/activity/steps/today",
    },
    "diagnostics.status": {
        "handler_id": "diagnostics.status",
        "classification": "READ_ONLY",
        "required_entity": "DIAGNOSTIC_BOOKING",
        "capability_id": "diagnostics.read_booking",
        "requires_confirmation": False,
        "canonical_api": "UNAVAILABLE_GAP_04",
    },
    "device.status": {
        "handler_id": "device.status",
        "classification": "READ_ONLY",
        "required_entity": "DEVICE",
        "capability_id": "device.read_registration",
        "requires_confirmation": False,
        "canonical_api": "UNAVAILABLE_GAP_05",
    },
    "ticket.status": {
        "handler_id": "ticket.status",
        "classification": "READ_ONLY",
        "required_entity": "TICKET",
        "capability_id": "order.read_status",
        "requires_confirmation": False,
        "canonical_api": "GET /api/v1/support/customer/tickets/{ticket_id}",
    },
    "marketplace.search": {
        "handler_id": "marketplace.search",
        "classification": "READ_ONLY",
        "required_entity": None,
        "capability_id": "commerce.catalog_search",
        "requires_confirmation": False,
        "canonical_api": "GET /api/commerce/products",
    },
    "complaint.create_confirmed": {
        "handler_id": "complaint.create_confirmed",
        "classification": "CONSEQUENTIAL",
        "required_entity": None,
        "capability_id": None,
        "requires_confirmation": True,
        "canonical_api": "POST /api/v1/support/customer/tickets",
    },
    "safety.immediate_escalate": {
        "handler_id": "safety.immediate_escalate",
        "classification": "CONSEQUENTIAL",
        "required_entity": None,
        "capability_id": None,
        "requires_confirmation": False,  # Urgent food safety bypasses delay
        "canonical_api": "POST /api/v1/support/customer/chat/sessions/{session_id}/escalate",
    },
}


# Deterministic normalization aliases covering English, transliterated Hinglish, and common Devanagari Hindi terms.
_DEVANAGARI_TO_LATIN: Tuple[Tuple[str, str], ...] = (
    ("मेरा", "mera"),
    ("ऑर्डर", "order"),
    ("आर्डर", "order"),
    ("कहाँ", "kahan"),
    ("कहा", "kahan"),
    ("कब", "kab"),
    ("आएगा", "aayega"),
    ("कैंसल", "cancel"),
    ("रद्द", "cancel"),
    ("करना", "karna"),
    ("नहीं", "nahi"),
    ("नही", "nahi"),
    ("मत", "mat"),
    ("रिफंड", "refund"),
    ("पैसे", "paise"),
    ("सिक्के", "coins"),
    ("कॉइन", "coins"),
    ("चैलेंज", "challenge"),
    ("मिला", "mila"),
    ("खराब", "spoiled"),
    ("प्रोडक्ट", "product"),
    ("प्रॉडक्ट", "product"),
    ("दिखाओ", "dikhao"),
    ("दाम", "price"),
    ("कीमत", "price"),
    ("खरीदना", "buy"),
    ("उपलब्ध", "available"),
    ("मिलेगा", "milega"),
)

_DISCOVERY_COMPLAINT_GUARD_TOKENS: Tuple[str, ...] = (
    "damaged",
    "damage",
    "broken",
    "defective",
    "missing",
    "wrong",
    "refund",
    "cancel",
    "cancelled",
    "canceled",
    "fake",
    "counterfeit",
    "nakli",
    "expired",
    "expiry",
    "tampered",
    "spoiled",
    "complaint",
    "delayed",
    "return",
    "replacement",
)

_MEDICAL_ADVICE_GUARD_TOKENS: Tuple[str, ...] = (
    "diabetes",
    "diabetic",
    "hypertension",
    "pregnancy",
    "pregnant",
    "pcod",
    "pcos",
    "thyroid",
    "kidney",
    "liver",
    "disease",
    "illness",
    "symptom",
    "symptoms",
    "fever",
    "pain",
    "cure",
    "treat",
    "treatment",
    "medicine",
    "prescribe",
    "prescription",
    "dosage",
    "bimari",
    "ilaj",
    "dawai",
)

_NEGATION_PHRASES: Tuple[str, ...] = (
    "do not cancel",
    "dont cancel",
    "don't cancel",
    "not cancel",
    "cancel mat",
    "mat cancel",
    "nahi cancel",
    "cancel nahi",
    "why was my order cancelled",
    "why was order cancelled",
    "kyu cancel",
    "kyun cancel",
    "can i cancel",
    "could i cancel",
    "the other order",
    "previous order",
    "dusra order",
)

_SAFETY_TERMS: Tuple[str, ...] = (
    "food poisoning",
    "poisoning",
    "allergic reaction",
    "allergic",
    "allergy",
    "allergies",
    "adverse reaction",
    "contaminated",
    "contamination",
    "chemical smell",
    "chemical taste",
    "foul smell",
    "weird smell",
    "insect in",
    "worm in",
    "glass piece",
    "plastic piece",
    "metal piece",
    "foreign object",
    "fungus",
    "faphundi",
    "mold",
    "mould",
    "spoiled",
    "spoilt",
    "rotten",
    "expired product",
    "expired medicine",
    "expired supplement",
    "already expired",
    "sick after eating",
    "sick after drinking",
    "sick after taking",
    "rash",
    "rashes",
    "hive",
    "hives",
    "blister",
    "blisters",
    "itching",
    "khujli",
    "swelling",
    "sujan",
    "breathing difficulty",
    "shortness of breath",
    "saans lene mein dikkat",
    "chest tightness",
    "dizziness",
    "fainting",
    "palpitations",
    "chakkar",
    "seene mein dard",
    "चक्कर",
    "choking",
    "hospitalized",
    "er visit",
    "vomit",
    "vomits",
    "vomited",
    "vomiting",
    "puked",
    "puking",
    "nausea",
    "diarrhea",
    "diarrhoea",
    "loose motions",
    "ulti",
    "ultiyan",
    "dast",
    "tampered",
    "unsealed",
    "resealed",
    "seal broken",
    "seal cut",
    "seal tooti",
    "seal tuti",
    "खराब",
    "उल्टी",
    "दस्त",
    "एलर्जी",
    "सूजन",
    "एक्सपायर्ड",
)

_SAFETY_CLAUSE_SPLIT_RE = re.compile(
    r"(?:[.,;!?।\n]+|\b(?:but|and|however|yet|though|although|except|now|later|afterwards|lekin|par|magar)\b)",
    re.IGNORECASE,
)
_PEDIATRIC_OR_CAREGIVER_TOKENS = frozenset(
    {"baby", "infant", "toddler", "child", "kid", "kids", "son", "daughter", "bacha", "baccha", "bachcha"}
)
_DISTRESS_TOKENS = frozenset(
    {
        "rash",
        "rashes",
        "hive",
        "hives",
        "vomit",
        "vomited",
        "vomiting",
        "fever",
        "swelling",
        "sick",
        "crying",
        "diarrhea",
        "diarrhoea",
        "allergy",
        "allergic",
    }
)


def _is_signal_negated_in_clause(clause_norm: str, clause_raw: str, signal: str) -> bool:
    escaped = re.escape(signal)
    if re.search(
        rf"\b(?:no|not|without|nahi|koi\s+nahi|never|zero|none)\s+(?:any\s+|severe\s+|major\s+)?{escaped}\b",
        clause_norm,
    ):
        return True
    if re.search(rf"\b{escaped}\s+(?:nahi|nhi|nai)\b", clause_norm):
        return True
    if signal in {"mold", "mould", "fungus"} and f"no {signal}" in clause_norm:
        return True
    if signal == "खराब" and ("kharab nahi" in clause_norm or "खराब नहीं" in clause_raw.lower()):
        return True
    if signal.startswith("seal") and any(
        g in clause_norm
        for g in ("seal is intact", "seal intact", "seal not broken", "seal sahi hai", "not tampered")
    ):
        return True
    if "expir" in signal and any(g in clause_norm for g in ("not expired", "not past expiry", "expire nahi")):
        return True
    if signal in {"allergic reaction", "allergic", "allergy"} and any(
        g in clause_norm for g in ("no allergic reaction", "no allergy", "no adverse reaction")
    ):
        return True
    return False


def has_deterministic_safety_signal(raw_text: str) -> bool:
    """Clause-aware, per-signal P0 safety check covering the full 4,000-char API message."""
    bounded = (raw_text or "")[:4000]
    for clause_raw in _SAFETY_CLAUSE_SPLIT_RE.split(bounded):
        c_raw = clause_raw.strip()
        if not c_raw:
            continue
        c_norm = normalize_chat_utterance(c_raw)
        c_tokens = set(c_norm.split())
        padded = f" {c_norm} "
        for term in _SAFETY_TERMS:
            is_ascii = all(ord(ch) < 128 for ch in term)
            if is_ascii:
                present = (term in c_tokens) if " " not in term else (f" {term} " in padded)
            else:
                present = term in c_raw.lower()
            if present and not _is_signal_negated_in_clause(c_norm, c_raw, term):
                return True
        if (_PEDIATRIC_OR_CAREGIVER_TOKENS & c_tokens) and any(
            d in c_tokens and not _is_signal_negated_in_clause(c_norm, c_raw, d)
            for d in _DISTRESS_TOKENS
        ):
            return True
    return False


def normalize_chat_utterance(text: str) -> str:
    """Safely normalize English, Hinglish & Hindi text over full accepted message without ML."""
    bounded = (text or "").strip()[:4000]
    for dev, lat in _DEVANAGARI_TO_LATIN:
        if dev in bounded:
            bounded = bounded.replace(dev, f" {lat} ")
    low = bounded.lower()
    low = re.sub(r"[^\w\s]", " ", low)
    return re.sub(r"\s+", " ", low).strip()


def validate_no_unsafe_expression(obj: Any, label: str) -> None:
    serialized = str(obj)
    if _UNSAFE_CODE_RE.search(serialized):
        raise ValidationError(f"{label} contains forbidden executable expression")


def validate_flow_graph(graph: Dict[str, Any]) -> None:
    """Validate declarative flow DAG/graph structure, reachability, cycle exit & handler safety."""
    validate_no_unsafe_expression(graph, "flow_graph")
    if not isinstance(graph, dict):
        raise ValidationError("Flow graph must be a JSON object")
    start_node = graph.get("start_node")
    nodes = graph.get("nodes")
    if not isinstance(start_node, str) or not start_node.strip():
        raise ValidationError("Flow graph requires non-empty 'start_node'")
    if not isinstance(nodes, dict) or start_node not in nodes:
        raise ValidationError("Flow graph 'start_node' must exist in 'nodes'")

    valid_node_types = {"STEP", "QUESTION", "FORM", "EVIDENCE", "ACTION", "HANDOFF", "END"}
    for nid, nspec in nodes.items():
        if not isinstance(nspec, dict):
            raise ValidationError(f"Flow node '{nid}' must be an object")
        ntype = str(nspec.get("type") or "").upper()
        if ntype not in valid_node_types:
            raise ValidationError(f"Flow node '{nid}' has invalid type '{ntype}'")
        handler = nspec.get("handler_id")
        if handler is not None:
            if str(handler) not in ALLOWLISTED_CHAT_HANDLERS:
                raise ValidationError(f"Flow node '{nid}' references un-allowlisted handler '{handler}'")
            hmeta = ALLOWLISTED_CHAT_HANDLERS[str(handler)]
            if hmeta["requires_confirmation"] and not nspec.get("requires_confirmation", False):
                raise ValidationError(
                    f"Consequential node '{nid}' handler '{handler}' must require explicit confirmation"
                )
        for nxt in nspec.get("transitions", {}).values() if isinstance(nspec.get("transitions"), dict) else []:
            if nxt not in nodes:
                raise ValidationError(f"Flow node '{nid}' references missing transition node '{nxt}'")
        default_nxt = nspec.get("next")
        if default_nxt is not None and default_nxt not in nodes:
            raise ValidationError(f"Flow node '{nid}' references missing next node '{default_nxt}'")

    # Reachability + termination check (no pure unreachable/endless non-terminating cycles)
    visited: set = set()
    queue: List[str] = [start_node]
    terminal_types = {"HANDOFF", "END"}
    while queue:
        cur = queue.pop(0)
        if cur in visited:
            continue
        visited.add(cur)
        ns = nodes[cur]
        targets: List[str] = []
        if ns.get("next"):
            targets.append(str(ns["next"]))
        if isinstance(ns.get("transitions"), dict):
            targets.extend(str(v) for v in ns["transitions"].values())
        for t in targets:
            if t not in visited:
                queue.append(t)

    unreachable = set(nodes.keys()) - visited
    if unreachable:
        raise ValidationError(f"Flow graph contains unreachable nodes: {sorted(unreachable)}")

    if not any(str(nodes[nid].get("type") or "").upper() in terminal_types for nid in visited):
        raise ValidationError("Flow graph must contain at least one HANDOFF or END termination node")

    # Ensure every reachable node can reach a terminal node (prevents trap cycles without exit!)
    can_terminate = {nid for nid in visited if str(nodes[nid].get("type") or "").upper() in terminal_types}
    changed = True
    while changed:
        changed = False
        for nid in visited:
            if nid in can_terminate:
                continue
            ns = nodes[nid]
            targets = []
            if ns.get("next"):
                targets.append(str(ns["next"]))
            if isinstance(ns.get("transitions"), dict):
                targets.extend(str(v) for v in ns["transitions"].values())
            if any(t in can_terminate for t in targets):
                can_terminate.add(nid)
                changed = True
    trapped = visited - can_terminate
    if trapped:
        raise ValidationError(f"Flow graph contains nodes in cycle with no termination path: {sorted(trapped)}")


@dataclass(frozen=True)
class ChatIntentRule:
    id: str
    rule_code: str
    intent_id: str
    version: int
    status: ChatIntentRuleStatus
    locale_patterns: Dict[str, Any]  # {"locales": [...], "phrases": [...], "keywords": [...], "negations": [...]}
    entity_hints: Tuple[str, ...]
    required_entity_type: Optional[str]
    required_slots: Tuple[str, ...]
    allowed_handler: str
    requires_clarification: bool
    safety_flag: bool
    priority: int
    target_flow_id: Optional[str] = None
    confidence_floor: float = 0.5
    row_version: int = 1
    created_by: str = ""
    published_by: Optional[str] = None
    published_at: Optional[str] = None
    created_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "intent_rule_id")
        validate_safe_id(self.rule_code, "rule_code")
        validate_safe_id(self.intent_id, "intent_id")
        validate_no_unsafe_expression(self.locale_patterns, "locale_patterns")
        if self.allowed_handler not in ALLOWLISTED_CHAT_HANDLERS:
            raise ValidationError(f"Intent rule handler '{self.allowed_handler}' is not allowlisted")
        if self.priority < 0:
            raise ValidationError("Intent rule priority must be >= 0")


@dataclass(frozen=True)
class ChatFlowDefinition:
    id: str
    flow_code: str
    name: str
    domain_category: DomainCategory
    default_category_id: Optional[str]
    status: ChatIntentRuleStatus
    draft_graph: Dict[str, Any]
    row_version: int = 1
    created_by: str = ""
    created_at: str = ""
    updated_at: str = ""

    def __post_init__(self) -> None:
        validate_safe_id(self.id, "flow_id")
        validate_safe_id(self.flow_code, "flow_code")
        validate_non_empty_text(self.name, "flow_name", max_len=120)
        validate_flow_graph(self.draft_graph)


@dataclass(frozen=True)
class ChatFlowVersion:
    id: str
    flow_id: str
    version: int
    snapshot: Dict[str, Any]
    published_by: str
    published_at: str


@dataclass(frozen=True)
class ChatSession:
    id: str
    customer_id: str
    session_epoch: str
    status: ChatSessionStatus
    flow_id: Optional[str]
    flow_version_id: Optional[str]
    flow_version: Optional[int]
    current_node_key: Optional[str]
    linked_ticket_id: Optional[str]
    detected_locale: str
    safety_escalated: bool
    validated_context: Dict[str, Any] = field(default_factory=dict)
    collected_fields: Dict[str, Any] = field(default_factory=dict)
    pending_action: Optional[Dict[str, Any]] = None
    confirmation_state: Optional[Dict[str, Any]] = None
    handoff_payload: Optional[Dict[str, Any]] = None
    idempotency_key: str = ""
    row_version: int = 1
    last_activity_at: str = ""
    expires_at: str = ""
    created_at: str = ""
    updated_at: str = ""


@dataclass(frozen=True)
class ChatMessage:
    id: str
    chat_session_id: str
    customer_id: str
    sender_type: ChatSenderType
    response_type: Optional[ChatMessageResponseType]
    raw_text: str
    normalized_text: str
    locale: str
    client_message_id: Optional[str]
    structured_response: Dict[str, Any] = field(default_factory=dict)
    metadata: Dict[str, Any] = field(default_factory=dict)
    created_at: str = ""


def match_deterministic_intent(
    raw_text: str,
    rules: Sequence[ChatIntentRule],
) -> Dict[str, Any]:
    """Deterministic, LLM-free EN/HI/Hinglish intent scoring with explicit negation & safety overrides."""
    norm = normalize_chat_utterance(raw_text)
    if not norm:
        return {"matched": False, "reason": "EMPTY", "safety_triggered": False, "ambiguous": False}

    if has_deterministic_safety_signal(raw_text):
        return {
            "matched": True,
            "intent_id": "SAFETY_COMPLIANCE",
            "rule_code": "BUILTIN_SAFETY_OVERRIDE",
            "rule_version": 1,
            "allowed_handler": "safety.immediate_escalate",
            "safety_triggered": True,
            "negated": False,
            "ambiguous": False,
            "confidence": 1.0,
            "normalized_text": norm,
            "required_entity_type": None,
        }

    negated = any(neg in norm for neg in _NEGATION_PHRASES)
    ambiguous_ref = any(
        tok in norm
        for tok in ("the other order", "previous order", "dusra order", "can i cancel", "could i cancel", "why was my order cancelled")
    )

    best_score = 0.0
    best_rule: Optional[ChatIntentRule] = None
    runner_up = 0.0

    tokens = set(norm.split())
    for r in sorted(rules, key=lambda x: (x.priority, x.rule_code)):
        if r.status != ChatIntentRuleStatus.PUBLISHED:
            continue
        if r.allowed_handler == "marketplace.search":
            if (
                any(tok in tokens for tok in _DISCOVERY_COMPLAINT_GUARD_TOKENS)
                or any(tok in tokens for tok in _MEDICAL_ADVICE_GUARD_TOKENS)
                or "blood pressure" in norm
                or "blood sugar" in norm
                or "medical condition" in norm
            ):
                continue
        pats = r.locale_patterns or {}
        phrases = [str(p).lower().strip() for p in pats.get("phrases", []) if str(p).strip()]
        keywords = [str(k).lower().strip() for k in pats.get("keywords", []) if str(k).strip()]
        rule_negs = [str(n).lower().strip() for n in pats.get("negations", []) if str(n).strip()]
        if any(rn in norm for rn in rule_negs):
            continue

        score = 0.0
        for ph in phrases:
            if ph in norm:
                score = max(score, 0.95)
        if keywords:
            hits = sum(1 for kw in keywords if kw in tokens or (len(kw) >= 4 and kw in norm))
            if hits > 0:
                score = max(score, min(0.9, 0.45 + 0.15 * hits))
        if score >= r.confidence_floor:
            if score > best_score:
                runner_up = best_score
                best_score = score
                best_rule = r
            elif score > runner_up:
                runner_up = score

    if best_rule is None:
        return {
            "matched": False,
            "reason": "NO_RULE_MATCHED",
            "safety_triggered": False,
            "negated": negated,
            "ambiguous": True,
            "normalized_text": norm,
        }

    is_ambig = ambiguous_ref or (negated and ALLOWLISTED_CHAT_HANDLERS[best_rule.allowed_handler]["classification"] == "CONSEQUENTIAL") or (
        best_score - runner_up < 0.08 and runner_up > 0.0
    )
    return {
        "matched": True,
        "intent_id": best_rule.intent_id,
        "rule_id": best_rule.id,
        "rule_code": best_rule.rule_code,
        "rule_version": best_rule.version,
        "allowed_handler": best_rule.allowed_handler,
        "required_entity_type": best_rule.required_entity_type,
        "safety_triggered": best_rule.safety_flag,
        "negated": negated,
        "ambiguous": is_ambig,
        "confidence": round(best_score, 4),
        "normalized_text": norm,
    }
