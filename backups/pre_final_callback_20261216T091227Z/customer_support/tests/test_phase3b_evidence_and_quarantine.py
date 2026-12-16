"""Phase 3B tests: Evidence Storage, Quarantine, Malware Scan, Clinical RBAC, Legal Hold & F06 Staging (Python 3.9)."""
import asyncio
from datetime import datetime, timedelta, timezone
import hashlib
from pathlib import Path
from typing import Any, Dict, Optional

from fastapi import FastAPI, Header
from fastapi.testclient import TestClient
import pytest

from customer_support.api.router import create_support_router
from customer_support.domain.enums import (
    AttachmentVisibility,
    DomainCategory,
    EntityType,
    PrincipalType,
    Priority,
    ScanStatus,
    Severity,
    SourceChannel,
    SupportRole,
)
from customer_support.domain.errors import CanonicalContractUnavailableError, ReferenceAdapterMisuseError
from customer_support.domain.evidence.service import EvidenceService
from customer_support.domain.models import (
    SupportPrincipal,
    TicketCreateRequest,
    TicketEntityLink,
)
from customer_support.domain.sla.service import SlaEngine, SlaPolicyService
from customer_support.domain.tickets.service import TicketService
from customer_support.integrations.contracts import FailClosedEvidenceStorageProvider
from customer_support.integrations.evidence_sandbox import LocalSandboxEvidenceStorageProvider
from customer_support.integrations.reference_adapters import (
    InMemoryReferenceActorProvider,
    InMemoryReferenceIdentityProvider,
    InMemoryReferencePolicyProvider,
)
from customer_support.persistence.sqlite_phase1b import SQLitePhase1BRepository
from customer_support.persistence.sqlite_phase2b import SQLitePhase2BRepository
from customer_support.persistence.sqlite_phase3b import SQLitePhase3BRepository
from customer_support.persistence.sqlite_reference import SQLiteReferenceTicketRepository


_PNG_BYTES = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR-valid-test-image-data"
_PDF_BYTES = b"%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\nendobj\n"
_HTML_SPOOF = b"<!DOCTYPE html><html><script>alert(1)</script></html>"
_EICAR_BYTES = b"%PDF-1.4\nEICAR-STANDARD-ANTIVIRUS-TEST-FILE\n%%EOF"


class _Clock:
    def __init__(self, dt: datetime) -> None:
        self.now = dt

    def __call__(self) -> datetime:
        return self.now


def _actor(
    role: SupportRole,
    aid: str,
    *pids: str,
    session_epoch: Optional[str] = "ep-1",
) -> SupportPrincipal:
    if role == SupportRole.CUSTOMER:
        atype = PrincipalType.CUSTOMER
        eff_ep: Optional[str] = session_epoch
    elif role in {SupportRole.PARTNER_ADMIN, SupportRole.PARTNER_AGENT}:
        atype = PrincipalType.PARTNER
        eff_ep = None
    elif role == SupportRole.INTERNAL_SERVICE:
        atype = PrincipalType.INTERNAL_SERVICE
        eff_ep = None
    else:
        atype = PrincipalType.ADMIN
        eff_ep = None
    return SupportPrincipal(
        actor_id=aid,
        actor_type=atype,
        role=role,
        partner_ids=frozenset(pids),
        session_epoch=eff_ep,
    )


def _setup(tmp_path: Path, name: str = "phase3b.db") -> Dict[str, Any]:
    db_path = str(tmp_path / name)
    clock = _Clock(datetime(2026, 12, 16, 12, 0, 0, tzinfo=timezone.utc))
    core = SQLiteReferenceTicketRepository(db_path, allow_test_reference=True)
    p1b = SQLitePhase1BRepository(core)
    p2b = SQLitePhase2BRepository(core)
    p3b = SQLitePhase3BRepository(core)
    ident = InMemoryReferenceIdentityProvider(allow_test_reference=True)
    pol_prov = InMemoryReferencePolicyProvider(allow_test_reference=True)
    pol_prov.register_policy(
        policy_id="pol-3b",
        policy_version_id="pv-3b-1",
        version=1,
        rules={"reopen_allowed": True},
        category_id="cat_ev",
    )
    actor_auth = InMemoryReferenceActorProvider(allow_test_reference=True)
    sla_pol = SlaPolicyService(p2b, phase1b_repo=p1b, actor_provider=actor_auth, clock=clock)
    sla_eng = SlaEngine(p2b, sla_pol, core, phase1b_repo=p1b, clock=clock)
    storage = LocalSandboxEvidenceStorageProvider(tmp_path / "sandbox", allow_test_reference=True)
    ev_svc = EvidenceService(
        p3b, core, storage, partner_case_repo=p1b, max_bytes=1024 * 1024, clock=clock
    )
    t_svc = TicketService(core, ident, pol_prov, sla_engine=sla_eng, evidence_service=ev_svc)
    return {
        "clock": clock,
        "core": core,
        "p1b": p1b,
        "p3b": p3b,
        "ident": ident,
        "storage": storage,
        "ev_svc": ev_svc,
        "t_svc": t_svc,
        "sla_pol": sla_pol,
        "sla_eng": sla_eng,
    }


