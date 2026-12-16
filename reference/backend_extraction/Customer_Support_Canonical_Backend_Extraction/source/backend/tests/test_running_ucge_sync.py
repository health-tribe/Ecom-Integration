from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from datetime import datetime, timedelta, timezone
import unittest
from unittest.mock import patch
from uuid import uuid4

from fastapi.testclient import TestClient

from main import app
from repositories.profiles import _get_connection
from routers.challenges import get_current_user, require_admin_role
from services.running_service import (
    complete_running_session,
    sync_running_session_to_challenges,
)
from schemas.running import GPSPoint, RunningCompleteRequest


def _pt(seq: int, lat: float, lon: float, recorded_at: datetime, *, accuracy: float = 5.0) -> dict:
    return {
        "sequence_number": seq,
        "segment_index": 0,
        "latitude": lat,
        "longitude": lon,
        "accuracy_metres": accuracy,
        "recorded_at": recorded_at.isoformat(),
    }


def _gps_pts(t0: datetime, *, count: int = 4, step_seconds: int = 10, lat_step: float = 0.00045, lon_offset: float = 0.0) -> list[dict]:
    return [
        _pt(
            i,
            12.9716 + i * lat_step,
            77.5946 + lon_offset,
            t0 + timedelta(seconds=i * step_seconds),
        )
        for i in range(count)
    ]


def _running_challenge_payload(
    *,
    title: str = "200m Daily Run",
    target_metres: int = 200,
    duration_days: int = 2,
    aggregation: str = "SUM",
    rewards: list[dict] | None = None,
) -> dict:
    payload = {
        "template_id": None,
        "title": title,
        "description": "Test running challenge",
        "progress_prompt_text": "Complete a GPS run",
        "duration_days": duration_days,
        "completion_mode": "STREAK",
        "timezone": "UTC",
        "activity_reversal_policy": "RETAIN",
        "rules": {
            "schema_version": 1,
            "minimum_completed_days": duration_days,
            "required_streak_days": duration_days,
            "daily_completion_required": True,
            "resets_streak_on_miss": True,
            "terminates_on_miss": False,
            "completion_rule": {
                "op": "STREAK",
                "days": duration_days,
                "condition": {
                    "op": "ALL",
                    "rules": [{"op": "ACTIVITY", "activity_code": "DAILY_RUN", "period": "DAY"}],
                },
            },
        },
        "activities": [
            {
                "activity_code": "DAILY_RUN",
                "activity_name": f"Run {target_metres}m",
                "source_type": "RUNNING_DISTANCE",
                "source_filter": {},
                "target_value": target_metres,
                "target_unit": "metres",
                "aggregation": aggregation,
                "is_required": True,
                "is_active": True,
                "sort_order": 0,
            }
        ],
    }
    if rewards is not None:
        payload["rewards"] = rewards
    return payload


