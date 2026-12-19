"""Phase 6B regression and gate tests for RV-24, RV-25, RV-26."""
import asyncio
import hashlib
import httpcore
import httpx
import sys
import tempfile
import threading
import time
import unittest
from datetime import date
from pathlib import Path
from typing import List, Optional, Tuple

from commerce_integrations.document_loader import (
    DocumentLoadError,
    PrivateDocumentLoader,
    _PinnedPoolTransport,
    _is_public_ip,
)
from commerce_integrations.fulfilment import FulfilmentCoordinator, ShipmentPlan, require_success
from commerce_integrations.reference_store import PersistentShipmentRepository
from commerce_integrations.shiprocket import (
    Address,
    ForwardOrder,
    Line,
    Parcel,
    ReconciliationRequired,
    Scope,
    ShiprocketClient,
    ShiprocketError,
)

_HERE = Path(__file__).resolve()
_PKG_ROOT = _HERE.parents[2]
_SHOPIFY_ROOT = next(
    (p / sub for p in _HERE.parents for sub in ("shopify", "reference_checkout/shopify") if (p / sub / "connector").is_dir()),
    _PKG_ROOT / "shopify",
)
if str(_SHOPIFY_ROOT) not in sys.path:
    sys.path.insert(0, str(_SHOPIFY_ROOT))
from connector.operations import OperationLedger  # noqa: E402


def _public_dns(_host: str, port: int) -> list:
    return [(2, 1, 6, "", ("93.184.216.34", port))]


class FakeAsyncNetworkStream(httpcore.AsyncNetworkStream):
    """Synthetic async TCP/TLS byte stream delivering raw HTTP/1.1 bytes to httpcore."""

    def __init__(
        self,
        chunks: List[bytes],
        *,
        chunk_delay: float = 0.0,
        fail_after_first: Optional[Exception] = None,
        pause_event: Optional[asyncio.Event] = None,
    ):
        self._chunks = list(chunks)
        self._chunk_delay = chunk_delay
        self._fail_after_first = fail_after_first
        self._pause_event = pause_event
        self._index = 0
        self.written: List[bytes] = []
        self.aclose_called = False
        self.read_timeouts: List[Optional[float]] = []

    async def read(self, max_bytes: int, timeout: Optional[float] = None) -> bytes:
        self.read_timeouts.append(timeout)
        if self._pause_event is not None and self._index > 0:
            await self._pause_event.wait()
        if self._index >= len(self._chunks):
            return b""
        if self._index > 0 and self._fail_after_first is not None:
            raise self._fail_after_first
        if self._chunk_delay > 0 and self._index > 0:
            await asyncio.sleep(self._chunk_delay)
        data = self._chunks[self._index]
        self._index += 1
        return data[:max_bytes] if len(data) > max_bytes else data

    async def write(self, buffer: bytes, timeout: Optional[float] = None) -> None:
        self.written.append(bytes(buffer))

    async def aclose(self) -> None:
        self.aclose_called = True

    async def start_tls(
        self,
        ssl_context,
        server_hostname: Optional[str] = None,
        timeout: Optional[float] = None,
    ) -> httpcore.AsyncNetworkStream:
        return self

    def get_extra_info(self, info: str):
        return None


class FakeAsyncNetworkBackend(httpcore.AsyncNetworkBackend):
    """Synthetic httpcore network backend recording pinned TCP dials and TLS SNI."""

    def __init__(self, stream_factory):
        self._stream_factory = stream_factory
        self.connect_calls: List[Tuple[str, int, Optional[float]]] = []
        self.tls_calls: List[Tuple[Optional[str], Optional[float]]] = []
        self.streams: List[FakeAsyncNetworkStream] = []

    async def connect_tcp(
        self,
        host: str,
        port: int,
        timeout: Optional[float] = None,
        local_address: Optional[str] = None,
        socket_options: Optional[object] = None,
    ) -> httpcore.AsyncNetworkStream:
        self.connect_calls.append((host, port, timeout))
        stream = self._stream_factory()
        outer = self

        orig_start_tls = stream.start_tls

        async def tracked_start_tls(ssl_context, server_hostname=None, timeout=None):
            outer.tls_calls.append((server_hostname, timeout))
            return await orig_start_tls(ssl_context, server_hostname=server_hostname, timeout=timeout)

        stream.start_tls = tracked_start_tls  # type: ignore[method-assign]
        self.streams.append(stream)
        return stream

    async def sleep(self, seconds: float) -> None:
        await asyncio.sleep(seconds)


