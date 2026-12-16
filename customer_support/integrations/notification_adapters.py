"""Isolated test-only NotificationDeliveryProvider for Phase 3C testing (Python 3.9)."""
import uuid
from typing import Any, Dict, List, Optional, Set

from customer_support.integrations.reference_adapters import _assert_test_only


class InMemoryNotificationDeliveryProvider:
    """Test-only NotificationDeliveryProvider supporting transient/permanent/timeout/ack fault injection."""

    is_test_only = True
    provider_name = "IN_MEMORY_NOTIFICATION"

    def __init__(
        self,
        *,
        allow_test_reference: bool = False,
        supports_idempotency: bool = True,
    ) -> None:
        _assert_test_only(allow_test_reference)
        self.supports_idempotency = supports_idempotency
        self.sent_messages: List[Dict[str, Any]] = []
        self._by_dedupe: Dict[str, Dict[str, Any]] = {}
        self.fail_transient_count: Dict[str, int] = {}
        self.fail_permanent_channels: Set[str] = set()
        self.accept_without_id_keys: Set[str] = set()
        self.empty_response_keys: Set[str] = set()
        self.malformed_response_keys: Set[str] = set()
        self.timeout_keys: Set[str] = set()
        self.uncertain_keys: Set[str] = set()
        self.rejected_keys: Set[str] = set()
        self.always_fail: bool = False
        self.send_call_count: int = 0
        self.post_send_hook: Any = None

    async def send(
        self,
        dedupe_key: str,
        channel: str,
        recipient_ref: str,
        subject: Optional[str],
        body: str,
        metadata: Dict[str, Any],
    ) -> Dict[str, Any]:
        self.send_call_count += 1
        if self.supports_idempotency and dedupe_key in self._by_dedupe:
            return dict(self._by_dedupe[dedupe_key])
        if self.always_fail:
            raise RuntimeError("TRANSIENT: Upstream notification gateway unreachable")
        rem = self.fail_transient_count.get(dedupe_key, 0)
        if rem > 0:
            self.fail_transient_count[dedupe_key] = rem - 1
            raise RuntimeError("TRANSIENT: Simulated gateway 429 rate limit")
        if channel in self.fail_permanent_channels:
            raise ValueError(f"PERMANENT: Invalid tokenized destination for {channel}")
        if dedupe_key in self.timeout_keys:
            raise TimeoutError("Upstream notification gateway timed out")
        if dedupe_key in self.empty_response_keys:
            return {}
        if dedupe_key in self.malformed_response_keys:
            return {"unexpected": True}
        if dedupe_key in self.uncertain_keys:
            return {"status": "UNCERTAIN", "error": "Ambiguous provider response"}
        if dedupe_key in self.rejected_keys:
            return {"status": "REJECTED", "permanent": True, "error": "Recipient opted out"}

        if dedupe_key in self.accept_without_id_keys:
            rec = {
                "provider_message_id": None,
                "dedupe_key": dedupe_key,
                "channel": channel,
                "recipient_ref": recipient_ref,
                "subject": subject,
                "body": body,
                "metadata": dict(metadata),
                "status": "ACCEPTED",
            }
        else:
            rec = {
                "provider_message_id": f"msg-{uuid.uuid4().hex[:10]}",
                "dedupe_key": dedupe_key,
                "channel": channel,
                "recipient_ref": recipient_ref,
                "subject": subject,
                "body": body,
                "metadata": dict(metadata),
                "status": "SENT",
            }
        if self.supports_idempotency:
            self._by_dedupe[dedupe_key] = rec
        self.sent_messages.append(rec)
        if self.post_send_hook is not None:
            self.post_send_hook(rec)
        return dict(rec)

    async def reconcile_delivery(self, dedupe_key: str) -> Optional[Dict[str, Any]]:
        rec = self._by_dedupe.get(dedupe_key)
        return dict(rec) if rec is not None else None
