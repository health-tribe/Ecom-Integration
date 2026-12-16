from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from datetime import datetime, timedelta, timezone
import unittest
from uuid import uuid4

from repositories.profiles import _get_connection
from repositories.running import RunningSessionConflictError
from schemas.running import GPSPoint, RunningCompleteRequest, RunningStartRequest
from services.running_service import (
    abort_running_session,
    complete_running_session,
    get_running_session_details,
    start_running_session,
)


def _pt(
    seq: int,
    lat: float,
    lon: float,
    recorded_at: datetime,
    *,
    accuracy: float = 5.0,
    segment: int = 0,
) -> GPSPoint:
    return GPSPoint(
        sequence_number=seq,
        segment_index=segment,
        latitude=lat,
        longitude=lon,
        accuracy_metres=accuracy,
        recorded_at=recorded_at,
    )


def _sample_points(
    base_time: datetime,
    *,
    count: int = 4,
    step_seconds: int = 10,
    lat_step: float = 0.00045,
    lon_jitter: float = 0.0,
) -> list[GPSPoint]:
    return [
        _pt(
            i,
            12.9716 + i * lat_step,
            77.5946 + (lon_jitter if i % 2 else 0.0),
            base_time + timedelta(seconds=i * step_seconds),
        )
        for i in range(count)
    ]


