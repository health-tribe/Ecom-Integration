"""Phase 3C Notification Templates, Independent Outbox Dispatcher & Deep Links."""
from customer_support.domain.notifications.service import (
    NotificationDispatcher,
    NotificationTemplateService,
    seed_reference_templates_for_tests,
)

__all__ = [
    "NotificationDispatcher",
    "NotificationTemplateService",
    "seed_reference_templates_for_tests",
]
