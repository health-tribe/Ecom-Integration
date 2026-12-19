"""Part 2 adversarial probes against fresh clone healthtribe_audit_disposable_test."""
from __future__ import annotations

import concurrent.futures
import json
import os
import sys
from contextlib import closing
from datetime import datetime, timezone
from uuid import uuid4

BACKEND_ROOT = "/Users/nirmalapanchole/health-tribe-social-review/backend"
sys.path.insert(0, BACKEND_ROOT)

DB_URL = "postgresql://nirmalapanchole@127.0.0.1:5432/healthtribe_audit_disposable_test"
os.environ["DATABASE_URL"] = DB_URL
os.environ["DIRECT_URL"] = DB_URL
os.environ["ENVIRONMENT"] = "test"
os.environ["PUBLIC_API_BASE_URL"] = "http://127.0.0.1:8895"
os.environ["HT_MODERATION_B2_API_ENABLED"] = "1"
os.environ["HT_MODERATION_MUTE_FEED_GUARD"] = "1"
os.environ["HT_MODERATION_CONTENT_READ_GUARD"] = "1"
os.environ["HT_MODERATION_INTERACTION_GUARD"] = "1"

import psycopg2
from fastapi.testclient import TestClient

from auth_deps import get_current_user, get_current_user_optional
from main import app


def get_conn():
    return psycopg2.connect(DB_URL)


def as_user(uid: str | None) -> None:
    app.dependency_overrides.clear()
    if uid is not None:
        app.dependency_overrides[get_current_user] = lambda: uid
        app.dependency_overrides[get_current_user_optional] = lambda: uid


def seed_user(cur, uid: str, name: str, uname: str, *, is_private: bool = False, tribe_key: str | None = None, followers_count: int = 0, created_at=None):
    email = f"{uname}@audit.test"
    phone = f"+9199{abs(hash(uid)) % 10**8:08d}"
    cur.execute("INSERT INTO auth.users (id, email) VALUES (%s::uuid, %s) ON CONFLICT DO NOTHING", (uid, email))
    cur.execute(
        """
        INSERT INTO public.profiles (id, full_name, username, email, mobile_no, is_private, is_hidden_from_search, is_deactivated, is_deleted, followers_count, personal_tribe_key, created_at)
        VALUES (%s::uuid, %s, %s, %s, %s, %s, false, false, false, %s, %s, COALESCE(%s, now()))
        ON CONFLICT (id) DO NOTHING
        """,
        (uid, name, uname, email, phone, is_private, followers_count, tribe_key, created_at),
    )


