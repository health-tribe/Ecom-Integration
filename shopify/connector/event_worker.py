from connector.incident_sync import IncidentSynchronizer
from inventory_event_processor import process as process_inventory

import asyncio
import fcntl
import sqlite3
import time

from contextlib import closing

from connector.lifecycle_processor import (
    LifecycleProcessor
)


class WorkerAlreadyRunning(Exception):
    pass


class RetryQueue:

    MAX_ATTEMPTS = 5
    BASE_DELAY = 5
    MAX_DELAY = 300

    def __init__(self, db_path):

        self.db_path = str(db_path)

        with closing(self.connect()) as conn:
            with conn:

                conn.execute("BEGIN IMMEDIATE")

                columns = {
                    row[1]
                    for row in conn.execute(
                        "PRAGMA table_info(webhook_events)"
                    )
                }

                if "next_attempt_at" not in columns:
                    conn.execute("""
                        ALTER TABLE webhook_events
                        ADD COLUMN next_attempt_at
                        REAL NOT NULL DEFAULT 0
                    """)

                if "last_error" not in columns:
                    conn.execute("""
                        ALTER TABLE webhook_events
                        ADD COLUMN last_error TEXT
                    """)

    def connect(self):

        conn = sqlite3.connect(
            self.db_path, timeout=5
        )

        conn.row_factory = sqlite3.Row

        return conn

    def due(self, now=None, store_id=None):

        if now is None:
            now = time.time()

        with closing(self.connect()) as conn:

            query = """
                SELECT *
                FROM webhook_events
                WHERE status = 'PENDING'
                  AND topic != 'inventory_levels/update'
                  AND next_attempt_at <= ?
            """

            params = [now]

            if store_id is not None:
                query += " AND shop_domain = ?"
                params.append(store_id)

            query += " ORDER BY id LIMIT 100"

            return [
                dict(row)
                for row in conn.execute(query, params)
            ]

    def record_failure(self, row_id, now=None):

        if now is None:
            now = time.time()

        with closing(self.connect()) as conn:

            with conn:

                conn.execute("BEGIN IMMEDIATE")

                row = conn.execute("""
                    SELECT attempts, status
                    FROM webhook_events
                    WHERE id = ?
                """, (row_id,)).fetchone()

                if not row or row["status"] != "PENDING":
                    return "SKIPPED"

                attempts = row["attempts"] + 1

                if attempts >= self.MAX_ATTEMPTS:

                    status = "DEAD_LETTER"
                    next_attempt = 0

                else:

                    status = "PENDING"

                    delay = min(
                        self.MAX_DELAY,
                        self.BASE_DELAY *
                        (2 ** (attempts - 1))
                    )

                    next_attempt = now + delay

                conn.execute("""
                    UPDATE webhook_events
                    SET attempts = ?,
                        status = ?,
                        next_attempt_at = ?,
                        last_error = ?
                    WHERE id = ?
                      AND status = 'PENDING'
                """, (
                    attempts,
                    status,
                    next_attempt,
                    "Lifecycle processing failed",
                    row_id
                ))

                return status


class LocalWorkerLock:

    def __init__(self, path):
        self.path = path
        self.handle = None

    def __enter__(self):

        self.handle = open(self.path, "a")

        try:

            fcntl.flock(
                self.handle.fileno(),
                fcntl.LOCK_EX | fcntl.LOCK_NB
            )

        except BlockingIOError:

            self.handle.close()

            raise WorkerAlreadyRunning(
                "Another local worker is active"
            )

        return self

    def __exit__(self, *args):

        fcntl.flock(
            self.handle.fileno(),
            fcntl.LOCK_UN
        )

        self.handle.close()


class AutomaticLifecycleWorker(
    LifecycleProcessor
):

    def __init__(self, *args, **kwargs):

        self.financial_recovery = kwargs.pop("financial_recovery", None)
        super().__init__(*args, **kwargs)

        self.queue = RetryQueue(self.db_path)
        self.batch = []

        self.incident_sync = IncidentSynchronizer(
            db_path=self.db_path,
            partner_id=self.partner_id,
            store_id=self.client.auth.shop
        )

    def pending(self):

        self.batch = self.queue.due(
            store_id=self.client.auth.shop
        )

        return self.batch

    async def run_once(self):

        lock_path = self.db_path + ".worker.lock"

        with LocalWorkerLock(lock_path):
            return await self._run_once()

    async def _run_once(self):

        self.batch = []

        summary = await super().process()

        for event in self.batch:

            result = await asyncio.to_thread(
                self.queue.record_failure,
                event["id"]
            )

            if result == "DEAD_LETTER":

                print(
                    "DEAD_LETTER:",
                    event["id"]
                )

        inventory = await asyncio.to_thread(
            process_inventory, self.db_path,
            store_id=self.client.auth.shop, worker_mode=True
        )
        summary["inventory"] = inventory
        incident_summary = await asyncio.to_thread(
            self.incident_sync.sync
        )

        summary["incidents_created"] = (
            incident_summary["created"]
        )

        if self.financial_recovery is not None:
            summary["financial_incidents"] = await asyncio.to_thread(
                self.financial_recovery.sync_incidents,
                self.partner_id, self.client.auth.shop
            )
        return summary

    async def run_forever(self, poll_seconds=5):

        if poll_seconds <= 0:
            raise ValueError("Invalid poll interval")

        lock_path = self.db_path + ".worker.lock"

        with LocalWorkerLock(lock_path):

            print("Lifecycle worker started")

            while True:

                try:
                    summary = await self._run_once()
                except sqlite3.Error as exc:
                    print("Worker database failure:", type(exc).__name__)
                    await asyncio.sleep(poll_seconds)
                    continue

                if summary["inspected"] or summary["inventory"]["inspected"]:

                    print("Worker summary:", summary)

                await asyncio.sleep(poll_seconds)