def _mk_client(env: Dict[str, Any], principals: Dict[str, SupportPrincipal]) -> TestClient:
    async def dep(authorization: Optional[str] = Header(default=None)) -> SupportPrincipal:
        if not authorization or authorization not in principals:
            from fastapi import HTTPException
            raise HTTPException(status_code=401, detail="Unauthorized")
        return principals[authorization]

    app = FastAPI()
    app.include_router(
        create_support_router(
            env["t_svc"],
            principal_dependency=dep,
            sla_policy_service=env["sla_pol"],
            sla_engine=env["sla_eng"],
            evidence_service=env["ev_svc"],
        )
    )
    return TestClient(app)


def test_evidence_quarantine_magic_bytes_traversal_and_malware_blocking_http(
    tmp_path: Path,
) -> None:
    """Verify SEC-03 M05: signed upload, path traversal/MIME spoof/size rejection, EICAR malware, delayed scanner & fail-closed."""
    env = _setup(tmp_path, "p3b_q.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    agent1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    scanner = _actor(SupportRole.INTERNAL_SERVICE, "scan-svc")
    env["ident"].register_entity("cust-1", EntityType.ORDER, "ord-1")

    t1 = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_ev",
                domain_category=DomainCategory.COMMERCE,
                subject="Damaged jar photo upload",
                description="Uploading photo evidence",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P2,
                severity=Severity.MEDIUM,
                idempotency_key="ev-t1",
                entity_links=(TicketEntityLink(entity_type=EntityType.ORDER, entity_id="ord-1", partner_id="partner-1"),),
            ),
        )
    )[0]

    client = _mk_client(
        env,
        {"tok-cust": cust1, "tok-ag": agent1, "tok-scan": scanner},
    )
    png_sha = hashlib.sha256(_PNG_BYTES).hexdigest()

    # 1. Path traversal / bad filename / spoofed MIME type / oversize rejected before issuing URL
    for bad_name in ("../secret.png", "dir/photo.png", ".bashrc"):
        assert (
            client.post(
                f"/api/v1/support/tickets/{t1.id}/attachments/upload-url",
                headers={"Authorization": "tok-cust"},
                json={
                    "filename": bad_name,
                    "mime_type": "image/png",
                    "size_bytes": len(_PNG_BYTES),
                    "sha256": png_sha,
                },
            ).status_code
            == 422
        )
    assert (
        client.post(
            f"/api/v1/support/tickets/{t1.id}/attachments/upload-url",
            headers={"Authorization": "tok-cust"},
            json={
                "filename": "payload.exe",
                "mime_type": "application/x-msdownload",
                "size_bytes": 128,
                "sha256": png_sha,
            },
        ).status_code
        == 422
    )
    assert (
        client.post(
            f"/api/v1/support/tickets/{t1.id}/attachments/upload-url",
            headers={"Authorization": "tok-cust"},
            json={
                "filename": "huge.png",
                "mime_type": "image/png",
                "size_bytes": 2 * 1024 * 1024,
                "sha256": png_sha,
            },
        ).status_code
        == 422
    )

    # 2. Spoofed MIME (declared image/png, uploaded HTML script) -> confirm fails scan -> download 409
    spoof_sha = hashlib.sha256(_HTML_SPOOF).hexdigest()
    r_sp = client.post(
        f"/api/v1/support/tickets/{t1.id}/attachments/upload-url",
        headers={"Authorization": "tok-cust"},
        json={
            "filename": "fake.png",
            "mime_type": "image/png",
            "size_bytes": len(_HTML_SPOOF),
            "sha256": spoof_sha,
        },
    )
    assert r_sp.status_code == 201
    sp_att = r_sp.json()["attachment"]
    assert sp_att["scan_status"] == "QUARANTINED"
    env["storage"].upload_bytes_simulated(r_sp.json()["upload"]["object_key"], _HTML_SPOOF)
    r_sp_conf = client.post(
        f"/api/v1/support/tickets/{t1.id}/attachments/{sp_att['id']}/confirm",
        headers={"Authorization": "tok-cust"},
    )
    assert r_sp_conf.status_code == 200
    assert r_sp_conf.json()["scan_status"] == "UPLOAD_FAILED"
    assert (
        client.get(
            f"/api/v1/support/tickets/{t1.id}/attachments/{sp_att['id']}/download-url",
            headers={"Authorization": "tok-ag"},
        ).status_code
        == 409
    )

    # 3. Malware signature EICAR -> INFECTED -> blocked from download & customer cannot forge CLEAN verdict
    mal_sha = hashlib.sha256(_EICAR_BYTES).hexdigest()
    r_mal = client.post(
        f"/api/v1/support/tickets/{t1.id}/attachments/upload-url",
        headers={"Authorization": "tok-cust"},
        json={
            "filename": "invoice.pdf",
            "mime_type": "application/pdf",
            "size_bytes": len(_EICAR_BYTES),
            "sha256": mal_sha,
        },
    )
    mal_id = r_mal.json()["attachment"]["id"]
    env["storage"].upload_bytes_simulated(r_mal.json()["upload"]["object_key"], _EICAR_BYTES)
    r_mal_conf = client.post(
        f"/api/v1/support/tickets/{t1.id}/attachments/{mal_id}/confirm",
        headers={"Authorization": "tok-cust"},
    )
    assert r_mal_conf.json()["scan_status"] == "INFECTED"
    mal_meta = r_mal_conf.json()
    assert (
        client.post(
            f"/api/v1/support/internal/attachments/{mal_id}/scan-result",
            headers={"Authorization": "tok-cust"},
            json={
                "scan_status": "CLEAN",
                "object_key": mal_meta["object_key"],
                "object_version": mal_meta["object_version"],
                "sha256": mal_meta["sha256"],
                "size_bytes": mal_meta["size_bytes"],
                "scan_job_id": mal_meta["scan_job_id"] or "sjob-untrusted",
                "scan_attempt": max(1, mal_meta["scan_attempt"]),
            },
        ).status_code
        == 403
    )
    assert (
        client.get(
            f"/api/v1/support/tickets/{t1.id}/attachments/{mal_id}/download-url",
            headers={"Authorization": "tok-ag"},
        ).status_code
        == 409
    )

    # 4. Valid PNG with delayed scanner: stays QUARANTINED after confirm until trusted scanner marks CLEAN
    env["storage"].delayed_scanner = True
    r_ok = client.post(
        f"/api/v1/support/tickets/{t1.id}/attachments/upload-url",
        headers={"Authorization": "tok-cust"},
        json={
            "filename": "jar_damage.png",
            "mime_type": "image/png",
            "size_bytes": len(_PNG_BYTES),
            "sha256": png_sha,
        },
    )
    ok_id = r_ok.json()["attachment"]["id"]
    env["storage"].upload_bytes_simulated(r_ok.json()["upload"]["object_key"], _PNG_BYTES)
    r_ok_conf = client.post(
        f"/api/v1/support/tickets/{t1.id}/attachments/{ok_id}/confirm",
        headers={"Authorization": "tok-cust"},
    )
    assert r_ok_conf.json()["scan_status"] == "QUARANTINED"
    ok_meta = r_ok_conf.json()
    assert (
        client.get(
            f"/api/v1/support/tickets/{t1.id}/attachments/{ok_id}/download-url",
            headers={"Authorization": "tok-ag"},
        ).status_code
        == 409
    )

    # Trusted scanner callback marks CLEAN using exact bound object & job identity -> download URL succeeds (<=120s TTL, no-store, audited)
    r_scan = client.post(
        f"/api/v1/support/internal/attachments/{ok_id}/scan-result",
        headers={"Authorization": "tok-scan"},
        json={
            "scan_status": "CLEAN",
            "attachment_id": ok_id,
            "object_key": ok_meta["object_key"],
            "object_version": ok_meta["object_version"],
            "sha256": ok_meta["sha256"],
            "size_bytes": ok_meta["size_bytes"],
            "scan_job_id": ok_meta["scan_job_id"],
            "scan_attempt": ok_meta["scan_attempt"],
            "reason": "ClamAV clear",
        },
    )
    assert r_scan.status_code == 200 and r_scan.json()["scan_status"] == "CLEAN"

    r_dl = client.get(
        f"/api/v1/support/tickets/{t1.id}/attachments/{ok_id}/download-url",
        headers={"Authorization": "tok-ag"},
    )
    assert r_dl.status_code == 200
    assert r_dl.headers.get("cache-control") == "no-store"
    assert r_dl.json()["ttl_seconds"] == 120
    assert "download" in r_dl.json()["download_url"]
    audits = asyncio.run(env["core"].list_audit_entries(ticket_id=t1.id))
    assert any(a.action == "ATTACHMENT_DOWNLOAD_URL_ISSUED" and a.entity_id == ok_id for a in audits)

    # 5. Missing EvidenceStorageProvider fails closed
    with pytest.raises(CanonicalContractUnavailableError):
        asyncio.run(FailClosedEvidenceStorageProvider().get_scan_status("x"))


