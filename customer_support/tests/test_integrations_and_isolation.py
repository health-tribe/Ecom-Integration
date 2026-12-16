"""Phase 1A fail-closed external contracts, reference adapter guards, and Python 3.9 checks."""
import ast
import asyncio
import pathlib
import sys
import pytest

from customer_support.domain.errors import (
    CanonicalContractUnavailableError,
    ReferenceAdapterMisuseError,
)
from customer_support.integrations.contracts import (
    FailClosedActorAuthorizationProvider,
    FailClosedDeviceContextBridge,
    FailClosedDiagnosticsContextBridge,
    FailClosedEvidenceStorageProvider,
    FailClosedIdentityProvider,
    FailClosedNotificationDeliveryProvider,
    FailClosedOrderContextProvider,
    FailClosedPartnerRegistryProvider,
    FailClosedPaymentFinancialBridge,
    FailClosedPolicyVersionProvider,
    FailClosedTechnicalIncidentBridge,
    FailClosedRewardsWalletBridge,
)
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceIdentityProvider,
    InMemoryReferenceIncidentBridge,
    reject_test_reference_adapter,
)
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


def test_unavailable_external_dependencies_fail_closed():
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedIdentityProvider().authenticate("tok"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedOrderContextProvider().get_customer_order("c1", "o1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedPaymentFinancialBridge().execute_customer_refund())
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedRewardsWalletBridge().get_wallet_summary("c1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedDiagnosticsContextBridge().get_booking("c1", "b1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedDeviceContextBridge().get_device("c1", "d1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedEvidenceStorageProvider().get_scan_status("k1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedNotificationDeliveryProvider().send())
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedActorAuthorizationProvider().resolve_principal("creds"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedPolicyVersionProvider().get_active_policy("cat-1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedPartnerRegistryProvider().get_partner("partner-1"))
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedTechnicalIncidentBridge().get_incident("PLATFORM", "inc-1"))
    assert asyncio.run(FailClosedActorAuthorizationProvider().validate_assignee("a", "q", None)) is False
    assert asyncio.run(FailClosedActorAuthorizationProvider().validate_actor_role("a", "WATCHER", None)) is False


def test_reference_adapter_isolation_and_production_guards(monkeypatch):
    with pytest.raises(ReferenceAdapterMisuseError):
        InMemoryReferenceIdentityProvider()
    with pytest.raises(ReferenceAdapterMisuseError):
        InMemoryReferenceIncidentBridge()

    with pytest.raises(ReferenceAdapterMisuseError):
        SQLiteReferenceTicketRepository(":memory:")

    with pytest.raises(ReferenceAdapterMisuseError):
        SQLiteReferenceTicketRepository("shopify/webhook_events.db", allow_test_reference=True)

    ref = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    with pytest.raises(ReferenceAdapterMisuseError):
        reject_test_reference_adapter(ref, "CustomerIdentityProvider")

    monkeypatch.setenv("HT_ENV", "production")
    with pytest.raises(ReferenceAdapterMisuseError):
        InMemoryReferenceIdentityProvider(allow_test_reference=True)


def test_python39_compatibility_and_zero_shopify_imports():
    assert sys.version_info[:2] == (3, 9)
    root = pathlib.Path(__file__).resolve().parent.parent
    py_files = sorted(root.rglob("*.py"))
    assert len(py_files) >= 10

    for path in py_files:
        source = path.read_text(encoding="utf-8")
        tree = ast.parse(source, filename=str(path))
        # Ensure zero imports from shopify/connector inside customer_support
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for alias in node.names:
                    assert not alias.name.startswith("shopify") and not alias.name.startswith("connector"), str(path)
            elif isinstance(node, ast.ImportFrom):
                mod = node.module or ""
                assert not mod.startswith("shopify") and not mod.startswith("connector"), str(path)
            elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                annotations = [a.annotation for a in node.args.args + node.args.kwonlyargs if a.annotation]
                if node.returns:
                    annotations.append(node.returns)
                for ann in annotations:
                    for sub in ast.walk(ann):
                        assert not (isinstance(sub, ast.BinOp) and isinstance(sub.op, ast.BitOr)), (
                            f"PEP 604 union annotation disallowed for Python 3.9 in {path}"
                        )
