from __future__ import annotations

import logging

from repositories.account_lifecycle import (
    ensure_erasure_ledger,
    ensure_erasure_tasks,
    get_due_deletion_requests,
    start_deletion_processing,
)

logger = logging.getLogger(
    "healthtribe.account_deletion_scheduler"
)


ERASURE_DOMAINS = [
    "profile",
    "auth",
    "nutrition",
    "fitness",
    "health",
    "documents",
    "social_graph",
    "notifications",
    "stories",
    "challenges",
    "sessions",
    "analytics",
    "programs",
    "support",
    "shared",
]


def process_due_deletions(limit: int = 50) -> dict:
    due_requests = get_due_deletion_requests(limit=limit)

    processed = 0
    skipped = 0
    failed = 0

    for request in due_requests:
        request_id = request["id"]
        user_id = request["user_id"]

        try:
            claimed = start_deletion_processing(
                deletion_request_id=request_id,
                user_id=user_id,
            )

            if claimed is None:
                skipped += 1
                continue

            ensure_erasure_tasks(
                deletion_request_id=request_id,
                user_id=user_id,
                domains=ERASURE_DOMAINS,
            )

            ensure_erasure_ledger(
                deletion_request_id=request_id,
                user_id=user_id,
            )

            processed += 1

            logger.info(
                "Deletion request %s entered processing for user %s",
                request_id,
                user_id,
            )

        except Exception:
            failed += 1

            logger.exception(
                "Failed processing deletion request %s for user %s",
                request_id,
                user_id,
            )

    return {
        "due": len(due_requests),
        "processed": processed,
        "skipped": skipped,
        "failed": failed,
    }


if __name__ == "__main__":
    result = process_due_deletions()
    print(result)
