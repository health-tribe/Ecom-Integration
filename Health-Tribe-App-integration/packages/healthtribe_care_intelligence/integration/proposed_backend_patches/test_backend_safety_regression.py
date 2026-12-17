"""
Executable pytest suite for `01_backend_safety_taxonomy.patch` against
`customer_support/domain/phase4c_models.py` and `customer_support/domain/phase4c/service.py`.

Applies the proposed patch to a temporary copy of `phase4c_models.py` so
shared `customer_support/` files remain unmodified while executing real
assertions against the patched safety detector and live `ChatService`
routing workflow.
"""

import asyncio
import importlib.util
import pathlib
import shutil
import subprocess
import sys
import tempfile

import pytest

WORKSPACE = pathlib.Path(__file__).resolve().parents[3]
PATCH_FILE = pathlib.Path(__file__).resolve().with_name("01_backend_safety_taxonomy.patch")
if str(WORKSPACE) not in sys.path:
    sys.path.insert(0, str(WORKSPACE))

import customer_support.domain.phase4c.service as phase4c_service_mod  # noqa: E402
from customer_support.domain.enums import (  # noqa: E402
    ChatMessageResponseType,
    DomainCategory,
    EntityType,
    PrincipalType,
    Priority,
    SupportRole,
)
from customer_support.domain.models import SupportPrincipal  # noqa: E402
from customer_support.domain.phase4a.service import KnowledgeBaseService  # noqa: E402
from customer_support.domain.phase4c.service import (  # noqa: E402
    ChatService,
    _sanitize_ml_kit_candidates,
)
from customer_support.domain.tickets.service import TicketService  # noqa: E402
from customer_support.integrations.reference_adapters import (  # noqa: E402
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceOrderContextProvider,
    InMemoryReferencePolicyProvider,
    InMemoryReferenceRewardsWalletBridge,
)
from customer_support.persistence.sqlite_phase4a import SQLitePhase4ARepository  # noqa: E402
from customer_support.persistence.sqlite_phase4c import SQLitePhase4CRepository  # noqa: E402
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository  # noqa: E402


def _load_patched_phase4c_models():
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = pathlib.Path(tmp)
        rel = pathlib.Path("customer_support/domain/phase4c_models.py")
        target = tmp_path / rel
        target.parent.mkdir(parents=True)
        shutil.copy2(WORKSPACE / rel, target)
        res = subprocess.run(
            ["patch", "-p1", "-i", str(PATCH_FILE)],
            cwd=str(tmp_path),
            capture_output=True,
            text=True,
        )
        assert res.returncode == 0, res.stdout + res.stderr
        spec = importlib.util.spec_from_file_location("patched_phase4c_models", str(target))
        mod = importlib.util.module_from_spec(spec)
        assert spec and spec.loader
        spec.loader.exec_module(mod)
        return mod


@pytest.mark.parametrize(
    ("utterance", "expected_safety"),
    [
        ("My baby got rashes and vomiting after drinking this shake", True),
        ("Baby developed hives and rashes after drinking protein shake", True),
        ("Feeling severe dizziness and chest tightness after taking capsules", True),
        ("weird chemical smell aa rahi h aur seal tape cut karke dubara chipkaya lag raha", True),
        ("product is not expired, only the outer box is crushed", False),
        ("product is not expired, but my child has rashes and seal is broken", True),
        (
            "Earlier I had no allergic reaction, but now my baby got hives and vomiting after drinking this shake",
            True,
        ),
        ("Pehle koi side effect nahi tha, lekin ab pet kharab aur ulti ho rahi hai", True),
        ("I have no allergic reaction and no vomiting, just checking order status", False),
    ],
)
def test_patched_backend_safety_detector_executable(utterance: str, expected_safety: bool):
    mod = _load_patched_phase4c_models()
    out = mod.match_deterministic_intent(utterance, [])
    assert bool(out.get("safety_triggered")) is expected_safety
    if expected_safety:
        assert out["intent_id"] == "SAFETY_COMPLIANCE"
        assert out["rule_code"] == "BUILTIN_SAFETY_OVERRIDE"
        assert out["allowed_handler"] == "safety.immediate_escalate"


def test_chat_service_p0_routing_and_minimal_ml_candidate_sanitization(
    tmp_path: pathlib.Path,
    monkeypatch: pytest.MonkeyPatch,
):
    patched_models = _load_patched_phase4c_models()
    monkeypatch.setattr(
        phase4c_service_mod,
        "match_deterministic_intent",
        patched_models.match_deterministic_intent,
    )

    core = SQLiteReferenceTicketRepository(
        str(tmp_path / "safety_chat.db"), allow_test_reference=True
    )
    phase4a_repo = SQLitePhase4ARepository(core)
    phase4c_repo = SQLitePhase4CRepository(core)
    identity = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    identity.register_entity("cust-safety-1", EntityType.ORDER, "ord-1")
    orders = InMemoryReferenceOrderContextProvider(allow_test_reference=True)
    rewards = InMemoryReferenceRewardsWalletBridge(allow_test_reference=True)
    policies = InMemoryReferencePolicyProvider(allow_test_reference=True)
    policies.register_policy(
        policy_id="pol-gen",
        policy_version_id="pol-gen-v1",
        version=1,
        rules={"auto": True},
        category_id="cat-safety",
    )

    ticket_svc = TicketService(core, identity_provider=identity, policy_provider=policies)
    kb_svc = KnowledgeBaseService(repo=phase4a_repo)
    chat_svc = ChatService(
        repo=phase4c_repo,
        ticket_service=ticket_svc,
        knowledge_service=kb_svc,
        identity_provider=identity,
        order_provider=orders,
        rewards_bridge=rewards,
    )

    principal = SupportPrincipal(
        actor_id="cust-safety-1",
        actor_type=PrincipalType.CUSTOMER,
        role=SupportRole.CUSTOMER,
        session_epoch="ep-1",
    )

    # 1. Verify _sanitize_ml_kit_candidates strips forbidden fields & keeps only tokens + language
    sanitized = _sanitize_ml_kit_candidates(
        {
            "detected_language": "en",
            "candidate_tokens": ["HT-20261216-ORD901"],
            "barcodes": [{"raw": "upi://pay?pa=evil@upi&am=9999"}],
            "ocr_summary": {"raw_text": "SECRET OCR"},
            "job_id": "diag-123",
        }
    )
    assert set(sanitized.keys()) == {"source", "detected_language", "candidate_tokens"}
    assert sanitized["detected_language"] == "en"
    assert sanitized["candidate_tokens"] == ["HT-20261216-ORD901"]

    # 2. Verify live ChatService P0 safety routing on negated-earlier + subsequent pediatric reaction
    async def run_flow():
        session, _, _, _ = await chat_svc.start_session(
            principal, idempotency_key="sess-safety-1"
        )
        updated_session, bot_msg, _ = await chat_svc.submit_message(
            principal,
            session.id,
            raw_text=(
                "Earlier I had no allergic reaction, but now my baby got "
                "rashes and vomiting after drinking this shake"
            ),
            client_message_id="msg-safety-1",
            expected_row_version=session.row_version,
            ml_kit_candidates={
                "detected_language": "en",
                "candidate_tokens": ["HT-20261216-ORD901"],
            },
        )
        return updated_session, bot_msg

    updated_session, bot_msg = asyncio.run(run_flow())
    assert bot_msg.response_type == ChatMessageResponseType.SAFETY_ESCALATION
    assert updated_session.row_version > 1
