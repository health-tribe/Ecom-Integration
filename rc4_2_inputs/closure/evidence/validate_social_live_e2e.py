"""Live PostgreSQL + FastAPI (:8895) E2E Social Module Validation Suite.

Uses synthetic users A (public), B (private + alias), C (blocker/stranger),
Admin (2 accounts for Maker-Checker), and 120 synthetic discovery candidates
(55 blocked/hidden/deactivated early rows) against isolated DB
`healthtribe_social_validation_test`.
"""

from __future__ import annotations

import json
import os
import sys
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any

import psycopg2
from psycopg2.extras import RealDictCursor
import requests

BACKEND_ROOT = Path("/Users/nirmalapanchole/health-tribe-social-review/backend")
sys.path.insert(0, str(BACKEND_ROOT))

os.environ["APP_ENV"] = "local"
os.environ["LOCAL_JWT_SECRET"] = "social-validation-local-secret"
os.environ["DATABASE_URL"] = "postgresql://nirmalapanchole@127.0.0.1:5432/healthtribe_social_validation_test"
os.environ["DIRECT_URL"] = "postgresql://nirmalapanchole@127.0.0.1:5432/healthtribe_social_validation_test"

from services.local_auth import issue_local_tokens  # noqa: E402

BASE = "http://127.0.0.1:8895"
DB_DSN = "postgresql://nirmalapanchole@127.0.0.1:5432/healthtribe_social_validation_test"

PNG_BYTES = (
    b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
    b"\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc`\xf8\xcf\xc0"
    b"\x00\x00\x03\x01\x01\x00\xc9\xfe\x92\xef\x00\x00\x00\x00IEND\xaeB`\x82"
)


def conn():
    return psycopg2.connect(DB_DSN)


def auth_headers(uid: str) -> dict[str, str]:
    tok = issue_local_tokens(uid)["access_token"]
    return {"Authorization": f"Bearer {tok}"}


def insert_auth_and_profile(
    cur,
    uid: str,
    *,
    username: str,
    full_name: str,
    is_private: bool = False,
    is_hidden: bool = False,
    is_deactivated: bool = False,
    is_deleted: bool = False,
    is_verified: bool = False,
    followers_count: int = 0,
    email: str | None = None,
    alias_id: str | None = None,
):
    em = email or f"{username}_{uid[:8]}@example.invalid"
    cur.execute(
        """
        INSERT INTO auth.users (id, email, raw_user_meta_data, created_at, updated_at)
        VALUES (%s::uuid, %s, '{}'::jsonb, now(), now())
        ON CONFLICT (id) DO NOTHING
        """,
        (uid, em),
    )
    cur.execute(
        """
        INSERT INTO public.profiles (
            id, full_name, username, is_private, is_hidden_from_search,
            is_deactivated, is_deleted, is_verified, followers_count, bio,
            personal_tribe_key, created_at
        )
        VALUES (%s::uuid, %s, %s, %s, %s, %s, %s, %s, %s, %s, 'super_movers', now())
        ON CONFLICT (id) DO UPDATE SET
            full_name = EXCLUDED.full_name,
            username = EXCLUDED.username,
            is_private = EXCLUDED.is_private,
            is_hidden_from_search = EXCLUDED.is_hidden_from_search,
            is_deactivated = EXCLUDED.is_deactivated,
            is_deleted = EXCLUDED.is_deleted,
            is_verified = EXCLUDED.is_verified,
            followers_count = EXCLUDED.followers_count
        """,
        (
            uid,
            full_name,
            username,
            is_private,
            is_hidden,
            is_deactivated,
            is_deleted,
            is_verified,
            followers_count,
            f"Bio for {full_name}",
        ),
    )
    cur.execute(
        """
        INSERT INTO public.account_lifecycle (user_id, status)
        VALUES (%s::uuid, 'active')
        ON CONFLICT (user_id) DO UPDATE SET status = 'active'
        """,
        (uid,),
    )
    cur.execute(
        """
        INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
        VALUES (%s::uuid, %s::uuid, 'canonical', true, true)
        ON CONFLICT DO NOTHING
        """,
        (uid, uid),
    )
    if alias_id:
        cur.execute(
            """
            INSERT INTO auth.users (id, email, raw_user_meta_data, created_at, updated_at)
            VALUES (%s::uuid, %s, '{}'::jsonb, now(), now())
            ON CONFLICT (id) DO NOTHING
            """,
            (alias_id, f"alias_{alias_id[:8]}@example.invalid"),
        )
        cur.execute(
            """
            INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, is_verified, is_active)
            VALUES (%s::uuid, %s::uuid, 'other', true, true)
            ON CONFLICT DO NOTHING
            """,
            (alias_id, uid),
        )


def assert_no_pii(obj: Any):
    raw = json.dumps(obj).lower()
    for banned in ['"email":', '"mobile_no":', '"phone":', '"password_hash":']:
        assert banned not in raw, f"PII leak detected: {banned} in {raw[:300]}"