def test_evidence_clinical_partner_cross_account_isolation_and_legal_hold_http(
    tmp_path: Path,
) -> None:
    """Verify SEC-04 CLINICAL_RESTRICTED role gate, cross-account 404, partner isolation & legal hold."""
    env = _setup(tmp_path, "p3b_sec.db")
    cust1 = _actor(SupportRole.CUSTOMER, "cust-1")
    cust2 = _actor(SupportRole.CUSTOMER, "cust-2")
    agent1 = _actor(SupportRole.CUSTOMER_CARE, "ag-1")
    comp1 = _actor(SupportRole.COMPLIANCE_OFFICER, "comp-1")
    part1 = _actor(SupportRole.PARTNER_ADMIN, "p1-admin", "partner-1")
    part2 = _actor(SupportRole.PARTNER_ADMIN, "p2-admin", "partner-other")

    env["ident"].register_entity("cust-1", EntityType.DIAGNOSTIC_BOOKING, "diag-1")
    t_clin = asyncio.run(
        env["t_svc"].create_ticket(
            cust1,
            TicketCreateRequest(
                customer_id="cust-1",
                category_id="cat_ev",
                domain_category=DomainCategory.DIAGNOSTICS,
                subject="Lab report discrepancy",
                description="Attaching blood panel PDF",
                source_channel=SourceChannel.FLUTTER_APP,
                priority=Priority.P1,
                severity=Severity.HIGH,
                idempotency_key="clin-t1",
                entity_links=(
                    TicketEntityLink(entity_type=EntityType.DIAGNOSTIC_BOOKING, entity_id="diag-1", partner_id="partner-1"),
                ),
            ),
        )
    )[0]

    client = _mk_client(
        env,
        {
            "tok-c1": cust1,
            "tok-c2": cust2,
            "tok-ag": agent1,
            "tok-comp": comp1,
            "tok-p1": part1,
            "tok-p2": part2,
        },
    )
    pdf_sha = hashlib.sha256(_PDF_BYTES).hexdigest()
    r_up = client.post(
        f"/api/v1/support/tickets/{t_clin.id}/attachments/upload-url",
        headers={"Authorization": "tok-c1"},
        json={
            "filename": "blood_panel.pdf",
            "mime_type": "application/pdf",
            "size_bytes": len(_PDF_BYTES),
            "sha256": pdf_sha,
            "visibility": "CLINICAL_RESTRICTED",
            "partner_id": "partner-1",
        },
    )
    assert r_up.status_code == 201
    clin_id = r_up.json()["attachment"]["id"]
    env["storage"].upload_bytes_simulated(r_up.json()["upload"]["object_key"], _PDF_BYTES)
    assert (
        client.post(
            f"/api/v1/support/tickets/{t_clin.id}/attachments/{clin_id}/confirm",
            headers={"Authorization": "tok-c1"},
        ).json()["scan_status"]
        == "CLEAN"
    )

    # Owning customer & COMPLIANCE_OFFICER can download; agent, partner-1, partner-2 denied 403; foreign customer 404
    assert client.get(f"/api/v1/support/tickets/{t_clin.id}/attachments/{clin_id}/download-url", headers={"Authorization": "tok-c1"}).status_code == 200
    assert client.get(f"/api/v1/support/tickets/{t_clin.id}/attachments/{clin_id}/download-url", headers={"Authorization": "tok-comp"}).status_code == 200
    assert client.get(f"/api/v1/support/tickets/{t_clin.id}/attachments/{clin_id}/download-url", headers={"Authorization": "tok-ag"}).status_code == 403
    assert client.get(f"/api/v1/support/tickets/{t_clin.id}/attachments/{clin_id}/download-url", headers={"Authorization": "tok-p1"}).status_code == 403
    assert client.get(f"/api/v1/support/tickets/{t_clin.id}/attachments/{clin_id}/download-url", headers={"Authorization": "tok-p2"}).status_code == 403
    assert client.get(f"/api/v1/support/tickets/{t_clin.id}/attachments/{clin_id}/download-url", headers={"Authorization": "tok-c2"}).status_code == 404

    # Foreign customer also rejected from confirm / upload
    assert (
        client.post(
            f"/api/v1/support/tickets/{t_clin.id}/attachments/upload-url",
            headers={"Authorization": "tok-c2"},
            json={"filename": "x.pdf", "mime_type": "application/pdf", "size_bytes": len(_PDF_BYTES), "sha256": pdf_sha},
        ).status_code
        == 404
    )

    # Partner uploads PARTNER_SHARED -> partner-1 can download; partner-2 cannot; partner cannot upload INTERNAL_ONLY
    assert (
        client.post(
            f"/api/v1/support/tickets/{t_clin.id}/attachments/upload-url",
            headers={"Authorization": "tok-p1"},
            json={
                "filename": "p_note.pdf",
                "mime_type": "application/pdf",
                "size_bytes": len(_PDF_BYTES),
                "sha256": pdf_sha,
                "visibility": "INTERNAL_ONLY",
                "partner_id": "partner-1",
            },
        ).status_code
        == 403
    )
    r_pup = client.post(
        f"/api/v1/support/tickets/{t_clin.id}/attachments/upload-url",
        headers={"Authorization": "tok-p1"},
        json={
            "filename": "dispatch_pod.pdf",
            "mime_type": "application/pdf",
            "size_bytes": len(_PDF_BYTES),
            "sha256": pdf_sha,
            "visibility": "PARTNER_SHARED",
            "partner_id": "partner-1",
        },
    )
    assert r_pup.status_code == 201
    p_att_id = r_pup.json()["attachment"]["id"]
    env["storage"].upload_bytes_simulated(r_pup.json()["upload"]["object_key"], _PDF_BYTES)
    assert (
        client.post(
            f"/api/v1/support/tickets/{t_clin.id}/attachments/{p_att_id}/confirm",
            headers={"Authorization": "tok-p1"},
        ).json()["scan_status"]
        == "CLEAN"
    )
    assert client.get(f"/api/v1/support/tickets/{t_clin.id}/attachments/{p_att_id}/download-url", headers={"Authorization": "tok-p1"}).status_code == 200
    assert client.get(f"/api/v1/support/tickets/{t_clin.id}/attachments/{p_att_id}/download-url", headers={"Authorization": "tok-p2"}).status_code == 403

    # Legal hold blocks deletion even by ops/compliance until released
    r_lh = client.post(
        f"/api/v1/support/admin/attachments/{clin_id}/legal-hold",
        headers={"Authorization": "tok-comp"},
        json={"legal_hold": True, "reason": "Active clinical compliance dispute"},
    )
    assert r_lh.status_code == 200 and r_lh.json()["legal_hold"] is True
    assert client.delete(f"/api/v1/support/admin/attachments/{clin_id}", headers={"Authorization": "tok-comp"}).status_code == 409


