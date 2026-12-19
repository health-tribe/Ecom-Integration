"""SSRF-hardened private shipping document loader (labels, manifests, invoices).

Enforces:
- HTTPS scheme only (no embedded credentials, port 443 only)
- Approved provider host allowlist
- DNS resolution IP validation blocking ALL IPv4-mapped IPv6 addresses (::ffff:0:0/96),
  non-global, CGNAT (100.64.0.0/10), private, loopback, link-local, multicast,
  reserved, documentation, and zone-scoped addresses
- Non-blocking DNS resolution included inside the end-to-end download deadline,
  with remaining timeout budget propagated to TCP connect, TLS, and streaming
- Connection-layer IP pinning via HTTPX AsyncByteStream adapter (or enforced HTTPS
  egress proxy with TLS verification) so DNS cannot rebind between check and connect
- Redirect rejection (3xx blocked), environment proxies disabled (trust_env=False)
- Bounded raw & decoded streaming read (<= 5 MiB)
- Strict PDF Content-Type policy, %PDF- magic header verification & SHA-256 digest
- Never logs or exposes raw provider URLs, query tokens, or document contents
"""
import asyncio
import hashlib
import ipaddress
import socket
import ssl
import time
from dataclasses import dataclass
from typing import AsyncIterator, Callable, FrozenSet, Optional, Tuple
from urllib.parse import urlsplit

import httpcore
import httpx


MAX_DOCUMENT_BYTES = 5 * 1024 * 1024
DEFAULT_TOTAL_TIMEOUT_SECONDS = 15.0
ALLOWED_PDF_CONTENT_TYPES = frozenset({"application/pdf"})