def main():
    out = {}
    uA, uB, uC, uD, uAlias = [str(uuid4()) for _ in range(5)]
    story_hidden_likes = str(uuid4())
    story_tribe_muted = str(uuid4())
    story_conc = str(uuid4())
    story_friends = str(uuid4())
    with closing(get_conn()) as conn:
        conn.autocommit = True
        with conn.cursor() as cur:
            seed_user(cur, uA, "Audit A2", f"aud2_a_{uA[:6]}", tribe_key="super_movers")
            seed_user(cur, uB, "Audit B2 Blocked", f"aud2_b_{uB[:6]}")
            seed_user(cur, uC, "Audit C2 Muted", f"aud2_c_{uC[:6]}", tribe_key="super_movers")
            seed_user(cur, uD, "Audit D2 Buddy", f"aud2_d_{uD[:6]}")
            seed_user(cur, uAlias, "Audit A2 Alias", f"aud2_al_{uAlias[:6]}")
            cur.execute(
                "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, normalized_identifier, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'email', %s, true, true)",
                (uAlias, uA, f"al_{uAlias[:6]}@audit.test"),
            )
            # Blocked uB sends pending follow request to uA
            cur.execute("INSERT INTO public.user_blocks (blocker_user_id, blocked_user_id) VALUES (%s::uuid, %s::uuid)", (uA, uB))
            cur.execute("INSERT INTO public.user_relationships (follower_id, following_id, status) VALUES (%s::uuid, %s::uuid, 'PENDING')", (uB, uA))
            # uA mutes uC (NOT blocked) and uC posts a SOFT_HIDDEN tribe story
            cur.execute("INSERT INTO public.user_mutes (muter_user_id, muted_user_id) VALUES (%s::uuid, %s::uuid)", (uA, uC))
            cur.execute(
                """
                INSERT INTO public.stories (id, user_id, caption, audience, image_urls, hide_likes, likes_count, clap_count)
                VALUES
                    (%s::uuid, %s::uuid, 'Hidden likes story', 'discover', '[]'::jsonb, true, 5, 0),
                    (%s::uuid, %s::uuid, 'Tribe muted+hidden story', 'discover', '[]'::jsonb, false, 0, 0),
                    (%s::uuid, %s::uuid, 'Concurrent target', 'discover', '[]'::jsonb, false, 0, 0),
                    (%s::uuid, %s::uuid, 'Friends only secret', 'friends', '[]'::jsonb, false, 0, 0)
                """,
                (story_hidden_likes, uA, story_tribe_muted, uC, story_conc, uA, story_friends, uA),
            )
            cur.execute(
                "INSERT INTO public.moderation_content_state (target_type, target_id, owner_user_id, state) VALUES ('STORY', %s::uuid, %s::uuid, 'SOFT_HIDDEN')",
                (story_tribe_muted, uC),
            )
            # uA & uD accepted buddies with asymmetric habit sharing (uA False, uD True; allow_memory_tagging=False)
            cur.execute("INSERT INTO public.buddies (user_id, buddy_id, status) VALUES (%s::uuid, %s::uuid, 'ACCEPTED')", (uA, uD))
            cur.execute(
                """
                INSERT INTO public.buddy_consent_preferences (owner_user_id, buddy_user_id, allow_activity_invitations, allow_habit_nudges, allow_memory_tagging, shared_habit_scopes)
                VALUES
                    (%s::uuid, %s::uuid, true, false, false, '["steps"]'::jsonb),
                    (%s::uuid, %s::uuid, true, true, false, '["steps"]'::jsonb)
                """,
                (uA, uD, uD, uA),
            )

    client = TestClient(app, raise_server_exceptions=False)

    # 1. Blocked pending follow request leaked in /api/users/requests/pending
    as_user(uA)
    r_pend = client.get("/api/users/requests/pending")
    out["1_pending_requests_includes_blocked"] = r_pend.json()

    # 2. Personal tribe stories bypasses user_mutes & moderation_content_state SOFT_HIDDEN
    r_tribe = client.get("/api/tribes/personal/stories")
    out["2_tribe_stories_bypass"] = {
        "status": r_tribe.status_code,
        "contains_muted_soft_hidden_story": any(s["id"] == story_tribe_muted for s in (r_tribe.json() if isinstance(r_tribe.json(), list) else [])),
    }

    # 3. hide_likes=True still exposes non-zero likesCount / reactions to non-owner
    as_user(uD)
    r_hid = client.get(f"/api/stories/{story_hidden_likes}")
    out["3_hide_likes_leaked_to_non_owner"] = {
        k: r_hid.json().get(k) for k in ("isLikesHidden", "likesCount", "fireCount", "clapCount", "bicepsCount", "reactions")
    }

    # 4. Tagging consent (allow_memory_tagging=false) ignored on POST /api/stories/
    as_user(uA)
    r_tag = client.post("/api/stories/", json={
        "caption": "Text story tagging D despite allow_memory_tagging=false",
        "audience": "friends",
        "image_urls": [f"/api/stories/assets/file/{uA}/test.jpg"],
        "tagged_user_ids": [uD],
    })
    out["4_tag_consent_ignored"] = {
        "status": r_tag.status_code,
        "taggedUsers": r_tag.json().get("taggedUsers") if r_tag.status_code in (200, 201) else r_tag.text,
    }

    # 5. Asymmetric habit consent: buddy list shows mutual_habits=["steps"] (OR) while social profile says poke_eligible=False (AND)
    r_blist = client.get("/api/buddy/list")
    r_sprof = client.get(f"/api/social/profiles/{uD}")
    out["5_buddy_list_OR_vs_poke_AND"] = {
        "buddy_list_uD": [b for b in r_blist.json().get("items", []) if b.get("id") == uD],
        "social_profile_rel": r_sprof.json().get("relationship_state") if r_sprof.status_code == 200 else r_sprof.text,
    }

    # 6. Moderation B2 API 500 on valid non-owner report (missing v5 DDL)
    as_user(uD)
    r_rep_disc = client.post("/api/moderation/reports", json={
        "target_type": "STORY",
        "target_id": story_hidden_likes,
        "category_code": "spam",
    })
    r_rep_priv = client.post("/api/moderation/reports", json={
        "target_type": "STORY",
        "target_id": story_friends,
        "category_code": "spam",
    })
    out["6_moderation_500_missing_v5_ddl"] = {
        "discover_story_report_status": r_rep_disc.status_code,
        "discover_story_report_body": r_rep_disc.text[:250],
        "friends_story_by_non_owner_status": r_rep_priv.status_code,
    }

    # 7. Concurrent distinct users clapping same story without row lock -> counter overwrite / desync
    # Also test canonical + alias duplicate in story_reactions!
    with closing(get_conn()) as conn:
        conn.autocommit = True
        with conn.cursor() as cur:
            cur.execute("INSERT INTO public.story_likes (story_id, user_id) VALUES (%s::uuid, %s::uuid), (%s::uuid, %s::uuid)", (story_conc, uA, story_conc, uAlias))
    as_user(uD)
    r_like_after_alias = client.post(f"/api/stories/{story_conc}/reactions", json={"reaction_type": "like", "active": True})

    def clap_as(user_id: str):
        from routers.stories import StoryReactionType, _apply_story_reaction
        return _apply_story_reaction(story_id=story_conc, canonical_user_id=user_id, reaction_type=StoryReactionType.CLAP, active=True)

    u_reactors = [uA, uC, uD]
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as ex:
        conc_res = list(ex.map(clap_as, u_reactors))
    with closing(get_conn()) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT COUNT(*) FROM public.story_reactions WHERE story_id=%s::uuid AND reaction_type='clap'", (story_conc,))
            real_claps = cur.fetchone()[0]
            cur.execute("SELECT clap_count, likes_count FROM public.stories WHERE id=%s::uuid", (story_conc,))
            row_counts = cur.fetchone()
    out["7_canonical_alias_dup_and_concurrent_counters"] = {
        "like_with_alias_row_likesCount": r_like_after_alias.json().get("likesCount"),
        "concurrent_returned_counts": [x.get("count") for x in conc_res],
        "db_actual_story_reactions_clap_rows": real_claps,
        "db_stories_clap_and_likes_count": row_counts,
    }

    # 8. Search total discrepancy when unscanned later page contains duplicate alias profiles
    t_same = datetime(2026, 12, 19, 10, 0, 0, tzinfo=timezone.utc)
    with closing(get_conn()) as conn:
        conn.autocommit = True
        with conn.cursor() as cur:
            for i in range(110):
                seed_user(cur, str(uuid4()), f"audpage member {i:03d}", f"audpage_m_{i:03d}", followers_count=5, created_at=t_same)
            # Put 3 alias pairs with LOWER followers_count=1 so they fall BEYOND the first 100 SQL rows!
            for j in range(3):
                c_id, al_id = str(uuid4()), str(uuid4())
                seed_user(cur, c_id, f"audpage zcanon {j}", f"audpage_zc_{j}", followers_count=1, created_at=t_same)
                seed_user(cur, al_id, f"audpage zalias {j}", f"audpage_za_{j}", followers_count=1, created_at=t_same)
                cur.execute(
                    "INSERT INTO public.user_identity_links (auth_user_id, canonical_user_id, identity_type, normalized_identifier, is_verified, is_active) VALUES (%s::uuid, %s::uuid, 'email', %s, true, true)",
                    (al_id, c_id, f"z_{j}_{al_id[:6]}@audit.test"),
                )
    as_user(uA)
    sp1 = client.get("/api/social/people/search?q=audpage&page=1&limit=20").json()
    sp6 = client.get("/api/social/people/search?q=audpage&page=6&limit=20").json()
    out["8_search_total_drift_with_later_aliases"] = {
        "page1_total": sp1["total"],
        "page6_total": sp6["total"],
        "page1_has_more": sp1["has_more"],
        "page6_has_more": sp6["has_more"],
        "page6_len": len(sp6["items"]),
    }

    print(json.dumps(out, indent=2, default=str))


if __name__ == "__main__":
    main()