def test_pre_ticket_session_bound_evidence_staging_account_switch_and_p0_without_evidence(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Verify F06/C05 pre-ticket staged evidence promotion, account switch/session rejection, cleanup & evidence-less P0."""
    env = _setup(tmp_path, "p3b_stage.db")
    cust1_ep1 = _actor(SupportRole.CUSTOMER, "cust-1", session_epoch="ep-1")
    cust1_ep2 = _actor(SupportRole.CUSTOMER, "cust-1", session_epoch="ep-2")
    cust2 = _actor(SupportRole.CUSTOMER, "cust-2", session_epoch="ep-9")

    client = _mk_client(env, {"tok-c1-ep1": cust1_ep1, "tok-c1-ep2": cust1_ep2, "tok-c2": cust2})
    png_sha = hashlib.sha256(_PNG_BYTES).hexdigest()

    # 1. Stage attachment BEFORE ticket creation
    r_st = client.post(
        "/api/v1/support/customer/attachments/staging/upload-url",
        headers={"Authorization": "tok-c1-ep1"},
        json={
            "filename": "staged_photo.png",
            "mime_type": "image/png",
            "size_bytes": len(_PNG_BYTES),
            "sha256": png_sha,
        },
    )
    assert r_st.status_code == 201
    st_id = r_st.json()["staged"]["id"]
    env["storage"].upload_bytes_simulated(r_st.json()["upload"]["object_key"], _PNG_BYTES)
    assert (
        client.post(
            f"/api/v1/support/customer/attachments/staging/{st_id}/confirm",
            headers={"Authorization": "tok-c1-ep1"},
        ).json()["scan_status"]
        == "CLEAN"
    )

    # Cross-customer replay of staged_id is rejected
    assert (
        client.post(
            "/api/v1/support/customer/tickets",
            headers={"Authorization": "tok-c2"},
            json={
                "category_id": "cat_ev",
                "domain_category": "COMMERCE",
                "subject": "Steal staged",
                "description": "Trying someone else staged file",
                "source_channel": "FLUTTER_APP",
                "priority": "P2",
                "severity": "MEDIUM",
                "idempotency_key": "steal-st-1",
                "metadata": {"staged_attachment_ids": [st_id]},
            },
        ).status_code
        == 403
    )

    # Session switch (ep-1 -> ep-2) rejects stale staged attachment replay
    assert (
        client.post(
            "/api/v1/support/customer/tickets",
            headers={"Authorization": "tok-c1-ep2"},
            json={
                "category_id": "cat_ev",
                "domain_category": "COMMERCE",
                "subject": "Session epoch mismatch",
                "description": "Trying old session staged file",
                "source_channel": "FLUTTER_APP",
                "priority": "P2",
                "severity": "MEDIUM",
                "idempotency_key": "ep-mismatch-1",
                "metadata": {"staged_attachment_ids": [st_id]},
            },
        ).status_code
        == 403
    )

    # Same session creates ticket and promotes staged attachment cleanly
    r_tk = client.post(
        "/api/v1/support/customer/tickets",
        headers={"Authorization": "tok-c1-ep1"},
        json={
            "category_id": "cat_ev",
            "domain_category": "COMMERCE",
            "subject": "Broken supplement seal",
            "description": "Photo attached before creation",
            "source_channel": "FLUTTER_APP",
            "priority": "P2",
            "severity": "MEDIUM",
            "idempotency_key": "st-ok-1",
            "metadata": {"staged_attachment_ids": [st_id]},
        },
    )
    assert r_tk.status_code == 201
    tk_id = r_tk.json()["id"]
    atts = asyncio.run(env["p3b"].list_ticket_attachments(tk_id))
    assert len(atts) == 1 and atts[0].scan_status == ScanStatus.CLEAN

    # P0 Food Safety ticket succeeds with zero attachments!
    r_p0 = client.post(
        "/api/v1/support/customer/tickets",
        headers={"Authorization": "tok-c1-ep1"},
        json={
            "category_id": "cat_ev",
            "domain_category": "FOOD_SAFETY",
            "subject": "Suspected contamination",
            "description": "Adverse reaction without photo",
            "source_channel": "FLUTTER_APP",
            "priority": "P0",
            "severity": "CRITICAL",
            "idempotency_key": "p0-no-ev-1",
        },
    )
    assert r_p0.status_code == 201

    # Expired unpromoted staged upload + orphan quarantine cleanup
    r_exp = client.post(
        "/api/v1/support/customer/attachments/staging/upload-url",
        headers={"Authorization": "tok-c1-ep1"},
        json={"filename": "orphan.png", "mime_type": "image/png", "size_bytes": len(_PNG_BYTES), "sha256": png_sha},
    )
    exp_id = r_exp.json()["staged"]["id"]
    env["clock"].now = env["clock"].now + timedelta(hours=25)
    purged = asyncio.run(env["p3b"].purge_expired_orphans(now_utc=env["clock"].now.strftime("%Y-%m-%dT%H:%M:%SZ")))
    assert purged["staged_purged"] >= 1
    assert asyncio.run(env["p3b"].get_staged_attachment(exp_id)) is None

    # HT_ENV=production forbids test sandbox provider
    monkeypatch.setenv("HT_ENV", "production")
    with pytest.raises(ReferenceAdapterMisuseError):
        EvidenceService(env["p3b"], env["core"], env["storage"])
