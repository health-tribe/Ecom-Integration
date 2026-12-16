"""Isolated test-only NotificationDeliveryProvider for Phase 3C testing (Python 3.9)."""
import uuid
from typing import Any, Dict, List, Optional

from customer_support.integrations.reference_adapters import _assert_test_only


class InMemoryNotificationDeliveryProvider:
    """Test-only NotificationDeliveryProvider supporting transient/permanent fault injection."""

    is_test_only = True

    def __init__(self, *, allow_test_reference: bool = False) -> None:
        _assert_test_only(allow_test_reference)
        self.sent_messages: List[Dict[str, Any]] = []
        self._by_dedupe: Dict[str, Dict[str, Any]] = {}
        self.fail_transient_count: Dict[str, int] = {}
        self.fail_permanent_channels: set = set()
        self.always_fail: bool = False

    async def send(
        self,
        dedupe_key: str,
        channel: str,
        recipient_ref: str,
        subject: Optional[str],
        body: str,
        metadata: Dict[str, Any],
    ) -> Dict[str, Any]:
        if dedupe_key in self._by_dedupe:
            return dict(self._by_dedupe[dedupe_key])
        if self.always_fail:
            raise RuntimeError("TRANSIENT: Upstream notification gateway unreachable")
        rem = self.fail_transient_count.get(dedupe_key, 0)
        if rem > 0:
            self.fail_transient_count[dedupe_key] = rem - 1
            raise RuntimeError("TRANSIENT: Simulated gateway 429 rate limit")
        if channel in self.fail_permanent_channels:
            raise ValueError(f"PERMANENT: Invalid tokenized destination for {channel}")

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
        self._by_dedupe[dedupe_key] = rec
        self.sent_messages.append(rec)
        return dict(rec)