def _http_pdf_chunks(pdf_bytes: bytes, content_type: str = "application/pdf; charset=binary") -> List[bytes]:
    headers = (
        f"HTTP/1.1 200 OK\r\n"
        f"Content-Type: {content_type}\r\n"
        f"Content-Length: {len(pdf_bytes)}\r\n"
        f"Connection: close\r\n\r\n"
    ).encode("ascii")
    mid = max(1, len(pdf_bytes) // 2)
    return [headers + pdf_bytes[:mid], pdf_bytes[mid:]]


class Phase6BDocumentLoaderTests(unittest.IsolatedAsyncioTestCase):
    async def test_rv24_pinned_transport_downloads_valid_pdf_and_verifies_tls_ip_and_digest(self):
        pdf_bytes = b"%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF\n"
        backend = FakeAsyncNetworkBackend(lambda: FakeAsyncNetworkStream(_http_pdf_chunks(pdf_bytes)))
        loader = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=_public_dns,
            network_backend=backend,
            total_timeout_seconds=5.0,
        )

        doc = await loader.fetch_pdf("https://cdn.example.invalid/labels/pkg-1.pdf?X-Amz-Signature=SECRET_TOKEN")
        self.assertEqual(doc.content, pdf_bytes)
        self.assertEqual(doc.sha256, hashlib.sha256(pdf_bytes).hexdigest())
        self.assertEqual(doc.size_bytes, len(pdf_bytes))
        self.assertEqual(doc.content_type, "application/pdf")

        # IP pinning and TLS SNI verification preserved
        self.assertEqual(len(backend.connect_calls), 1)
        self.assertEqual(backend.connect_calls[0][:2], ("93.184.216.34", 443))
        self.assertEqual(backend.tls_calls[0][0], "cdn.example.invalid")
        self.assertTrue(backend.streams[0].aclose_called)

    async def test_rv24_pinned_transport_rejects_bad_responses_stream_errors_and_redacts_url(self):
        # 1. Stream exception mid-body
        pdf_bytes = b"%PDF-1.4\n" + b"A" * 64
        err_backend = FakeAsyncNetworkBackend(
            lambda: FakeAsyncNetworkStream(
                _http_pdf_chunks(pdf_bytes),
                fail_after_first=OSError("reset by peer"),
            )
        )
        loader_err = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=_public_dns,
            network_backend=err_backend,
        )
        with self.assertRaises(DocumentLoadError) as ctx:
            await loader_err.fetch_pdf("https://cdn.example.invalid/label.pdf?token=TOP_SECRET")
        self.assertNotIn("TOP_SECRET", str(ctx.exception))
        self.assertNotIn("cdn.example.invalid/label.pdf", str(ctx.exception))
        self.assertTrue(err_backend.streams[0].aclose_called)

        # 2. HTTP 302 redirect rejected & stream closed
        redir_resp = b"HTTP/1.1 302 Found\r\nLocation: https://169.254.169.254/\r\nContent-Length: 0\r\n\r\n"
        redir_backend = FakeAsyncNetworkBackend(lambda: FakeAsyncNetworkStream([redir_resp]))
        loader_redir = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=_public_dns,
            network_backend=redir_backend,
        )
        with self.assertRaises(DocumentLoadError) as ctx2:
            await loader_redir.fetch_pdf("https://cdn.example.invalid/label.pdf?sig=SECRET2")
        self.assertNotIn("SECRET2", str(ctx2.exception))
        self.assertTrue(redir_backend.streams[0].aclose_called)

        # 3. Non-PDF Content-Type rejected via pinned transport
        html_backend = FakeAsyncNetworkBackend(
            lambda: FakeAsyncNetworkStream(_http_pdf_chunks(b"%PDF-1.4\nfake", content_type="text/html"))
        )
        loader_html = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=_public_dns,
            network_backend=html_backend,
        )
        with self.assertRaises(DocumentLoadError):
            await loader_html.fetch_pdf("https://cdn.example.invalid/label.pdf")
        self.assertTrue(html_backend.streams[0].aclose_called)

        # 4. Wrong magic header rejected
        bad_magic_backend = FakeAsyncNetworkBackend(
            lambda: FakeAsyncNetworkStream(_http_pdf_chunks(b"NOT_A_PDF_CONTENT_12345"))
        )
        loader_magic = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=_public_dns,
            network_backend=bad_magic_backend,
        )
        with self.assertRaises(DocumentLoadError):
            await loader_magic.fetch_pdf("https://cdn.example.invalid/label.pdf")
        self.assertTrue(bad_magic_backend.streams[0].aclose_called)

        # 5. Exceeds max_bytes even without Content-Length header
        chunked_hdr = b"HTTP/1.1 200 OK\r\nContent-Type: application/pdf\r\nTransfer-Encoding: chunked\r\n\r\n"
        oversize = b"%PDF-1.4\n" + b"X" * 100
        chunked_body = f"{len(oversize):x}\r\n".encode("ascii") + oversize + b"\r\n0\r\n\r\n"
        big_backend = FakeAsyncNetworkBackend(lambda: FakeAsyncNetworkStream([chunked_hdr + chunked_body]))
        loader_big = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=_public_dns,
            network_backend=big_backend,
            max_bytes=32,
        )
        with self.assertRaises(DocumentLoadError):
            await loader_big.fetch_pdf("https://cdn.example.invalid/label.pdf")
        self.assertTrue(big_backend.streams[0].aclose_called)

    async def test_rv24_pinned_transport_cancellation_closes_stream(self):
        pause_event = asyncio.Event()
        pdf_bytes = b"%PDF-1.4\n" + b"A" * 64
        backend = FakeAsyncNetworkBackend(
            lambda: FakeAsyncNetworkStream(_http_pdf_chunks(pdf_bytes), pause_event=pause_event)
        )
        loader = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=_public_dns,
            network_backend=backend,
            total_timeout_seconds=5.0,
        )
        task = asyncio.create_task(loader.fetch_pdf("https://cdn.example.invalid/label.pdf"))
        await asyncio.sleep(0.02)
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task
        self.assertTrue(backend.streams[0].aclose_called)

    async def test_rv25_slow_dns_fails_within_total_deadline_without_blocking_loop(self):
        def slow_dns(host: str, port: int):
            time.sleep(0.18)
            return [(2, 1, 6, "", ("93.184.216.34", port))]

        pdf_bytes = b"%PDF-1.4\n%%EOF\n"
        backend = FakeAsyncNetworkBackend(lambda: FakeAsyncNetworkStream(_http_pdf_chunks(pdf_bytes)))
        loader = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=slow_dns,
            network_backend=backend,
            total_timeout_seconds=0.05,
        )

        heartbeats = 0
        stop = False

        async def ticker():
            nonlocal heartbeats
            while not stop:
                heartbeats += 1
                await asyncio.sleep(0.005)

        tick_task = asyncio.create_task(ticker())
        start = time.monotonic()
        try:
            with self.assertRaises(DocumentLoadError):
                await loader.fetch_pdf("https://cdn.example.invalid/label.pdf")
        finally:
            elapsed = time.monotonic() - start
            stop = True
            await tick_task

        self.assertLess(elapsed, 0.13, f"DNS bypassed deadline: elapsed={elapsed:.3f}s")
        self.assertGreaterEqual(heartbeats, 3, "Event loop was blocked by synchronous DNS")
        self.assertEqual(backend.connect_calls, [])

    async def test_rv25_stalled_dns_aborts_promptly_and_remaining_budget_bounds_stream(self):
        release = threading.Event()
        self.addCleanup(release.set)

        def stalled_dns(host: str, port: int):
            release.wait(timeout=2.0)
            return [(2, 1, 6, "", ("93.184.216.34", port))]

        loader_stall = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=stalled_dns,
            total_timeout_seconds=0.04,
        )
        t0 = time.monotonic()
        with self.assertRaises(DocumentLoadError):
            await loader_stall.fetch_pdf("https://cdn.example.invalid/label.pdf")
        self.assertLess(time.monotonic() - t0, 0.12)

        # Remaining budget test: DNS consumes ~0.04s of 0.09s budget; slow stream hits remaining deadline
        def modest_dns(host: str, port: int):
            time.sleep(0.04)
            return [(2, 1, 6, "", ("93.184.216.34", port))]

        pdf_bytes = b"%PDF-1.4\n" + b"A" * 64
        slow_stream_backend = FakeAsyncNetworkBackend(
            lambda: FakeAsyncNetworkStream(_http_pdf_chunks(pdf_bytes), chunk_delay=0.12)
        )
        loader_budget = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=modest_dns,
            network_backend=slow_stream_backend,
            total_timeout_seconds=0.09,
        )
        t1 = time.monotonic()
        with self.assertRaises(DocumentLoadError):
            await loader_budget.fetch_pdf("https://cdn.example.invalid/label.pdf")
        total_elapsed = time.monotonic() - t1
        self.assertLess(total_elapsed, 0.15)
        self.assertTrue(slow_stream_backend.streams[0].aclose_called)
        # Verify remaining budget (< total_timeout_seconds) was passed to connect_tcp
        self.assertIsNotNone(slow_stream_backend.connect_calls[0][2])
        self.assertLess(slow_stream_backend.connect_calls[0][2], 0.07)

    async def test_rv25_cancellation_during_dns(self):
        release = threading.Event()
        self.addCleanup(release.set)

        def stalled_dns(host: str, port: int):
            release.wait(timeout=2.0)
            return [(2, 1, 6, "", ("93.184.216.34", port))]

        loader = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=stalled_dns,
            total_timeout_seconds=5.0,
        )
        task = asyncio.create_task(loader.fetch_pdf("https://cdn.example.invalid/label.pdf"))
        await asyncio.sleep(0.02)
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task

    async def test_rv26_consistent_fail_closed_ipv4_mapped_ipv6_policy(self):
        blocked_addrs = (
            "::ffff:93.184.216.34",   # IPv4-mapped public IPv4 -> blocked under consistent fail-closed policy
            "::ffff:127.0.0.1",       # IPv4-mapped loopback
            "::ffff:10.0.0.1",        # IPv4-mapped RFC1918
            "::ffff:172.16.0.1",      # IPv4-mapped RFC1918
            "::ffff:192.168.1.1",     # IPv4-mapped RFC1918
            "::ffff:100.64.0.1",      # IPv4-mapped CGNAT
            "::ffff:169.254.169.254", # IPv4-mapped IMDS
            "::ffff:192.0.2.1",       # IPv4-mapped TEST-NET-1
            "::ffff:0.0.0.0",         # IPv4-mapped unspecified
            "::ffff:224.0.0.1",       # IPv4-mapped multicast
            "fe80::1%eth0",           # Zone-scoped IPv6
        )
        for addr in blocked_addrs:
            self.assertFalse(_is_public_ip(addr), f"Expected blocked IP: {addr}")

        for allowed_addr in ("93.184.216.34", "2606:4700:4700::1111"):
            self.assertTrue(_is_public_ip(allowed_addr), f"Expected allowed IP: {allowed_addr}")

        def mapped_dns(host: str, port: int):
            return [(10, 1, 6, "", ("::ffff:93.184.216.34", port, 0, 0))]

        loader = PrivateDocumentLoader(
            frozenset({"cdn.example.invalid"}),
            resolver=mapped_dns,
        )
        with self.assertRaises(DocumentLoadError):
            await loader.fetch_pdf("https://cdn.example.invalid/label.pdf")

        # Literal IPv4-mapped IPv6 host also rejected
        loader_literal = PrivateDocumentLoader(frozenset({"::ffff:93.184.216.34"}))
        with self.assertRaises(DocumentLoadError):
            await loader_literal.fetch_pdf("https://[::ffff:93.184.216.34]/label.pdf")

    async def test_gate_failed_pdf_blocks_label_readiness_pickup_and_manifest(self):
        pdf_bytes = b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\n%%EOF\n"
        called_paths: List[str] = []

        def handle_sr(req: httpx.Request) -> httpx.Response:
            p = req.url.path
            called_paths.append(p)
            if p.endswith("/auth/login"):
                return httpx.Response(200, json={"token": "t"})
            if p.endswith("/courier/serviceability/"):
                return httpx.Response(200, json={"data": {"available_courier_companies": [{"courier_company_id": 10}]}})
            if p.endswith("/orders/create/adhoc"):
                return httpx.Response(200, json={"order_id": 1001, "shipment_id": 2001})
            if p.endswith("/courier/assign/awb"):
                return httpx.Response(200, json={"awb_assign_status": 1, "response": {"data": {"shipment_id": 2001, "awb_code": "AWB-6B-1"}}})
            if p.endswith("/shipments/2001"):
                return httpx.Response(
                    200,
                    json={
                        "data": {
                            "id": 2001,
                            "order_id": 1001,
                            "awb": "AWB-6B-1",
                            "sr_courier_id": 10,
                            "label_url": "https://cdn.example.invalid/labels/2001.pdf",
                        }
                    },
                )
            if p.endswith("/courier/generate/label"):
                return httpx.Response(200, json={"label_created": 1, "label_url": "https://cdn.example.invalid/labels/2001.pdf"})
            if p.endswith("/courier/generate/pickup"):
                return httpx.Response(200, json={"pickup_status": 1})
            if p.endswith("/manifests/generate"):
                return httpx.Response(200, json={"status": 1, "manifest_url": "https://cdn.example.invalid/manifests/2001.pdf"})
            raise AssertionError(p)

        addr = Address("Buyer", "Road 1", "Mumbai", "Maharashtra", "400001", "9000000000", "buyer@example.invalid")
        order = ForwardOrder(
            date(2026, 12, 19), addr, addr, (Line("SKU1", "Item", 1, 10000),),
            Parcel(100, 100, 50, 500), 0, 0, "Prepaid", True, 1,
        )

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            # Case A: PDF retrieval fails (corrupt stream) -> label_ready stays False, pickup & manifest blocked
            repo_fail = PersistentShipmentRepository(tmp_path / "fail.db")
            client_fail = ShiprocketClient(
                "ACC", lambda: ("u@example.invalid", "p"), OperationLedger(tmp_path / "ops_fail.db"),
                lambda s, a, p: s.partner_id == "P1", allow_mutations=True,
                transport=httpx.MockTransport(handle_sr),
            )
            bad_backend = FakeAsyncNetworkBackend(
                lambda: FakeAsyncNetworkStream(_http_pdf_chunks(b"<html>bad</html>", content_type="text/html"))
            )
            bad_loader = PrivateDocumentLoader(frozenset({"cdn.example.invalid"}), resolver=_public_dns, network_backend=bad_backend)
            async def _load_bad(_s, url):
                return (await bad_loader.fetch_pdf(url)).content

            coord_fail = FulfilmentCoordinator(client_fail, repo_fail, _load_bad)
            scope_fail = Scope("P1", "ACC", "WH1", "PKG-FAIL", "WH1-MUM", "400001", 1)
            plan_fail = ShipmentPlan(scope_fail, order, ("I1",), 10, True, "CODE", "Courier")
            try:
                with self.assertRaises(DocumentLoadError):
                    await coord_fail.prepare_label(plan_fail)
                pkg_state = await repo_fail.confirmed_package(scope_fail)
                self.assertIsNotNone(pkg_state)
                self.assertFalse(pkg_state["label_ready"])
                with repo_fail._db() as c:
                    c.execute("UPDATE package_plans SET pickup_approved=1 WHERE package_id='PKG-FAIL'")
                with self.assertRaises(ReconciliationRequired):
                    await coord_fail.schedule_pickup(plan_fail)
                self.assertFalse(any(p.endswith("/courier/generate/pickup") or p.endswith("/manifests/generate") for p in called_paths))
            finally:
                await client_fail.close()

            # Case B: Valid PDF downloaded through _PinnedPoolTransport -> label_ready=True, pickup + manifest succeed
            called_paths.clear()
            repo_ok = PersistentShipmentRepository(tmp_path / "ok.db")
            client_ok = ShiprocketClient(
                "ACC", lambda: ("u@example.invalid", "p"), OperationLedger(tmp_path / "ops_ok.db"),
                lambda s, a, p: s.partner_id == "P1", allow_mutations=True,
                transport=httpx.MockTransport(handle_sr),
            )
            ok_backend = FakeAsyncNetworkBackend(lambda: FakeAsyncNetworkStream(_http_pdf_chunks(pdf_bytes)))
            ok_loader = PrivateDocumentLoader(frozenset({"cdn.example.invalid"}), resolver=_public_dns, network_backend=ok_backend)
            async def _load_ok(_s, url):
                return (await ok_loader.fetch_pdf(url)).content

            coord_ok = FulfilmentCoordinator(client_ok, repo_ok, _load_ok)
            scope_ok = Scope("P1", "ACC", "WH1", "PKG-OK", "WH1-MUM", "400001", 1)
            plan_ok = ShipmentPlan(scope_ok, order, ("I2",), 10, True, "CODE", "Courier")
            try:
                lbl_res = await coord_ok.prepare_label(plan_ok)
                self.assertEqual(lbl_res["status"], "LABEL_READY")
                pkg_ok = await repo_ok.confirmed_package(scope_ok)
                self.assertTrue(pkg_ok["label_ready"])
                self.assertEqual(pkg_ok["label_sha256"], hashlib.sha256(pdf_bytes).hexdigest())
                with repo_ok._db() as c:
                    c.execute("UPDATE package_plans SET pickup_approved=1 WHERE package_id='PKG-OK'")
                pk_res = await coord_ok.schedule_pickup(plan_ok)
                self.assertEqual(pk_res["status"], "PICKUP_REQUESTED_MANIFEST_READY")
                self.assertTrue(any(p.endswith("/courier/generate/pickup") for p in called_paths))
                self.assertTrue(any(p.endswith("/manifests/generate") for p in called_paths))
            finally:
                await client_ok.close()

    async def test_gate_uncertain_provider_response_blocks_duplicate_retry(self):
        create_calls = 0

        def timeout_create(req: httpx.Request) -> httpx.Response:
            nonlocal create_calls
            if req.url.path.endswith("/auth/login"):
                return httpx.Response(200, json={"token": "t"})
            if req.url.path.endswith("/orders/create/adhoc"):
                create_calls += 1
                raise httpx.ReadTimeout("upstream timeout after POST")
            raise AssertionError(req.url.path)

        addr = Address("Buyer", "Road 1", "Mumbai", "Maharashtra", "400001", "9000000000", "buyer@example.invalid")
        order = ForwardOrder(
            date(2026, 12, 19), addr, addr, (Line("SKU1", "Item", 1, 10000),),
            Parcel(100, 100, 50, 500), 0, 0, "Prepaid", True, 1,
        )
        scope = Scope("P1", "ACC", "WH1", "PKG-RETRY", "WH1-MUM", "400001", 1)

        with tempfile.TemporaryDirectory() as tmp:
            client = ShiprocketClient(
                "ACC", lambda: ("u@example.invalid", "p"), OperationLedger(Path(tmp) / "ops.db"),
                lambda s, a, p: s.partner_id == "P1", allow_mutations=True,
                transport=httpx.MockTransport(timeout_create),
            )
            try:
                with self.assertRaises(ShiprocketError):
                    await client.create_forward(scope, order)
                second = await client.create_forward(scope, order)
                self.assertEqual(second.status, "UNCERTAIN")
                self.assertTrue(second.replayed)
                with self.assertRaises(ReconciliationRequired):
                    require_success(second)
                self.assertEqual(create_calls, 1, "Uncertain write must never replay POST automatically")
            finally:
                await client.close()


if __name__ == "__main__":
    unittest.main()
