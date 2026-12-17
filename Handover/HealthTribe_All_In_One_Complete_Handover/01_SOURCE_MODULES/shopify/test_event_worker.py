import sqlite3
import pytest

from connector.event_worker import (
    RetryQueue,
    LocalWorkerLock,
    WorkerAlreadyRunning
)


@pytest.fixture
def queue(tmp_path):

    path = tmp_path / "worker_test.db"

    with sqlite3.connect(path) as conn:

        conn.execute("""
            CREATE TABLE webhook_events (
                id INTEGER PRIMARY KEY,
                topic TEXT NOT NULL,
                status TEXT NOT NULL,
                attempts INTEGER NOT NULL DEFAULT 0
            )
        """)

        conn.execute("""
            INSERT INTO webhook_events
            VALUES (1, 'orders/updated', 'PENDING', 0)
        """)

    return RetryQueue(path)


def get_row(queue):

    with queue.connect() as conn:

        return dict(conn.execute("""
            SELECT *
            FROM webhook_events
            WHERE id = 1
        """).fetchone())


def test_pending_event_available(queue):

    assert len(queue.due(now=100)) == 1


def test_first_retry_delay(queue):

    queue.record_failure(1, now=100)

    row = get_row(queue)

    assert row["attempts"] == 1
    assert row["next_attempt_at"] == 105


def test_retry_not_due(queue):

    queue.record_failure(1, now=100)

    assert queue.due(now=104) == []


def test_retry_becomes_due(queue):

    queue.record_failure(1, now=100)

    assert len(queue.due(now=105)) == 1


def test_exponential_backoff(queue):

    queue.record_failure(1, now=100)
    queue.record_failure(1, now=105)

    row = get_row(queue)

    assert row["attempts"] == 2
    assert row["next_attempt_at"] == 115


def test_dead_letter_after_limit(queue):

    for _ in range(5):

        queue.record_failure(1, now=100)

    row = get_row(queue)

    assert row["status"] == "DEAD_LETTER"
    assert row["attempts"] == 5
    assert queue.due(now=99999) == []


def test_processed_event_unchanged(queue):

    with queue.connect() as conn:

        conn.execute("""
            UPDATE webhook_events
            SET status = 'PROCESSED'
            WHERE id = 1
        """)

    assert queue.record_failure(1) == "SKIPPED"

    assert get_row(queue)["attempts"] == 0


def test_restart_retains_retry_schedule(queue):

    queue.record_failure(1, now=100)

    restarted = RetryQueue(queue.db_path)

    assert restarted.due(now=104) == []
    assert len(restarted.due(now=105)) == 1


def test_concurrent_worker_blocked(tmp_path):

    path = tmp_path / "worker.lock"

    with LocalWorkerLock(path):

        with pytest.raises(WorkerAlreadyRunning):

            with LocalWorkerLock(path):
                pass


def test_lock_released(tmp_path):

    path = tmp_path / "worker.lock"

    with LocalWorkerLock(path):
        pass

    with LocalWorkerLock(path):
        pass