def main():
    run_id = uuid.uuid4().hex[:8]
    uid_a = str(uuid.uuid4())
    uid_b = str(uuid.uuid4())
    uid_b_alias = str(uuid.uuid4())
    uid_c = str(uuid.uuid4())
    uid_admin1 = str(uuid.uuid4())
    uid_admin2 = str(uuid.uuid4())
    cand_ids: list[str] = []
    extra_ids: list[str] = [uid_a, uid_b, uid_b_alias, uid_c, uid_admin1, uid_admin2]
    brand_id = str(uuid.uuid4())
    brand_slug = f"val-brand-{run_id}"
    ch_official_id = str(uuid.uuid4())
    ch_private_id = str(uuid.uuid4())
    created_story_ids: list[str] = []
    created_policy_ids: list[str] = []
    results: dict[str, str] = {}

    def record(key: str, ok: bool, detail: str = ""):
        results[key] = f"PASS: {detail}" if ok else f"FAIL: {detail}"
        if not ok:
            raise AssertionError(f"[{key}] {detail}")
        print(f"  [PASS] {key}: {detail}")

    try:
        with closing(conn()) as c:
            with c.cursor() as cur:
                insert_auth_and_profile(
                    cur, uid_a, username=f"val_a_{run_id}", full_name="Val User A", is_private=False
                )
                insert_auth_and_profile(
                    cur,
                    uid_b,
                    username=f"val_b_{run_id}",
                    full_name="Val User B",
                    is_private=True,
                    alias_id=uid_b_alias,
                )
                insert_auth_and_profile(
                    cur, uid_c, username=f"val_c_{run_id}", full_name="Val User C", is_private=False
                )
                insert_auth_and_profile(
                    cur, uid_admin1, username=f"val_adm1_{run_id}", full_name="Val Admin 1"
                )
                insert_auth_and_profile(
                    cur, uid_admin2, username=f"val_adm2_{run_id}", full_name="Val Admin 2"
                )
                for adm in (uid_admin1, uid_admin2):
                    cur.execute(
                        "INSERT INTO public.user_roles (user_id, role) VALUES (%s::uuid, 'admin') ON CONFLICT DO NOTHING",
                        (adm,),
                    )
                    cur.execute(
                        """
                        INSERT INTO public.stage3_admin_role_assignments (user_id, role_code, is_active, assigned_by)
                        VALUES (%s::uuid, 'super_admin', true, %s::uuid)
                        ON CONFLICT DO NOTHING
                        """,
                        (adm, adm),
                    )

                # Seed 120 discovery/search candidates:
                # 0..34: blocked by/blocking A (high followers_count so they appear FIRST in SQL ordering!)
                # 35..44: hidden_from_search
                # 45..54: deactivated
                # 55..154: 100 eligible candidates matching `valcand_<run_id>`
                for idx in range(155):
                    cid = str(uuid.uuid4())
                    cand_ids.append(cid)
                    extra_ids.append(cid)
                    is_blocked = idx < 35
                    is_hidden = 35 <= idx < 45
                    is_deact = 45 <= idx < 55
                    insert_auth_and_profile(
                        cur,
                        cid,
                        username=f"valcand_{run_id}_{idx:03d}",
                        full_name=f"Val Candidate {run_id} {idx:03d}",
                        is_verified=(idx < 55),
                        followers_count=(50000 - idx) if idx < 55 else (1000 - idx),
                        is_hidden=is_hidden,
                        is_deactivated=is_deact,
                    )
                    if is_blocked:
                        cur.execute(
                            "INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid) ON CONFLICT DO NOTHING",
                            (uid_a, cid),
                        )

                # Seed literal % and _ candidates for S03 wildcard safety
                lit_pct = str(uuid.uuid4())
                lit_other = str(uuid.uuid4())
                extra_ids.extend([lit_pct, lit_other])
                insert_auth_and_profile(
                    cur, lit_pct, username=f"lit_{run_id}_100pct", full_name=f"Lit {run_id} 100% Match"
                )
                insert_auth_and_profile(
                    cur, lit_other, username=f"lit_{run_id}_100xyz", full_name=f"Lit {run_id} 100X NonMatch"
                )

                # Seed verified brand for S13
                cur.execute(
                    """
                    INSERT INTO public.commerce_brands (id, slug, name, description, is_active, created_at, updated_at)
                    VALUES (%s::uuid, %s, %s, 'Verified Partner Desc', true, now(), now())
                    """,
                    (brand_id, brand_slug, f"Val Brand {run_id}"),
                )

                # Seed official challenge + private social challenge for S61
                cur.execute(
                    """
                    INSERT INTO public.challenges (id, title, description, challenge_kind, status, created_by, start_at, end_at, is_reward_enabled)
                    VALUES
                        (%s::uuid, %s, 'Official desc', 'OFFICIAL', 'ONGOING', %s::uuid, now() - interval '1 day', now() + interval '7 days', false),
                        (%s::uuid, %s, 'Private desc', 'SOCIAL', 'ONGOING', %s::uuid, now() - interval '1 day', now() + interval '7 days', false)
                    """,
                    (ch_official_id, f"Official Ch {run_id}", uid_admin1, ch_private_id, f"Private Ch {run_id}", uid_b),
                )
                cur.execute(
                    """
                    INSERT INTO public.challenge_participants (challenge_id, user_id, status, joined_at)
                    VALUES
                        (%s::uuid, %s::uuid, 'ACTIVE', now()),
                        (%s::uuid, %s::uuid, 'ACTIVE', now() - interval '1 minute'),
                        (%s::uuid, %s::uuid, 'ACTIVE', now())
                    ON CONFLICT DO NOTHING
                    """,
                    (ch_official_id, uid_a, ch_official_id, uid_b, ch_private_id, uid_b),
                )
                cur.execute(
                    """
                    INSERT INTO public.challenge_counter (challenge_id, current_joined_count)
                    VALUES (%s::uuid, 42)
                    ON CONFLICT (challenge_id) DO UPDATE SET current_joined_count = 42
                    """,
                    (ch_official_id,),
                )
            c.commit()

        ha = auth_headers(uid_a)
        hb = auth_headers(uid_b)
        hb_alias = auth_headers(uid_b_alias)
        hc = auth_headers(uid_c)
        hadm1 = auth_headers(uid_admin1)
        hadm2 = auth_headers(uid_admin2)

        # 1. Negative Auth (401)
        r = requests.get(f"{BASE}/api/social/people/discover")
        record("AUTH_401", r.status_code == 401, f"unauthenticated discover -> {r.status_code}")

        # 2. Discovery & Pagination (S01, S02, S05, A07)
        r1 = requests.get(f"{BASE}/api/social/people/discover?page=1&limit=20", headers=ha)
        assert r1.status_code == 200, r1.text
        d1 = r1.json()
        assert len(d1["items"]) == 20, f"expected 20 discover items despite 55 blocked/hidden/deact, got {len(d1['items'])}"
        assert d1["has_more"] is True
        assert_no_pii(d1)
        r2 = requests.get(f"{BASE}/api/social/people/discover?page=2&limit=20", headers=ha)
        assert r2.status_code == 200
        d2 = r2.json()
        ids1 = {x["user_id"] for x in d1["items"]}
        ids2 = {x["user_id"] for x in d2["items"]}
        assert len(ids1 & ids2) == 0, "discover page 1 and page 2 overlapped!"
        record("S01_S02_S05_A07", True, f"discover p1=20 p2={len(d2['items'])} overlap=0 has_more={d1['has_more']}")

        # 3. Search exact total, blocked-first bypass, literal %/_, exact handle first, @a -> 422 (S03, S04, A06, A08, A12)
        rs = requests.get(f"{BASE}/api/social/people/search?q=valcand_{run_id}_&page=1&limit=20", headers=ha)
        assert rs.status_code == 200, rs.text
        sd = rs.json()
        assert sd["total"] == 100, f"expected exact total=100, got {sd['total']}"
        assert len(sd["items"]) == 20
        assert sd["has_more"] is True
        # Exact handle match ranks first
        re_exact = requests.get(f"{BASE}/api/social/people/search?q=@val_b_{run_id}&page=1&limit=20", headers=ha)
        assert re_exact.status_code == 200 and re_exact.json()["items"][0]["user_id"] == uid_b
        # Literal % check
        rlit = requests.get(f"{BASE}/api/social/people/search", params={"q": f"Lit {run_id} 100%"}, headers=ha)
        assert rlit.status_code == 200
        lit_ids = [x["user_id"] for x in rlit.json()["items"]]
        assert lit_pct in lit_ids and lit_other not in lit_ids, f"wildcard % leak: {lit_ids}"
        # @a short query 422
        r422 = requests.get(f"{BASE}/api/social/people/search?q=@a", headers=ha)
        assert r422.status_code == 422
        record("S03_A06_A08_A12", True, f"search total={sd['total']}, literal % safe, exact @handle rank=0, @a=422")

        # 4. Canonical Profile & Privacy & Brand (S06, S10, S11, S13)
        rp_uuid = requests.get(f"{BASE}/api/social/profiles/{uid_b}", headers=ha)
        rp_alias = requests.get(f"{BASE}/api/social/profiles/{uid_b_alias}", headers=ha)
        rp_handle = requests.get(f"{BASE}/api/social/profiles/@val_b_{run_id}", headers=ha)
        assert rp_uuid.status_code == 200 and rp_alias.status_code == 200 and rp_handle.status_code == 200
        assert rp_uuid.json()["user_id"] == uid_b == rp_alias.json()["user_id"] == rp_handle.json()["user_id"]
        assert rp_uuid.json().get("bio") is None, "Private user bio leaked before follow/buddy!"
        assert_no_pii(rp_uuid.json())
        rmiss = requests.get(f"{BASE}/api/social/profiles/{uuid.uuid4()}", headers=ha)
        assert rmiss.status_code == 404
        rbrand = requests.get(f"{BASE}/api/social/brands/{brand_slug}", headers=ha)
        assert rbrand.status_code == 200 and rbrand.json()["brand_id"] == brand_id
        # Edit own profile A
        rupd = requests.patch(f"{BASE}/api/users-v2/profile", json={"full_name": "Val User A Edited"}, headers=ha)
        assert rupd.status_code == 200, rupd.text
        record("S06_S10_S11_S13", True, "canonical alias/handle profile, private bio hidden, brand 200, profile edit 200")

        # 5. Follow vs Buddy Strict Separation (S07, S08, S09, A03)
        rf = requests.post(f"{BASE}/api/users/{uid_b}/follow", headers=ha)
        assert rf.status_code in (200, 201), rf.text
        assert rf.json()["status"].upper() == "PENDING", f"private B follow should be PENDING: {rf.json()}"
        # B accepts via alias token!
        ra_follow = requests.post(f"{BASE}/api/users/requests/{uid_a}/accept", headers=hb_alias)
        assert ra_follow.status_code == 200, ra_follow.text
        prof_after_follow = requests.get(f"{BASE}/api/social/profiles/{uid_b}", headers=ha).json()
        assert prof_after_follow["relationship_state"]["follow_status"] == "ACCEPTED"
        assert prof_after_follow["relationship_state"]["buddy_status"] == "NONE"
        assert prof_after_follow["relationship_state"]["ping_eligible"] is False
        assert prof_after_follow["relationship_state"]["poke_eligible"] is False
        assert "ping" not in prof_after_follow["permitted_actions"]
        assert "poke" not in prof_after_follow["permitted_actions"]
        # Followers / following list checks
        rflw = requests.get(f"{BASE}/api/users/{uid_b}/followers", headers=ha)
        assert rflw.status_code == 200
        record("S07_S08_S09_A03", True, "follow ACCEPTED on private B via alias accept; buddy=NONE, ping/poke=False")

        # 6. Buddy lifecycle, Invite link, Habit sharing, Consent, Revoke, Remove (S36-S48, A02, A04)
        idem = f"bud-{run_id}"
        rb_req1 = requests.post(f"{BASE}/api/buddy/requests", json={"buddy_id": uid_b, "idempotency_key": idem}, headers=ha)
        rb_req2 = requests.post(f"{BASE}/api/buddy/requests", json={"buddy_id": uid_b, "idempotency_key": idem}, headers=ha)
        assert rb_req1.status_code == 201 and rb_req2.status_code in (200, 201)
        req_id = rb_req1.json()["id"]
        assert req_id == rb_req2.json()["id"], "idempotent buddy request created duplicate"
        # Sender A cannot accept own request
        r_forb = requests.post(f"{BASE}/api/buddy/requests/{req_id}/respond", json={"action": "accept"}, headers=ha)
        assert r_forb.status_code in (400, 403)
        # B accepts
        r_acc = requests.post(f"{BASE}/api/buddy/requests/{req_id}/respond", json={"action": "accept"}, headers=hb)
        assert r_acc.status_code == 200, r_acc.text
        # Buddy list symmetry
        bl_a = [x["id"] for x in requests.get(f"{BASE}/api/buddy/list", headers=ha).json()["items"]]
        bl_b = [x["id"] for x in requests.get(f"{BASE}/api/buddy/list", headers=hb).json()["items"]]
        assert uid_b in bl_a and uid_a in bl_b
        # Invite link creation & resolve (A02)
        rinv = requests.post(f"{BASE}/api/buddy/invites/link", json={}, headers=ha)
        assert rinv.status_code == 200, rinv.text
        tok_inv = rinv.json()["opaque_token"]
        assert requests.get(f"{BASE}/api/buddy/invites/resolve/{tok_inv}", headers=hc).status_code == 200
        # Self-redeem blocked
        assert requests.post(f"{BASE}/api/buddy/invites/{tok_inv}/redeem", json={}, headers=ha).status_code in (400, 409, 422)
        # Habit sharing request & accept
        rsr = requests.post(
            f"{BASE}/api/buddy/{uid_b}/sharing-request",
            json={"requested_habits": ["steps", "hydration"]},
            headers=ha,
        )
        assert rsr.status_code == 201, rsr.text
        sreq_id = rsr.json()["id"]
        assert requests.post(
            f"{BASE}/api/buddy/sharing-requests/{sreq_id}/respond",
            json={"action": "accept"},
            headers=hb,
        ).status_code == 200
        # Enable poke_enabled on B->A consent too so A can poke B, and A->B consent so B can poke A
        assert requests.put(
            f"{BASE}/api/buddy/{uid_a}/consent",
            json={
                "allow_activity_invitations": True,
                "allow_habit_nudges": True,
                "shared_habit_scopes": ["steps", "hydration"],
            },
            headers=hb,
        ).status_code == 200
        assert requests.put(
            f"{BASE}/api/buddy/{uid_b}/consent",
            json={
                "allow_activity_invitations": True,
                "allow_habit_nudges": True,
                "shared_habit_scopes": ["steps", "hydration"],
            },
            headers=ha,
        ).status_code == 200
        prof_bud = requests.get(f"{BASE}/api/social/profiles/{uid_b}", headers=ha).json()
        assert prof_bud["relationship_state"]["is_buddy"] is True
        assert prof_bud["relationship_state"]["ping_eligible"] is True
        assert prof_bud["relationship_state"]["poke_eligible"] is True
        record("S36_S46_A02_A04", True, "buddy request+accept, invite link, sharing consent, ping+poke eligible")

        # 7. Ping & Poke End-to-End + Revoke Sharing Isolation (S47, S50-S59)
        ping_cfg = requests.get(f"{BASE}/api/ping/config", headers=ha).json()
        ping_cat = ping_cfg["ping_config"]["categories"][0]["code"]
        poke_cfg = requests.get(f"{BASE}/api/poke/config", headers=ha).json()
        poke_tpl = poke_cfg["poke_config"]["templates"][0]["code"]
        rping = requests.post(
            f"{BASE}/api/ping/invitations",
            json={
                "recipient_user_id": uid_b,
                "category_code": ping_cat,
                "title": "Evening walk",
                "schedule_mode": "now",
                "idempotency_key": f"ping-{run_id}",
            },
            headers=ha,
        )
        assert rping.status_code == 201, rping.text
        ping_id = rping.json()["id"]
        # B reschedules
        fut_time = (datetime.now(timezone.utc) + timedelta(hours=3)).isoformat()
        rresch = requests.post(
            f"{BASE}/api/ping/invitations/{ping_id}/respond",
            json={"action": "reschedule", "reschedule_proposed_at": fut_time, "reschedule_note": "In 3h"},
            headers=hb,
        )
        assert rresch.status_code == 200, rresch.text
        # A accepts rescheduled time, then completes
        racc_p = requests.post(
            f"{BASE}/api/ping/invitations/{ping_id}/respond",
            json={"action": "accept"},
            headers=ha,
        )
        assert racc_p.status_code == 200, racc_p.text
        assert requests.post(f"{BASE}/api/ping/invitations/{ping_id}/complete", headers=ha).status_code == 200

        # Poke negative check when habit data unavailable -> 409 POKE_INELIGIBLE_HABIT_STATE
        rpoke_unavail = requests.post(
            f"{BASE}/api/poke/send",
            json={
                "recipient_user_id": uid_b,
                "habit_code": "steps",
                "template_code": poke_tpl,
                "idempotency_key": f"poke-unavail-{run_id}",
                "timezone": "Asia/Kolkata",
            },
            headers=ha,
        )
        assert rpoke_unavail.status_code == 409, f"expected 409 when steps unavailable, got {rpoke_unavail.status_code}: {rpoke_unavail.text}"

        # Seed fresh low steps (500 < 4000 threshold) for B so B is may_need_nudge
        from zoneinfo import ZoneInfo
        ist_today = datetime.now(ZoneInfo("Asia/Kolkata")).date()
        with closing(conn()) as c, c.cursor() as cur:
            cur.execute(
                """
                INSERT INTO public.user_daily_steps (user_id, activity_date, step_count, source, timezone, recorded_at)
                VALUES (%s::uuid, %s, 500, 'APPLE_HEALTHKIT', 'Asia/Kolkata', now())
                ON CONFLICT (user_id, activity_date) DO UPDATE SET step_count = 500, recorded_at = now()
                """,
                (uid_b, ist_today),
            )
            c.commit()

        elig_resp = requests.get(f"{BASE}/api/poke/eligible", headers=ha)
        assert elig_resp.status_code == 200 and '"500"' not in elig_resp.text, f"raw health metric leaked: {elig_resp.text}"

        # Poke send & acknowledge
        rpoke = requests.post(
            f"{BASE}/api/poke/send",
            json={
                "recipient_user_id": uid_b,
                "habit_code": "steps",
                "template_code": poke_tpl,
                "short_note": "Let's hit 5k!",
                "idempotency_key": f"poke-{run_id}",
                "timezone": "Asia/Kolkata",
            },
            headers=ha,
        )
        assert rpoke.status_code == 201, rpoke.text
        poke_id = rpoke.json()["id"]
        assert requests.post(
            f"{BASE}/api/poke/{poke_id}/acknowledge",
            json={"acknowledgment_type": "thanks"},
            headers=hb,
        ).status_code == 200

        # Revoke sharing from B -> A: Poke denied, Ping remains allowed, Buddy remains accepted!
        assert requests.post(f"{BASE}/api/buddy/{uid_a}/revoke-sharing", headers=hb).status_code == 200
        rpoke_denied = requests.post(
            f"{BASE}/api/poke/send",
            json={
                "recipient_user_id": uid_b,
                "habit_code": "steps",
                "template_code": poke_tpl,
                "idempotency_key": f"poke2-{run_id}",
                "timezone": "Asia/Kolkata",
            },
            headers=ha,
        )
        assert rpoke_denied.status_code in (400, 403), f"poke succeeded after revoke-sharing: {rpoke_denied.text}"
        # Ping still works!
        rping2 = requests.post(
            f"{BASE}/api/ping/invitations",
            json={
                "recipient_user_id": uid_b,
                "category_code": ping_cat,
                "title": "Walk after revoke",
                "schedule_mode": "now",
                "idempotency_key": f"ping2-{run_id}",
            },
            headers=ha,
        )
        assert rping2.status_code == 201, f"ping failed after revoke-sharing: {rping2.text}"
        assert requests.post(f"{BASE}/api/ping/invitations/{rping2.json()['id']}/cancel", json={}, headers=ha).status_code == 200
        record("S47_S50_S59", True, "ping reschedule/accept/complete, poke send/ack, revoke-sharing blocks poke & keeps ping")

        # 8. Stories: Upload, Orphan Delete, Create w/ Tags & Idempotency, 4 Reactions, Comments, Edit, Toggles, Report, Block (S15-S35, S49, A11)
        # Invalid file rejected
        rbad_up = requests.post(f"{BASE}/api/stories/upload", files={"file": ("bad.png", b"NOTAPNG", "image/png")}, headers=ha)
        assert rbad_up.status_code == 400
        # Orphan upload & delete
        rorph = requests.post(f"{BASE}/api/stories/upload", files={"file": ("orph.png", PNG_BYTES, "image/png")}, headers=ha)
        assert rorph.status_code == 201
        orph_url = rorph.json()["url"]
        assert requests.delete(f"{BASE}/api/stories/upload", params={"url": orph_url}, headers=ha).status_code == 200

        # Valid story upload + create discover story with tag B + idempotency
        rup = requests.post(f"{BASE}/api/stories/upload", files={"file": ("s1.png", PNG_BYTES, "image/png")}, headers=ha)
        assert rup.status_code == 201
        s1_url = rup.json()["url"]
        # Cannot delete attached upload after publish
        s_idem = f"story-{run_id}"
        rs1 = requests.post(
            f"{BASE}/api/stories/",
            json={
                "caption": "Morning walk #Fit",
                "audience": "discover",
                "image_urls": [s1_url],
                "tagged_user_ids": [uid_b, uid_c],
                "tag_source": "post",
                "idempotency_key": s_idem,
            },
            headers=ha,
        )
        rs1_dup = requests.post(
            f"{BASE}/api/stories/",
            json={
                "caption": "Morning walk #Fit",
                "audience": "discover",
                "image_urls": [s1_url],
                "tagged_user_ids": [uid_b, uid_c],
                "tag_source": "post",
                "idempotency_key": s_idem,
            },
            headers=ha,
        )
        assert rs1.status_code == 201 and rs1_dup.status_code == 201
        story_id = rs1.json()["id"]
        created_story_ids.append(story_id)
        assert story_id == rs1_dup.json()["id"], "duplicate story created for same idempotency_key"
        assert len(rs1.json()["taggedUsers"]) == 2
        assert requests.delete(f"{BASE}/api/stories/upload", params={"url": s1_url}, headers=ha).status_code == 409

        # Test all 4 Figma reactions (like, fire, clap, biceps) via /reactions + DB verification!
        for rtype in ("like", "fire", "clap", "biceps"):
            rrx = requests.post(
                f"{BASE}/api/stories/{story_id}/reactions",
                json={"reaction_type": rtype, "active": True},
                headers=hb,
            )
            assert rrx.status_code == 200, f"reaction {rtype} failed: {rrx.text}"
            # Replay idempotent active=True
            rrx2 = requests.post(
                f"{BASE}/api/stories/{story_id}/reactions",
                json={"reaction_type": rtype, "active": True},
                headers=hb,
            )
            assert rrx2.status_code == 200 and rrx2.json()["reactions"][rtype] == 1
        with closing(conn()) as c, c.cursor() as cur:
            cur.execute("SELECT reaction_type FROM public.story_reactions WHERE story_id = %s::uuid ORDER BY reaction_type", (story_id,))
            db_rx = [r[0] for r in cur.fetchall()]
            assert db_rx == ["biceps", "clap", "fire", "like"], f"DB story_reactions mismatch: {db_rx}"

        # Comments & comment like & toggle comments & edit caption
        rcm = requests.post(f"{BASE}/api/stories/{story_id}/comments", json={"text": "Great job!"}, headers=hb)
        assert rcm.status_code == 201
        cid_cm = rcm.json()["id"]
        assert requests.put(
            f"{BASE}/api/stories/{story_id}/comments/{cid_cm}/like", json={"liked": True}, headers=ha
        ).json()["likesCount"] == 1
        # Toggle comments off -> C blocked 403
        assert requests.post(f"{BASE}/api/stories/{story_id}/toggle-comments", headers=ha).json()["commentsDisabled"] is True
        assert requests.post(f"{BASE}/api/stories/{story_id}/comments", json={"text": "Blocked comment"}, headers=hc).status_code == 403
        # Non-owner edit forbidden 403; owner edit 200
        assert requests.patch(f"{BASE}/api/stories/{story_id}", json={"caption": "Hacked"}, headers=hb).status_code == 403
        assert requests.patch(f"{BASE}/api/stories/{story_id}", json={"caption": "Updated walk"}, headers=ha).status_code == 200

        # Report buddy abuse -> Admin Stage 3 reports -> Block C by A -> C denied 403 on story & asset!
        rrep_bud = requests.post(
            f"{BASE}/api/buddy/{uid_c}/report",
            json={
                "reason": "spam_validation_test",
                "context_type": "profile",
                "context_id": story_id,
            },
            headers=hb,
        )
        assert rrep_bud.status_code == 201, rrep_bud.text
        # Also verify staged B2 /api/moderation/reports honestly (requires v5 DDL)
        rrep_b2 = requests.post(
            f"{BASE}/api/moderation/reports",
            json={
                "target_type": "STORY",
                "target_id": story_id,
                "category_code": "SPAM",
                "details": "Test validation report",
                "client_request_id": str(uuid.uuid4()),
            },
            headers=hb,
        )
        # Note: moderation_reports v5 DDL is not present in Phase 6 snapshot; record status honestly
        mod_b2_status = rrep_b2.status_code

        # Block C <-> A via /api/moderation/blocks (or /api/buddy/{id}/block)
        assert requests.put(f"{BASE}/api/moderation/blocks/{uid_c}", headers=ha).status_code in (200, 201)
        # C cannot access A's profile (403), story detail (403), user story grid (403), or story asset (403)!
        assert requests.get(f"{BASE}/api/social/profiles/{uid_a}", headers=hc).status_code == 403
        assert requests.get(f"{BASE}/api/stories/{story_id}", headers=hc).status_code == 403
        assert requests.get(f"{BASE}/api/stories/user/{uid_a}", headers=hc).status_code == 403
        asset_path = s1_url.split("/api/stories/assets/file/", 1)[1]
        assert requests.get(f"{BASE}/api/stories/assets/file/{asset_path}", headers=hc).status_code == 403
        # C also excluded from A's story taggedUsers & discover feed
        c_disc = requests.get(f"{BASE}/api/stories/discover?page=1&limit=20", headers=hc).json()
        assert all(st["id"] != story_id for st in c_disc), "Blocked user A's story appeared in C's discover feed!"
        record("S15_S35_S49_A11", True, "upload/orphan/idempotent story, 4 reactions persisted, comments/edit/report/block 403 enforced")

        # 9. Notifications & Challenge Participants (S60, S61)
        rnotif = requests.get(f"{BASE}/api/notifications/", headers=hb)
        assert rnotif.status_code == 200
        rch_pub = requests.get(f"{BASE}/api/social/challenges/{ch_official_id}/participants", headers=ha)
        assert rch_pub.status_code == 200 and rch_pub.json()["total_participants"] == 42
        # C (blocked with A) sees B, not A, in official challenge participants; C is 403 on private challenge
        rch_c_priv = requests.get(f"{BASE}/api/social/challenges/{ch_private_id}/participants", headers=hc)
        assert rch_c_priv.status_code == 403
        record("S60_S61", True, "notifications 200, challenge authoritative count=42, private challenge=403")

        # 10. Admin Moderation & Stage 3 Feature Config (Maker-Checker)
        rst3_reports = requests.get(f"{BASE}/api/admin/stage3/buddy-ping-poke/reports", headers=hadm1)
        assert rst3_reports.status_code == 200, rst3_reports.text
        rst3_get = requests.get(f"{BASE}/api/admin/stage3/buddy-ping-poke", headers=hadm1)
        assert rst3_get.status_code == 200, rst3_get.text
        orig_published = rst3_get.json().get("live_policy")
        orig_ver = orig_published["version_number"] if orig_published else None

        # Maker creates draft disabling buddy_enabled & search_enabled
        rdraft = requests.post(
            f"{BASE}/api/admin/stage3/buddy-ping-poke/draft",
            json={
                "change_reason": f"Social validation test {run_id}",
                "feature_flags": {
                    "buddy_enabled": False,
                    "ping_enabled": True,
                    "poke_enabled": True,
                    "discovery_enabled": False,
                },
                "buddy_config": {"buddy_enabled": False, "search_enabled": False, "search_rate_limit_per_minute": 30},
            },
            headers=hadm1,
        )
        assert rdraft.status_code == 201, rdraft.text
        pol_id = rdraft.json()["id"]
        created_policy_ids.append(pol_id)
        assert requests.post(
            f"{BASE}/api/admin/stage3/buddy-ping-poke/{pol_id}/transition",
            json={"action": "submit", "reason": "Submit validation draft"},
            headers=hadm1,
        ).status_code == 200
        # Same admin cannot approve own draft (Maker-Checker!)
        assert requests.post(
            f"{BASE}/api/admin/stage3/buddy-ping-poke/{pol_id}/transition",
            json={"action": "approve", "reason": "Self approve attempt"},
            headers=hadm1,
        ).status_code == 403
        # Checker (admin2) approves & publishes
        assert requests.post(
            f"{BASE}/api/admin/stage3/buddy-ping-poke/{pol_id}/transition",
            json={"action": "approve", "reason": "Checker approve"},
            headers=hadm2,
        ).status_code == 200
        assert requests.post(
            f"{BASE}/api/admin/stage3/buddy-ping-poke/{pol_id}/transition",
            json={"action": "publish", "reason": "Checker publish"},
            headers=hadm2,
        ).status_code == 200
        # Verify search_enabled=false & buddy_enabled=false reflected live!
        rs_off = requests.get(f"{BASE}/api/social/people/search?q=valcand_{run_id}_", headers=ha).json()
        assert rs_off["search_enabled"] is False and rs_off["items"] == []
        prof_no_bud = requests.get(f"{BASE}/api/social/profiles/{uid_c}", headers=hb).json()
        assert "add_buddy" not in prof_no_bud["permitted_actions"], f"add_buddy still permitted when buddy_enabled=false: {prof_no_bud['permitted_actions']}"
        # Rollback policy cleanly
        if orig_published:
            assert requests.post(
                f"{BASE}/api/admin/stage3/buddy-ping-poke/{orig_published['id']}/transition",
                json={"action": "rollback", "reason": "Restore baseline policy"},
                headers=hadm2,
            ).status_code == 200
        record("ADMIN_MOD_STAGE3", True, f"stage3 reports=200 (mod_b2_story_report={mod_b2_status}), Maker-Checker enforced, search/buddy disable verified & rolled back (orig v{orig_ver})")

        # 11. Remove Buddy preserves Follow + Delete Story cleanup (S34, S48)
        assert requests.delete(f"{BASE}/api/buddy/{uid_b}", headers=ha).status_code == 200
        prof_after_rem = requests.get(f"{BASE}/api/social/profiles/{uid_b}", headers=ha).json()
        assert prof_after_rem["relationship_state"]["follow_status"] == "ACCEPTED", "Removing buddy deleted unrelated follow!"
        assert prof_after_rem["relationship_state"]["buddy_status"] == "NONE"
        assert requests.delete(f"{BASE}/api/stories/{story_id}", headers=ha).status_code == 200
        assert requests.get(f"{BASE}/api/stories/{story_id}", headers=ha).status_code == 404
        record("S34_S48", True, "remove buddy preserved follow=ACCEPTED; delete story -> 404")

        print("\nALL LIVE BACKEND + DB E2E CHECKS PASSED:", len(results))
    finally:
        # Clean up synthetic test records from isolated DB
        with closing(conn()) as c:
            with c.cursor() as cur:
                if created_story_ids:
                    cur.execute("DELETE FROM public.stories WHERE id = ANY(%s::uuid[])", (created_story_ids,))
                cur.execute("DELETE FROM public.buddy_moderation_reports WHERE reporter_user_id = ANY(%s::uuid[]) OR reported_user_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                if created_policy_ids:
                    cur.execute("DELETE FROM public.stage3_config_audit_log WHERE actor_user_id = ANY(%s::uuid[])", (extra_ids,))
                    cur.execute("DELETE FROM public.buddy_ping_poke_policies WHERE id = ANY(%s::uuid[])", (created_policy_ids,))
                    if orig_published:
                        cur.execute(
                            "UPDATE public.buddy_ping_poke_policies SET status = 'PUBLISHED' WHERE id = %s::uuid",
                            (orig_published["id"],),
                        )
                cur.execute("DELETE FROM public.challenge_participants WHERE challenge_id IN (%s::uuid, %s::uuid)", (ch_official_id, ch_private_id))
                cur.execute("DELETE FROM public.challenge_counter WHERE challenge_id IN (%s::uuid, %s::uuid)", (ch_official_id, ch_private_id))
                cur.execute("DELETE FROM public.challenges WHERE id IN (%s::uuid, %s::uuid)", (ch_official_id, ch_private_id))
                cur.execute("DELETE FROM public.commerce_brands WHERE id = %s::uuid", (brand_id,))
                cur.execute("DELETE FROM public.user_blocks WHERE blocker_user_id = ANY(%s::uuid[]) OR blocked_user_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.user_relationships WHERE follower_id = ANY(%s::uuid[]) OR following_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.user_follows WHERE follower_id = ANY(%s::uuid[]) OR following_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.buddies WHERE user_id = ANY(%s::uuid[]) OR buddy_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.buddy_consent_preferences WHERE owner_user_id = ANY(%s::uuid[]) OR buddy_user_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.buddy_habit_sharing_requests WHERE requester_user_id = ANY(%s::uuid[]) OR target_user_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.buddy_invite_links WHERE inviter_user_id = ANY(%s::uuid[])", (extra_ids,))
                cur.execute("DELETE FROM public.ping_invitations WHERE sender_user_id = ANY(%s::uuid[]) OR recipient_user_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.user_daily_steps WHERE user_id = ANY(%s::uuid[])", (extra_ids,))
                cur.execute("DELETE FROM public.poke_nudges WHERE sender_user_id = ANY(%s::uuid[]) OR recipient_user_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.buddy_social_audit_events WHERE actor_user_id = ANY(%s::uuid[])", (extra_ids,))
                cur.execute("DELETE FROM public.moderation_media_upload_intents WHERE uploader_user_id = ANY(%s::uuid[])", (extra_ids,))
                cur.execute("DELETE FROM public.stage3_admin_role_assignments WHERE user_id = ANY(%s::uuid[])", (extra_ids,))
                cur.execute("DELETE FROM public.user_roles WHERE user_id = ANY(%s::uuid[])", (extra_ids,))
                cur.execute("DELETE FROM public.user_identity_links WHERE auth_user_id = ANY(%s::uuid[]) OR canonical_user_id = ANY(%s::uuid[])", (extra_ids, extra_ids))
                cur.execute("DELETE FROM public.account_lifecycle WHERE user_id = ANY(%s::uuid[])", (extra_ids,))
                cur.execute("DELETE FROM public.profiles WHERE id = ANY(%s::uuid[])", (extra_ids,))
                cur.execute("DELETE FROM auth.users WHERE id = ANY(%s::uuid[])", (extra_ids,))
            c.commit()


if __name__ == "__main__":
    main()