_NON_GLOBAL_V4_NETS = (
    ipaddress.ip_network("0.0.0.0/8"),
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("100.64.0.0/10"),   # RFC 6598 Shared / CGNAT
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("169.254.0.0/16"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.0.0.0/24"),
    ipaddress.ip_network("192.0.2.0/24"),    # TEST-NET-1
    ipaddress.ip_network("192.168.0.0/16"),
    ipaddress.ip_network("198.18.0.0/15"),   # Benchmarking
    ipaddress.ip_network("198.51.100.0/24"), # TEST-NET-2
    ipaddress.ip_network("203.0.113.0/24"),  # TEST-NET-3
    ipaddress.ip_network("224.0.0.0/4"),
    ipaddress.ip_network("240.0.0.0/4"),
)
_NON_GLOBAL_V6_NETS = (
    ipaddress.ip_network("::/128"),
    ipaddress.ip_network("::1/128"),
    ipaddress.ip_network("::ffff:0:0/96"),   # IPv4-mapped IPv6 blocked fail-closed (RV-26)
    ipaddress.ip_network("100::/64"),
    ipaddress.ip_network("2001::/23"),
    ipaddress.ip_network("2001:db8::/32"),   # Documentation
    ipaddress.ip_network("fc00::/7"),
    ipaddress.ip_network("fe80::/10"),
    ipaddress.ip_network("ff00::/8"),
)


class DocumentLoadError(ValueError):
    pass


def _is_public_ip(raw_ip: str) -> bool:
    """Validate that raw_ip is a direct global unicast IPv4 or IPv6 address.

    Fail-closed policy (RV-26): ALL IPv4-mapped IPv6 addresses (::ffff:0:0/96),
    zone-scoped literals, CGNAT, private, loopback, link-local, multicast,
    reserved, and documentation ranges are rejected.
    """
    if not isinstance(raw_ip, str) or not raw_ip or "%" in raw_ip:
        return False
    try:
        addr = ipaddress.ip_address(raw_ip)
    except ValueError:
        return False
    if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
        return False
    if (
        not addr.is_global
        or addr.is_private
        or addr.is_loopback
        or addr.is_link_local
        or addr.is_multicast
        or addr.is_reserved
        or addr.is_unspecified
    ):
        return False
    if isinstance(addr, ipaddress.IPv4Address):
        return not any(addr in net for net in _NON_GLOBAL_V4_NETS)
    return not any(addr in net for net in _NON_GLOBAL_V6_NETS)


def _validate_url_and_host(url: str, allowed_hosts: FrozenSet[str]) -> Tuple[str, str, int]:
    if (
        not isinstance(url, str)
        or not url
        or len(url) > 2048
        or any(ord(c) <= 32 for c in url)
        or "\\" in url
    ):
        raise DocumentLoadError("Invalid document URL")
    try:
        parsed = urlsplit(url)
        scheme = parsed.scheme.lower()
        netloc = parsed.netloc
        username = parsed.username
        password = parsed.password
        raw_host = parsed.hostname
        explicit_port = parsed.port
    except ValueError:
        raise DocumentLoadError("Invalid document URL") from None
    if scheme != "https" or not netloc or not raw_host:
        raise DocumentLoadError("Document URL must use HTTPS")
    if "@" in netloc or username is not None or password is not None:
        raise DocumentLoadError("Embedded credentials in URL are forbidden")
    authority_host_part = netloc
    if authority_host_part.startswith("["):
        end_bracket = authority_host_part.find("]")
        if end_bracket <= 1:
            raise DocumentLoadError("Invalid document URL")
        after_bracket = authority_host_part[end_bracket + 1:]
        if after_bracket.startswith(":") and len(after_bracket) == 1:
            raise DocumentLoadError("Invalid document URL port")
    elif authority_host_part.endswith(":"):
        raise DocumentLoadError("Invalid document URL port")
    host = raw_host.lower().rstrip(".")
    normalized_allowlist = {h.strip().lower().lstrip(".") for h in allowed_hosts if isinstance(h, str) and h.strip() and h.strip() != "."}
    if not host or not normalized_allowlist or not any(
        host == h or host.endswith("." + h) for h in normalized_allowlist
    ):
        raise DocumentLoadError("Document host not in approved provider allowlist")
    if explicit_port is not None:
        if explicit_port != 443:
            raise DocumentLoadError("Only port 443 allowed for private documents")
        port = explicit_port
    else:
        port = 443
    return url, host, port


def _filter_resolved_ips(infos: list) -> Tuple[str, ...]:
    if not infos:
        raise DocumentLoadError("No DNS records for document host")
    pinned: list[str] = []
    for info in infos:
        ip_str = info[4][0]
        if not _is_public_ip(ip_str):
            raise DocumentLoadError("Blocked non-global IP address (SSRF guard)")
        if ip_str not in pinned:
            pinned.append(ip_str)
    if not pinned:
        raise DocumentLoadError("No valid public IP resolved for document host")
    return tuple(pinned)


def resolve_and_pin_document_origin(
    url: str,
    allowed_hosts: FrozenSet[str],
    *,
    resolver: Optional[Callable[[str, int], list]] = None,
) -> Tuple[str, str, int, Tuple[str, ...]]:
    safe_url, host, port = _validate_url_and_host(url, allowed_hosts)
    lookup = resolver or (lambda h, p: socket.getaddrinfo(h, p, type=socket.SOCK_STREAM))
    try:
        infos = lookup(host, port)
    except OSError:
        raise DocumentLoadError("Unable to resolve approved document host") from None
    return safe_url, host, port, _filter_resolved_ips(infos)


async def _resolve_and_pin_async(
    url: str,
    allowed_hosts: FrozenSet[str],
    *,
    resolver: Optional[Callable[[str, int], list]] = None,
    timeout_seconds: float,
) -> Tuple[str, str, int, Tuple[str, ...]]:
    safe_url, host, port = _validate_url_and_host(url, allowed_hosts)
    if timeout_seconds <= 0:
        raise DocumentLoadError("Document download exceeded total deadline")
    lookup = resolver or (lambda h, p: socket.getaddrinfo(h, p, type=socket.SOCK_STREAM))
    dns_task = asyncio.create_task(asyncio.to_thread(lookup, host, port))
    try:
        done, _ = await asyncio.wait({dns_task}, timeout=timeout_seconds)
    except asyncio.CancelledError:
        dns_task.cancel()
        raise
    if dns_task not in done:
        dns_task.cancel()
        raise DocumentLoadError("Document DNS resolution exceeded total deadline")
    try:
        infos = dns_task.result()
    except OSError:
        raise DocumentLoadError("Unable to resolve approved document host") from None
    except DocumentLoadError:
        raise
    except Exception:
        raise DocumentLoadError("Document DNS resolution failed") from None
    return safe_url, host, port, _filter_resolved_ips(infos)


def validate_document_origin(
    url: str,
    allowed_hosts: FrozenSet[str],
    *,
    resolver: Optional[Callable[[str, int], list]] = None,
) -> str:
    safe_url, _, _, _ = resolve_and_pin_document_origin(url, allowed_hosts, resolver=resolver)
    return safe_url


class _PinnedResponseStream(httpx.AsyncByteStream):
    """HTTPX AsyncByteStream adapter wrapping an httpcore response stream (RV-24)."""

    def __init__(self, httpcore_stream: object):
        self._stream = httpcore_stream

    async def __aiter__(self) -> AsyncIterator[bytes]:
        try:
            async for chunk in self._stream:  # type: ignore[attr-defined]
                yield chunk
        except (DocumentLoadError, httpx.HTTPError, asyncio.CancelledError):
            raise
        except (
            httpcore.NetworkError,
            httpcore.ProtocolError,
            httpcore.TimeoutException,
            httpcore.ProxyError,
        ):
            raise DocumentLoadError("Upstream pinned stream failed") from None
        except Exception:
            raise DocumentLoadError("Unexpected pinned stream error") from None

    async def aclose(self) -> None:
        close_fn = getattr(self._stream, "aclose", None)
        if callable(close_fn):
            await close_fn()


class _PinnedIPNetworkBackend(httpcore.AsyncNetworkBackend):
    """Connection-layer IP pinning backend preventing DNS rebinding between check and connect."""

    def __init__(
        self,
        expected_host: str,
        expected_port: int,
        pinned_ips: Tuple[str, ...],
        inner: Optional[httpcore.AsyncNetworkBackend] = None,
    ):
        if not pinned_ips or any(not _is_public_ip(ip) for ip in pinned_ips):
            raise DocumentLoadError("Pinned IP validation failed")
        self.expected_host = expected_host.lower().rstrip(".")
        self.expected_port = expected_port
        self.pinned_ips = pinned_ips
        self.inner = inner or httpcore.AnyIOBackend()

    async def connect_tcp(
        self,
        host: str,
        port: int,
        timeout: Optional[float] = None,
        local_address: Optional[str] = None,
        socket_options: Optional[object] = None,
    ) -> httpcore.AsyncNetworkStream:
        norm = host.lower().rstrip(".")
        if norm != self.expected_host or port != self.expected_port:
            raise DocumentLoadError("Connection target mismatch against pinned origin")
        last_err: Optional[Exception] = None
        for pinned_ip in self.pinned_ips:
            if not _is_public_ip(pinned_ip):
                raise DocumentLoadError("Blocked non-global pinned IP address")
            try:
                return await self.inner.connect_tcp(
                    pinned_ip,
                    port,
                    timeout=timeout,
                    local_address=local_address,
                    socket_options=socket_options,
                )
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                last_err = exc
        raise DocumentLoadError("Pinned upstream TCP connection failed") from None

    async def sleep(self, seconds: float) -> None:
        await self.inner.sleep(seconds)


class _PinnedPoolTransport(httpx.AsyncBaseTransport):
    """HTTPX AsyncBaseTransport backed by httpcore.AsyncConnectionPool with pinned IPs."""

    def __init__(
        self,
        expected_host: str,
        expected_port: int,
        pinned_ips: Tuple[str, ...],
        *,
        inner_backend: Optional[httpcore.AsyncNetworkBackend] = None,
        ssl_context: Optional[ssl.SSLContext] = None,
    ):
        self._pinned_backend = _PinnedIPNetworkBackend(
            expected_host, expected_port, pinned_ips, inner=inner_backend
        )
        self._pool = httpcore.AsyncConnectionPool(
            ssl_context=ssl_context or ssl.create_default_context(),
            max_connections=2,
            max_keepalive_connections=0,
            http1=True,
            http2=False,
            retries=0,
            network_backend=self._pinned_backend,
        )

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        req_host = (request.url.host or "").lower().rstrip(".")
        req_port = request.url.port or 443
        if (
            request.url.scheme.lower() != "https"
            or req_host != self._pinned_backend.expected_host
            or req_port != self._pinned_backend.expected_port
        ):
            raise DocumentLoadError("Pinned transport rejected unexpected request origin")
        core_req = httpcore.Request(
            method=request.method,
            url=httpcore.URL(
                scheme=request.url.raw_scheme,
                host=request.url.raw_host,
                port=request.url.port,
                target=request.url.raw_path,
            ),
            headers=request.headers.raw,
            content=request.stream,
            extensions=request.extensions,
        )
        try:
            core_resp = await self._pool.handle_async_request(core_req)
        except (DocumentLoadError, asyncio.CancelledError):
            raise
        except (
            httpcore.NetworkError,
            httpcore.ProtocolError,
            httpcore.TimeoutException,
            httpcore.ProxyError,
        ):
            raise DocumentLoadError("Pinned upstream HTTP request failed") from None
        except Exception:
            raise DocumentLoadError("Pinned transport error") from None
        return httpx.Response(
            status_code=core_resp.status,
            headers=core_resp.headers,
            stream=_PinnedResponseStream(core_resp.stream),
            extensions=core_resp.extensions,
        )

    async def aclose(self) -> None:
        await self._pool.aclose()


@dataclass(frozen=True)
class LoadedDocument:
    content: bytes
    sha256: str
    size_bytes: int
    content_type: str


class PrivateDocumentLoader:
    def __init__(
        self,
        allowed_hosts: FrozenSet[str],
        *,
        transport: Optional[httpx.AsyncBaseTransport] = None,
        resolver: Optional[Callable[[str, int], list]] = None,
        network_backend: Optional[httpcore.AsyncNetworkBackend] = None,
        egress_proxy_url: Optional[str] = None,
        max_bytes: int = MAX_DOCUMENT_BYTES,
        total_timeout_seconds: float = DEFAULT_TOTAL_TIMEOUT_SECONDS,
    ):
        self.allowed_hosts = frozenset(h.lower() for h in allowed_hosts if h)
        self.transport = transport
        self.resolver = resolver
        self.network_backend = network_backend
        self.egress_proxy_url = egress_proxy_url
        self.max_bytes = max_bytes
        self.total_timeout_seconds = total_timeout_seconds
        if self.total_timeout_seconds <= 0:
            raise DocumentLoadError("total_timeout_seconds must be positive")
        if self.egress_proxy_url is not None:
            parsed_proxy = urlsplit(self.egress_proxy_url)
            if parsed_proxy.scheme.lower() != "https" or not parsed_proxy.hostname:
                raise DocumentLoadError("Enforced egress proxy must use HTTPS")

    def _build_client(
        self,
        host: str,
        port: int,
        pinned_ips: Tuple[str, ...],
        remaining_timeout: float,
    ) -> httpx.AsyncClient:
        budget = max(0.001, remaining_timeout)
        timeout = httpx.Timeout(budget, connect=min(5.0, budget))
        if self.transport is not None:
            return httpx.AsyncClient(
                transport=self.transport,
                timeout=timeout,
                follow_redirects=False,
                trust_env=False,
            )
        if self.egress_proxy_url is not None:
            return httpx.AsyncClient(
                proxy=self.egress_proxy_url,
                verify=True,
                timeout=timeout,
                follow_redirects=False,
                trust_env=False,
            )
        pinned_transport = _PinnedPoolTransport(
            host,
            port,
            pinned_ips,
            inner_backend=self.network_backend,
        )
        return httpx.AsyncClient(
            transport=pinned_transport,
            timeout=timeout,
            follow_redirects=False,
            trust_env=False,
        )

    async def fetch_pdf(self, url: str) -> LoadedDocument:
        deadline = time.monotonic() + self.total_timeout_seconds
        safe_url, host, port, pinned_ips = await _resolve_and_pin_async(
            url,
            self.allowed_hosts,
            resolver=self.resolver,
            timeout_seconds=deadline - time.monotonic(),
        )
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise DocumentLoadError("Document download exceeded total deadline")

        async def _download() -> LoadedDocument:
            async with self._build_client(host, port, pinned_ips, remaining) as client:
                async with client.stream("GET", safe_url, headers={"Accept": "application/pdf"}) as resp:
                    if 300 <= resp.status_code < 400:
                        raise DocumentLoadError("Redirects are forbidden for private documents")
                    if resp.status_code != 200:
                        raise DocumentLoadError("Document download failed with HTTP " + str(resp.status_code))
                    ctype = resp.headers.get("content-type", "").split(";")[0].strip().lower()
                    if ctype not in ALLOWED_PDF_CONTENT_TYPES:
                        raise DocumentLoadError("Unsupported document content-type")
                    clen_raw = resp.headers.get("content-length")
                    if clen_raw is not None:
                        try:
                            clen = int(clen_raw)
                        except ValueError:
                            raise DocumentLoadError("Invalid Content-Length header") from None
                        if clen <= 0 or clen > self.max_bytes:
                            raise DocumentLoadError("Document exceeds maximum allowed size")
                    buf = bytearray()
                    async for chunk in resp.aiter_bytes():
                        if time.monotonic() > deadline:
                            raise DocumentLoadError("Document download exceeded total deadline")
                        if resp.num_bytes_downloaded > self.max_bytes or len(buf) + len(chunk) > self.max_bytes:
                            raise DocumentLoadError("Document exceeds maximum allowed size")
                        buf.extend(chunk)
            raw = bytes(buf)
            if len(raw) < 8 or not raw.startswith(b"%PDF-"):
                raise DocumentLoadError("Downloaded document is not a valid PDF")
            return LoadedDocument(
                content=raw,
                sha256=hashlib.sha256(raw).hexdigest(),
                size_bytes=len(raw),
                content_type=ctype,
            )

        try:
            return await asyncio.wait_for(_download(), timeout=remaining)
        except asyncio.TimeoutError:
            raise DocumentLoadError("Document download exceeded total deadline") from None
        except httpx.TimeoutException:
            raise DocumentLoadError("Document download exceeded total deadline") from None
        except httpx.HTTPError:
            raise DocumentLoadError("Document download transport failed") from None