class RunningUcgeSyncTests(unittest.TestCase):
    def setUp(self) -> None:
        self.user_ids: list[str] = []
        self.challenge_ids: list[str] = []
        self.admin_id = self._create_user("admin")
        self.user_id = self._create_user("runner")
        self.active_user = self.user_id
        app.dependency_overrides[get_current_user] = lambda: self.active_user
        app.dependency_overrides[require_admin_role] = lambda: self.admin_id
        self.client = TestClient(app)

    def tearDown(self) -> None:
        app.dependency_overrides.clear()
        with closing(_get_connection()) as conn:
            with conn:
                with conn.cursor() as cur:
                    if self.challenge_ids:
                        cur.execute("DELETE FROM public.challenge_reward_claims WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_daily_progress WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_activity_logs WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_rewards WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_activities WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenge_config_versions WHERE challenge_id = ANY(%s::uuid[])", (self.challenge_ids,))
                        cur.execute("DELETE FROM public.challenges WHERE id = ANY(%s::uuid[])", (self.challenge_ids,))
                    if self.user_ids:
                        cur.execute("DELETE FROM public.user_identity_links WHERE canonical_user_id = ANY(%s::uuid[]) OR auth_user_id = ANY(%s::uuid[])", (self.user_ids, self.user_ids))
                        cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (self.user_ids,))
                        cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (self.user_ids,))
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM public.running_sessions WHERE user_id = ANY(%s::uuid[])", (self.user_ids,))
                self.assertEqual(cur.fetchone()[0], 0)

    def _create_user(self, tag: str) -> str:
        uid = str(uuid4())
        self.user_ids.append(uid)
        with closing(_get_connection()) as conn:
            with conn:
                with conn.cursor() as cur:
                    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s, %s)", (uid, f"{tag}-{uid}@example.invalid"))
                    cur.execute("INSERT INTO public.profiles (id) VALUES (%s) ON CONFLICT DO NOTHING", (uid,))
                    cur.execute(
                        "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active) VALUES (%s, %s, 'canonical', TRUE, TRUE) ON CONFLICT DO NOTHING",
                        (uid, uid),
                    )
        return uid

    def _create_and_publish_challenge(self, payload: dict) -> str:
        res = self.client.post("/api/challenges-v2/admin/instances", json=payload)
        self.assertEqual(res.status_code, 201, res.text)
        cid = res.json()["challenge_id"]
        self.challenge_ids.append(cid)
        pub = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(pub.status_code, 200, pub.text)
        return cid

    def test_01_admin_validation_and_reward_publish_block(self) -> None:
        # Unsupported aggregation (COUNT / MAX) -> 422
        bad_agg = _running_challenge_payload(aggregation="COUNT")
        self.assertEqual(self.client.post("/api/challenges-v2/admin/instances", json=bad_agg).status_code, 422)

        # Reward-bearing RUNNING_DISTANCE publish must remain blocked (422)
        reward_payload = _running_challenge_payload(
            title="Blocked Reward Run",
            rewards=[{
                "reward_code": "JOIN_50",
                "reward_name": "Join Bonus",
                "trigger_type": "JOIN",
                "trigger_value": 0,
                "gold_amount": 0,
                "silver_amount": 50,
                "xp_amount": 0,
            }],
        )
        res = self.client.post("/api/challenges-v2/admin/instances", json=reward_payload)
        self.assertEqual(res.status_code, 201, res.text)
        cid = res.json()["challenge_id"]
        self.challenge_ids.append(cid)
        pub = self.client.post(f"/api/challenges-v2/admin/instances/{cid}/publish")
        self.assertEqual(pub.status_code, 422, pub.text)
        self.assertIn("failed validation", pub.text.lower())

        # Non-reward RUNNING_DISTANCE publish succeeds
        ok_cid = self._create_and_publish_challenge(_running_challenge_payload(title="Open Non-Reward Run"))
        self.assertTrue(ok_cid)

    def test_02_auto_credit_sum_metres_and_idempotency(self) -> None:
        cid = self._create_and_publish_challenge(_running_challenge_payload(target_metres=250))
        join = self.client.post(f"/api/challenges-v2/official/{cid}/join")
        self.assertEqual(join.status_code, 200, join.text)

        # Run 1: ~150m -> IN_PROGRESS (after join timestamp)
        t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
        c1 = str(uuid4())
        body1 = {
            "client_session_id": c1,
            "started_at": t0.isoformat(),
            "ended_at": (t0 + timedelta(seconds=30)).isoformat(),
            "points": _gps_pts(t0, count=4, lat_step=0.00045),
        }
        r1 = self.client.post("/api/v1/activity/running/complete", json=body1)
        self.assertEqual(r1.status_code, 200, r1.text)
        self.assertEqual(r1.json()["challenge_sync_status"], "SYNCED")
        self.assertGreater(r1.json()["distance_metres"], 100.0)
        self.assertLess(r1.json()["distance_metres"], 250.0)

        # Idempotent retry on same client_session_id must not double-credit
        r1_dup = self.client.post("/api/v1/activity/running/complete", json=body1)
        self.assertEqual(r1_dup.status_code, 200, r1_dup.text)
        self.assertEqual(r1_dup.json()["challenge_sync_status"], "SYNCED")

        prog1 = self.client.get(f"/api/challenges-v2/official/{cid}/progress")
        self.assertEqual(prog1.status_code, 200, prog1.text)
        today_entry = [d for d in prog1.json()["days"] if d["activities"][0]["achieved_value"] > 0][0]
        act1 = today_entry["activities"][0]
        self.assertEqual(act1["status"], "IN_PROGRESS")
        self.assertAlmostEqual(act1["achieved_value"], r1.json()["distance_metres"], places=1)

        # Run 2: another ~150m -> SUM >= 250m -> COMPLETED
        t1 = t0 + timedelta(seconds=40)
        r2 = self.client.post(
            "/api/v1/activity/running/complete",
            json={
                "client_session_id": str(uuid4()),
                "started_at": t1.isoformat(),
                "ended_at": (t1 + timedelta(seconds=30)).isoformat(),
                "points": _gps_pts(t1, count=4, lat_step=0.00045, lon_offset=0.0001),
            },
        )
        self.assertEqual(r2.status_code, 200, r2.text)
        self.assertEqual(r2.json()["challenge_sync_status"], "SYNCED")

        prog2 = self.client.get(f"/api/challenges-v2/official/{cid}/progress")
        self.assertEqual(prog2.status_code, 200, prog2.text)
        today_entry2 = [d for d in prog2.json()["days"] if d["date"] == today_entry["date"]][0]
        self.assertEqual(today_entry2["activities"][0]["status"], "COMPLETED")
        self.assertEqual(today_entry2["status"], "COMPLETED")

    def test_03_durable_retry_and_read_through_recovery(self) -> None:
        cid = self._create_and_publish_challenge(_running_challenge_payload(target_metres=100))
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

        t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
        with patch(
            "services.activity_adapters.reconcile_running_session_challenges",
            side_effect=RuntimeError("simulated transient sync failure"),
        ):
            r = self.client.post(
                "/api/v1/activity/running/complete",
                json={
                    "client_session_id": str(uuid4()),
                    "started_at": t0.isoformat(),
                    "ended_at": (t0 + timedelta(seconds=30)).isoformat(),
                    "points": _gps_pts(t0),
                },
            )
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(r.json()["challenge_sync_status"], "FAILED")
        sid = r.json()["session_id"]

        # Read-through recovery on /progress must heal FAILED -> SYNCED and credit challenge
        prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress")
        self.assertEqual(prog.status_code, 200, prog.text)
        completed_days = [d for d in prog.json()["days"] if d["status"] == "COMPLETED"]
        self.assertEqual(len(completed_days), 1)

        det = self.client.get(f"/api/v1/activity/running/{sid}")
        self.assertEqual(det.status_code, 200, det.text)
        self.assertEqual(det.json()["session"]["challenge_sync_status"], "SYNCED")

    def test_04_rejected_and_aborted_runs_give_zero_credit_and_pinned_version_preserved(self) -> None:
        cid = self._create_and_publish_challenge(_running_challenge_payload(title="Pinned V1 Run", target_metres=100))
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid}/join").status_code, 200)

        # Create a v2 draft after join; participant remains pinned to v1
        v2_res = self.client.post(
            f"/api/challenges-v2/admin/instances/{cid}/versions",
            json={},
        )
        self.assertEqual(v2_res.status_code, 201, v2_res.text)
        upd_res = self.client.put(
            f"/api/challenges-v2/admin/instances/{cid}",
            json=_running_challenge_payload(title="Draft V2 Run", target_metres=5000),
        )
        self.assertEqual(upd_res.status_code, 200, upd_res.text)

        # Rejected run (TELEPORT_GAP) strictly after enrollment -> 0 credit
        t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
        rej = complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t0,
                ended_at=t0 + timedelta(seconds=60),
                points=[
                    GPSPoint(**_pt(0, 12.9716, 77.5946, t0)),
                    GPSPoint(**_pt(1, 12.9720, 77.5946, t0 + timedelta(seconds=10))),
                    GPSPoint(**_pt(2, 12.9920, 77.5946, t0 + timedelta(seconds=60))),
                ],
            ),
        )
        self.assertEqual(rej.validation_status, "REJECTED")

        # Aborted run strictly after enrollment -> 0 credit
        t1 = t0 + timedelta(seconds=70)
        ab_start = self.client.post(
            "/api/v1/activity/running/start",
            json={"client_session_id": str(uuid4()), "started_at": t1.isoformat()},
        )
        self.assertEqual(ab_start.status_code, 200)
        ab = self.client.post(f"/api/v1/activity/running/{ab_start.json()['session_id']}/abort")
        self.assertEqual(ab.status_code, 200)

        prog = self.client.get(f"/api/challenges-v2/official/{cid}/progress")
        self.assertEqual(prog.status_code, 200, prog.text)
        for day in prog.json()["days"]:
            self.assertEqual(day["activities"][0]["achieved_value"], 0)
            self.assertEqual(day["activities"][0]["target_value"], 100)

        # Accepted run after V2 draft must still evaluate against pinned V1 (target_metres=100)
        t2 = t1 + timedelta(seconds=10)
        ok_run = self.client.post(
            "/api/v1/activity/running/complete",
            json={
                "client_session_id": str(uuid4()),
                "started_at": t2.isoformat(),
                "ended_at": (t2 + timedelta(seconds=30)).isoformat(),
                "points": _gps_pts(t2),
            },
        )
        self.assertEqual(ok_run.status_code, 200, ok_run.text)
        self.assertEqual(ok_run.json()["challenge_sync_status"], "SYNCED")
        prog2 = self.client.get(f"/api/challenges-v2/official/{cid}/progress")
        self.assertEqual(prog2.status_code, 200, prog2.text)
        completed_days = [d for d in prog2.json()["days"] if d["status"] == "COMPLETED"]
        self.assertEqual(len(completed_days), 1)
        self.assertEqual(completed_days[0]["activities"][0]["target_value"], 100)

    def test_05_concurrent_sync_and_partial_failure_retry(self) -> None:
        cid_a = self._create_and_publish_challenge(_running_challenge_payload(title="Multi Run A", target_metres=100))
        cid_b = self._create_and_publish_challenge(_running_challenge_payload(title="Multi Run B", target_metres=100))
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_a}/join").status_code, 200)
        self.assertEqual(self.client.post(f"/api/challenges-v2/official/{cid_b}/join").status_code, 200)

        from services import activity_adapters as adapters_svc

        orig_recalc = adapters_svc._recalculate_day_progress
        call_counter = {"n": 0}

        def _fail_on_second(*args, **kwargs):
            call_counter["n"] += 1
            if call_counter["n"] % 2 == 0:
                raise RuntimeError("simulated partial multi-challenge failure")
            return orig_recalc(*args, **kwargs)

        t0 = datetime.now(timezone.utc) + timedelta(seconds=1)
        with patch.object(adapters_svc, "_recalculate_day_progress", side_effect=_fail_on_second):
            r = self.client.post(
                "/api/v1/activity/running/complete",
                json={
                    "client_session_id": str(uuid4()),
                    "started_at": t0.isoformat(),
                    "ended_at": (t0 + timedelta(seconds=30)).isoformat(),
                    "points": _gps_pts(t0),
                },
            )
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(r.json()["challenge_sync_status"], "FAILED")
        sid = r.json()["session_id"]

        # Transaction rollback must leave 0 partial logs across both challenges
        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT COUNT(*) FROM public.challenge_activity_logs WHERE source_reference_id = %s",
                    (f"run:{sid}",),
                )
                self.assertEqual(cur.fetchone()[0], 0)

        # Concurrent sync recovery -> both challenges credited exactly once
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(
                pool.map(
                    lambda _: sync_running_session_to_challenges(self.user_id, sid),
                    range(2),
                )
            )
        self.assertTrue(all(res is not None and res["challenge_sync_status"] == "SYNCED" for res in results))
        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    SELECT challenge_id::text, COUNT(*)
                    FROM public.challenge_activity_logs
                    WHERE source_reference_id = %s
                    GROUP BY challenge_id
                    """,
                    (f"run:{sid}",),
                )
                counts = dict(cur.fetchall())
        self.assertEqual(counts, {cid_a: 1, cid_b: 1})


if __name__ == "__main__":
    unittest.main()
