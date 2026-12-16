from __future__ import annotations

import logging

from repositories.account_lifecycle import (
    can_process_profile_erasure,
    claim_erasure_tasks,
    claim_erasure_tasks_for_request,
    complete_erasure_task,
    fail_erasure_task,
    finalize_erasure_request,
    skip_erasure_task,
)
from services.account_erasure_service import execute_erasure_domain

LEGACY_ALLOWED_SKIPPED_DOMAINS = {
    "media",
    "messages",
    "tribes",
}

logger = logging.getLogger("healthtribe.account_erasure_worker")
def process_pending_erasure_tasks(
    limit: int = 50,
    deletion_request_id: str | None = None,
) -> dict:
    if deletion_request_id:
        tasks = claim_erasure_tasks_for_request(
            deletion_request_id=deletion_request_id,
            limit=limit,
        )
    else:
        tasks = claim_erasure_tasks(
            limit=limit,
        )

    processed = 0
    completed = 0
    skipped = 0
    failed = 0
    results = []

    for task in tasks:
        task_id = str(task["id"])
        user_id = str(task["user_id"])
        domain = str(task["domain"])
        deletion_request_id = str(
            task.get("deletion_request_id")
        )
        if (domain == "profile" and
                not can_process_profile_erasure(
                    deletion_request_id
                )):
                fail_erasure_task(
                    task_id,
                    "profile_waiting_for_other_domains"
                )

                failed +=1

                results.append({
                    "task_id": task_id,
                    "domain": domain,
                    "status": "failed",
                    "reason": "profile_waiting_for_other_domains"
                })
                continue

        try:
            result = execute_erasure_domain(
                user_id=user_id,
                domain=domain,
            )

            if not result.get("implemented", False):
                if (
                    domain
                    not in LEGACY_ALLOWED_SKIPPED_DOMAINS
                ):
                    raise RuntimeError(
                        "Unexpected unimplemented "
                        f"erasure domain: {domain}"
                    )
                skip_erasure_task(
                    task_id,
                    "legacy_redundant_domain",
                )

                finalized = finalize_erasure_request(
                    deletion_request_id=(
                        deletion_request_id
                    ),
                    user_id=user_id,
                    allowed_skipped_domains=(
                        LEGACY_ALLOWED_SKIPPED_DOMAINS
                    ),
                )

                skipped += 1

                results.append({
                    "task_id": task_id,
                    "domain": domain,
                    "status": "skipped",
                    "reason": (
                        "legacy_redundant_domain"
                    ),
                    "finalized": finalized,
                })

                continue

            complete_erasure_task(task_id)
            finalized = finalize_erasure_request(
                deletion_request_id=deletion_request_id,
                user_id=user_id,
                allowed_skipped_domains=(
                    LEGACY_ALLOWED_SKIPPED_DOMAINS
                ),
            )

            processed += 1
            completed += 1

            results.append({
                "task_id": task_id,
                "domain": domain,
                "status": "completed",
                "finalized": finalized,
                "result": result,
            })

            logger.info(
                "Erasure task completed %s domain=%s user=%s",
                task_id,
                domain,
                user_id,
            )

        except Exception as exc:
            failed += 1

            try:
                fail_erasure_task(
                    task_id,
                    repr(exc),
                )
            except Exception:
                logger.exception(
                    "Failed marking erasure task %s as failed",
                    task_id,
                )

            logger.exception(
                "Erasure task failed %s domain=%s user=%s",
                task_id,
                domain,
                user_id,
            )

            results.append({
                "task_id": task_id,
                "domain": domain,
                "status": "failed",
                "error": repr(exc),
            })

    return {
        "task_count": len(tasks),
        "processed": processed,
        "completed": completed,
        "skipped": skipped,
        "failed": failed,
        "results": results,
    }


if __name__ == "__main__":
    result = process_pending_erasure_tasks()

    print("TASKS:", result["task_count"])
    print("COMPLETED:", result["completed"])
    print("SKIPPED:", result["skipped"])
    print("FAILED:", result["failed"])