class RunningIntegrityTests(unittest.TestCase):
    def setUp(self) -> None:
        self.user_ids: list[str] = []
        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT COUNT(*) FROM public.running_sessions")
                self.baseline_session_count = cur.fetchone()[0]
        self.user_id = self._create_synthetic_user()
        self.other_user_id = self._create_synthetic_user()

    def tearDown(self) -> None:
        with closing(_get_connection()) as conn:
            with conn:
                with conn.cursor() as cur:
                    if self.user_ids:
                        cur.execute(
                            "DELETE FROM auth.users WHERE id = ANY(%s::uuid[])",
                            (self.user_ids,),
                        )
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT COUNT(*) FROM public.running_sessions WHERE user_id = ANY(%s::uuid[])",
                    (self.user_ids,),
                )
                self.assertEqual(cur.fetchone()[0], 0)
                cur.execute("SELECT COUNT(*) FROM public.running_sessions")
                self.assertEqual(cur.fetchone()[0], self.baseline_session_count)

    def _create_synthetic_user(self) -> str:
        uid = str(uuid4())
        self.user_ids.append(uid)
        with closing(_get_connection()) as conn:
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        INSERT INTO auth.users (id, email)
                        VALUES (%s, %s)
                        """,
                        (uid, f"running-test-{uid}@example.invalid"),
                    )
        return uid

    def test_01_valid_run_idempotency_and_payload_conflict(self) -> None:
        t0 = datetime.now(timezone.utc) - timedelta(hours=2)
        pts = _sample_points(t0)
        cid = uuid4()
        start_res = start_running_session(
            self.user_id,
            RunningStartRequest(client_session_id=cid, started_at=t0),
        )
        self.assertEqual(start_res.status, "ACTIVE")

        req = RunningCompleteRequest(
            client_session_id=cid,
            started_at=t0,
            ended_at=t0 + timedelta(seconds=30),
            points=pts,
        )
        res1 = complete_running_session(self.user_id, req)
        self.assertEqual(res1.status, "COMPLETED")
        self.assertEqual(res1.validation_status, "ACCEPTED")
        self.assertGreater(res1.distance_metres, 100.0)

        # Same client_session_id + identical payload -> idempotent return
        res2 = complete_running_session(self.user_id, req)
        self.assertEqual(res2.session_id, res1.session_id)
        self.assertEqual(res2.distance_metres, res1.distance_metres)

        # Same client_session_id + different payload -> 409 conflict
        bad_req = RunningCompleteRequest(
            client_session_id=cid,
            started_at=t0,
            ended_at=t0 + timedelta(seconds=35),
            points=_sample_points(t0, lat_step=0.0005),
        )
        with self.assertRaises(RunningSessionConflictError):
            complete_running_session(self.user_id, bad_req)

    def test_02_gps_replay_blocked_and_genuine_repeated_route_allowed(self) -> None:
        t0 = datetime.now(timezone.utc) - timedelta(hours=5)
        pts = _sample_points(t0)
        complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t0,
                ended_at=t0 + timedelta(seconds=30),
                points=pts,
            ),
        )

        # Timestamp-shifted replay (+1h) under a new client_session_id must fail
        shift = timedelta(hours=1)
        shifted_pts = [
            _pt(p.sequence_number, p.latitude, p.longitude, p.recorded_at + shift)
            for p in pts
        ]
        with self.assertRaises(RunningSessionConflictError):
            complete_running_session(
                self.user_id,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=t0 + shift,
                    ended_at=t0 + shift + timedelta(seconds=30),
                    points=shifted_pts,
                ),
            )

        # Same trace by a different user is allowed
        other_res = complete_running_session(
            self.other_user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t0 + shift,
                ended_at=t0 + shift + timedelta(seconds=30),
                points=shifted_pts,
            ),
        )
        self.assertEqual(other_res.validation_status, "ACCEPTED")

        # Genuine repeated run on same park loop with realistic ~4m GPS jitter is allowed
        t2 = t0 + timedelta(hours=2)
        repeated_pts = _sample_points(t2, lon_jitter=0.00004)
        rep_res = complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t2,
                ended_at=t2 + timedelta(seconds=30),
                points=repeated_pts,
            ),
        )
        self.assertEqual(rep_res.validation_status, "ACCEPTED")

    def test_03_overlapping_sessions_blocked_and_back_to_back_allowed(self) -> None:
        t0 = datetime.now(timezone.utc) - timedelta(hours=4)
        t_end = t0 + timedelta(minutes=10)
        first = complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t0,
                ended_at=t_end,
                points=_sample_points(t0, count=10, step_seconds=10),
            ),
        )
        self.assertEqual(first.validation_status, "ACCEPTED")

        # /start inside completed window -> 409
        with self.assertRaises(RunningSessionConflictError):
            start_running_session(
                self.user_id,
                RunningStartRequest(
                    client_session_id=uuid4(),
                    started_at=t0 + timedelta(minutes=5),
                ),
            )

        # Partial overlap completion -> 409
        with self.assertRaises(RunningSessionConflictError):
            complete_running_session(
                self.user_id,
                RunningCompleteRequest(
                    client_session_id=uuid4(),
                    started_at=t0 + timedelta(minutes=5),
                    ended_at=t_end + timedelta(minutes=5),
                    points=_sample_points(t0 + timedelta(minutes=5), lon_jitter=0.00005),
                ),
            )

        # Exact back-to-back session (started_at == previous ended_at) -> ACCEPTED
        b2b = complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t_end,
                ended_at=t_end + timedelta(minutes=1),
                points=_sample_points(t_end, lon_jitter=0.00006),
            ),
        )
        self.assertEqual(b2b.validation_status, "ACCEPTED")

        # Concurrent overlapping completions -> exactly 1 ACCEPTED, 1 RunningSessionConflictError
        tc = t_end + timedelta(minutes=10)
        req_a = RunningCompleteRequest(
            client_session_id=uuid4(),
            started_at=tc,
            ended_at=tc + timedelta(minutes=2),
            points=_sample_points(tc, lon_jitter=0.00007),
        )
        req_b = RunningCompleteRequest(
            client_session_id=uuid4(),
            started_at=tc + timedelta(seconds=30),
            ended_at=tc + timedelta(minutes=3),
            points=_sample_points(tc + timedelta(seconds=30), lon_jitter=0.00008),
        )

        def _submit(r: RunningCompleteRequest):
            try:
                return ("OK", complete_running_session(self.user_id, r).validation_status)
            except RunningSessionConflictError:
                return ("CONFLICT", None)

        with ThreadPoolExecutor(max_workers=2) as pool:
            outcomes = list(pool.map(_submit, [req_a, req_b]))
        self.assertEqual(sorted(o[0] for o in outcomes), ["CONFLICT", "OK"])

    def test_04_route_discontinuities_and_abort_lock(self) -> None:
        t0 = datetime.now(timezone.utc) - timedelta(hours=3)

        # 1. Anchor-reset bypass prevented: low-accuracy point does NOT reset anchor
        pts_anchor_bypass = [
            _pt(0, 12.9716, 77.5946, t0),
            _pt(1, 12.9720, 77.5946, t0 + timedelta(seconds=10)),
            _pt(2, 12.9721, 77.5946, t0 + timedelta(seconds=15), accuracy=80.0),
            # 2 km jump in 5s from point 1 -> must be caught as UNREALISTIC_SPEED
            _pt(3, 12.9900, 77.5946, t0 + timedelta(seconds=20)),
        ]
        res_anchor = complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t0,
                ended_at=t0 + timedelta(seconds=20),
                points=pts_anchor_bypass,
            ),
        )
        details_anchor = get_running_session_details(self.user_id, res_anchor.session_id)
        self.assertEqual(details_anchor["points"][2]["rejection_reason"], "LOW_GPS_ACCURACY")
        self.assertEqual(details_anchor["points"][3]["rejection_reason"], "UNREALISTIC_SPEED")

        # 2. Same-segment GPS gap with teleport speed (>10 m/s) -> session REJECTED
        t1 = t0 + timedelta(minutes=10)
        pts_teleport = [
            _pt(0, 12.9716, 77.5946, t1),
            _pt(1, 12.9720, 77.5946, t1 + timedelta(seconds=10)),
            # 50s gap but ~2.2 km jump (~44 m/s) -> DISCONTINUITY_TELEPORT
            _pt(2, 12.9920, 77.5946, t1 + timedelta(seconds=60)),
        ]
        res_tp = complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t1,
                ended_at=t1 + timedelta(seconds=60),
                points=pts_teleport,
            ),
        )
        self.assertEqual(res_tp.validation_status, "REJECTED")
        self.assertEqual(res_tp.distance_metres, 0.0)

        # 3. Normal signal-loss gap (<=10 m/s) + pause/resume segment_index -> ACCEPTED with markers
        t2 = t0 + timedelta(minutes=20)
        pts_breaks = [
            _pt(0, 12.9716, 77.5946, t2, segment=0),
            _pt(1, 12.9720, 77.5946, t2 + timedelta(seconds=10), segment=0),
            # 50s gap, ~55m away (~1.1 m/s) -> GPS_GAP
            _pt(2, 12.9725, 77.5946, t2 + timedelta(seconds=60), segment=0),
            # Pause/resume -> SEGMENT_CHANGE
            _pt(3, 12.9730, 77.5946, t2 + timedelta(seconds=90), segment=1),
            _pt(4, 12.9734, 77.5946, t2 + timedelta(seconds=100), segment=1),
        ]
        res_ok = complete_running_session(
            self.user_id,
            RunningCompleteRequest(
                client_session_id=uuid4(),
                started_at=t2,
                ended_at=t2 + timedelta(seconds=100),
                total_paused_seconds=20,
                points=pts_breaks,
            ),
        )
        self.assertEqual(res_ok.validation_status, "ACCEPTED")
        with closing(_get_connection()) as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "SELECT validation_details, route_fingerprint FROM public.running_sessions WHERE id = %s",
                    (str(res_ok.session_id),),
                )
                vd, fp = cur.fetchone()
        self.assertEqual(vd["gap_breaks"], 1)
        self.assertEqual(vd["segment_breaks"], 1)
        self.assertEqual(vd["teleport_breaks"], 0)
        self.assertIsNotNone(fp)

        # 4. Abort path works under user lock
        t3 = t0 + timedelta(minutes=30)
        s_ab = start_running_session(
            self.user_id,
            RunningStartRequest(client_session_id=uuid4(), started_at=t3),
        )
        aborted = abort_running_session(self.user_id, s_ab.session_id)
        self.assertEqual(aborted.status, "ABORTED")
        self.assertEqual(aborted.validation_status, "REJECTED")


if __name__ == "__main__":
    unittest.main()
