"""Moderation B1 transactional engine; not exposed by API until DB grants and tests pass.

Caller MUST supply trusted canonical UUIDs and a server-validated target/subject mapping.
Do not accept direct client calls to these functions. All SQL in one connection/transaction.
"""
from __future__ import annotations

import json
from uuid import UUID

from psycopg2.extras import RealDictCursor
from repositories.profiles import _get_connection

POST_TYPES = frozenset({"STORY", "TRIBE_POST", "BOARD_POST", "SNAPSHOT"})
CONTENT_TYPES = frozenset({"STORY", "TRIBE_POST", "BOARD_POST", "STORY_COMMENT", "TRIBE_COMMENT", "BOARD_COMMENT", "THOUGHT", "SNAPSHOT", "SNAPSHOT_COMMENT", "REVIEW", "USER_PROFILE", "OTHER_CONTENT"})
DURATIONS = {7: 1, 8: 3, 9: 7}


class ReportIdempotencyConflict(ValueError):
    """A client request ID was reused with a different report payload."""



def _uuid(value):
    return str(UUID(str(value)))


def _event(cur, *, case_id, actor_id, subject_id, entity_type, entity_id, event_type, payload):
    cur.execute("""INSERT INTO public.moderation_audit_log
        (case_id,actor_user_id,subject_user_id,entity_type,entity_id,event_type,new_values)
        VALUES (%s::uuid,%s::uuid,%s::uuid,%s,%s::uuid,%s,%s::jsonb)""",
        (case_id,actor_id,subject_id,entity_type,entity_id,event_type,json.dumps(payload)))


def _outbox(cur, event_type, aggregate_type, aggregate_id, key, payload):
    cur.execute("""INSERT INTO public.moderation_outbox
        (event_type,aggregate_type,aggregate_id,idempotency_key,payload)
        VALUES (%s,%s,%s::uuid,%s,%s::jsonb) ON CONFLICT (idempotency_key) DO NOTHING""",
        (event_type,aggregate_type,aggregate_id,key,json.dumps(payload)))


def decide_case(*, case_id, moderator_id, decision, reason):
    """Decide an already verified moderation case and apply strike ladder atomically.

    Only authenticated moderator API may invoke. This function does not check RBAC.
    Confirmed content must have been identified as violating by human review.
    Returns dict with id, strike_id, active_strikes, restriction_id. Idempotent for same decision.
    """
    case_id, moderator_id = _uuid(case_id), _uuid(moderator_id)
    if decision not in ("CONFIRMED", "DISMISSED", "NO_ACTION"):
        raise ValueError("Unsupported decision")
    if not isinstance(reason, str) or not 2 <= len(reason.strip()) <= 4000:
        raise ValueError("Decision reason length invalid")
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT * FROM public.moderation_cases WHERE id=%s::uuid FOR UPDATE", (case_id,))
            case = cur.fetchone()
            if not case:
                raise ValueError("Case not found")
            if case["status"] in ("RESOLVED", "CLOSED"):
                if case["decision"] != decision:
                    raise ValueError("Case already resolved with a different decision")
                conn.commit()
                return {"case_id": case_id, "already_decided": True}
            subject = str(case["subject_user_id"])
            target_type, target_id = case["target_type"], str(case["target_id"])
            cur.execute("""INSERT INTO public.moderation_user_state(user_id)
                VALUES (%s::uuid) ON CONFLICT (user_id) DO NOTHING""", (subject,))
            cur.execute("""SELECT first_warning_delivered_at FROM public.moderation_user_state
                WHERE user_id=%s::uuid FOR UPDATE""", (subject,))
            state = cur.fetchone()
            strike_id = None
            restriction_id = None
            count = None
            if decision == "CONFIRMED" and target_type in CONTENT_TYPES:
                cur.execute("""SELECT strike_id FROM public.moderation_strike_content
                    WHERE target_type=%s AND target_id=%s::uuid""", (target_type,target_id))
                existing = cur.fetchone()
                if existing:
                    # A target cannot be counted against a different subject.
                    cur.execute("SELECT user_id FROM public.moderation_strikes WHERE id=%s::uuid", (existing["strike_id"],))
                    owner = cur.fetchone()
                    if not owner or str(owner["user_id"]) != subject:
                        raise ValueError("Existing strike belongs to another subject")
                    strike_id = str(existing["strike_id"])
                elif state["first_warning_delivered_at"] is None:
                    # Create once per user; later confirmed content before actual warning delivery
                    # links to the same strike, maintaining the single-prewarning-strike invariant.
                    cur.execute("""INSERT INTO public.moderation_strike_batches(user_id,batch_type)
                        VALUES (%s::uuid,'PRE_FIRST_WARNING')
                        ON CONFLICT (user_id) WHERE batch_type='PRE_FIRST_WARNING'
                        DO NOTHING""", (subject,))
                    cur.execute("""SELECT id FROM public.moderation_strike_batches
                        WHERE user_id=%s::uuid AND batch_type='PRE_FIRST_WARNING' FOR UPDATE""", (subject,))
                    batch_id = str(cur.fetchone()["id"])
                    cur.execute("""SELECT id FROM public.moderation_strikes WHERE batch_id=%s::uuid""", (batch_id,))
                    prior = cur.fetchone()
                    if prior:
                        strike_id = str(prior["id"])
                    else:
                        cur.execute("""INSERT INTO public.moderation_strikes(user_id,batch_id,case_id,reason_code)
                            VALUES (%s::uuid,%s::uuid,%s::uuid,%s) RETURNING id""",
                            (subject,batch_id,case_id,reason[:120]))
                        strike_id = str(cur.fetchone()["id"])
                else:
                    cur.execute("""INSERT INTO public.moderation_strike_batches(user_id,batch_type)
                        VALUES (%s::uuid,'INDIVIDUAL') RETURNING id""",(subject,))
                    batch_id = str(cur.fetchone()["id"])
                    cur.execute("""INSERT INTO public.moderation_strikes(user_id,batch_id,case_id,reason_code)
                        VALUES (%s::uuid,%s::uuid,%s::uuid,%s) RETURNING id""",
                        (subject,batch_id,case_id,reason[:120]))
                    strike_id = str(cur.fetchone()["id"])
                cur.execute("""INSERT INTO public.moderation_strike_content(strike_id,target_type,target_id)
                    VALUES (%s::uuid,%s,%s::uuid) ON CONFLICT (target_type,target_id) DO NOTHING""",
                    (strike_id,target_type,target_id))
                cur.execute("""INSERT INTO public.moderation_content_state
                    (target_type,target_id,owner_user_id,state,reason_code,changed_by_user_id)
                    VALUES (%s,%s::uuid,%s::uuid,'SOFT_HIDDEN',%s,%s::uuid)
                    ON CONFLICT (target_type,target_id) DO UPDATE SET
                    state='SOFT_HIDDEN',reason_code=EXCLUDED.reason_code,
                    changed_by_user_id=EXCLUDED.changed_by_user_id,
                    changed_at=now(),version=moderation_content_state.version+1""",
                    (target_type,target_id,subject,'CONFIRMED_VIOLATION',moderator_id))
                cur.execute("""SELECT count(*) AS n FROM public.moderation_strikes
                    WHERE user_id=%s::uuid AND status='ACTIVE'
                      AND issued_at<=now() AND expires_at>now()""",(subject,))
                count = int(cur.fetchone()["n"])
                # only new individual strikes cause escalation; re-linked batch content does not
                if not existing and state["first_warning_delivered_at"] is not None and count >= 7:
                    days = DURATIONS.get(count,30)
                    rule = f"STRIKE_{count}" if count <= 9 else "STRIKE_10_PLUS"
                    cur.execute("""INSERT INTO public.moderation_restrictions
                        (user_id,case_id,strike_id,restriction_type,source_rule,reason_code,expires_at)
                        VALUES (%s::uuid,%s::uuid,%s::uuid,'POSTING_FREEZE',%s,'STRIKE_ESCALATION',now()+(%s * interval '1 day'))
                        RETURNING id""",(subject,case_id,strike_id,rule,days))
                    restriction_id = str(cur.fetchone()["id"])
            cur.execute("""UPDATE public.moderation_cases
                SET status='RESOLVED',decision=%s,decision_reason=%s,
                decided_by=%s::uuid,decided_at=now(),resolved_at=now(),updated_at=now()
                WHERE id=%s::uuid""",(decision,reason,moderator_id,case_id))
            cur.execute("""UPDATE public.moderation_reports SET
                status=%s,resolved_at=now(),reviewed_by=%s::uuid
                WHERE case_id=%s::uuid AND status IN ('OPEN','UNDER_REVIEW')""",
                ("CONFIRMED" if decision=="CONFIRMED" else "DISMISSED",moderator_id,case_id))
            _event(cur,case_id=case_id,actor_id=moderator_id,subject_id=subject,
                   entity_type="CASE",entity_id=case_id,event_type="CASE_DECIDED",
                   payload={"decision":decision,"strike_id":strike_id,"restriction_id":restriction_id})
            _outbox(cur,"CASE_DECIDED","CASE",case_id,f"case-decision:{case_id}",
                    {"subject_user_id":subject,"decision":decision,"strike_id":strike_id})
        conn.commit()
        return {"case_id":case_id,"decision":decision,"strike_id":strike_id,"active_strikes":count,"restriction_id":restriction_id}
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def record_report(*, reporter_id, subject_id, target_type, target_id, category_code,
                  details=None, client_request_id=None):
    """Atomic report intake and provisional A/B/C decisions.

    SECURITY: subject_id and target must already be resolved together from trusted
    source-content records by the API layer. This is NOT an authorization endpoint.
    """
    reporter_id, subject_id, target_id = map(_uuid,(reporter_id,subject_id,target_id))
    if client_request_id is not None:
        client_request_id = _uuid(client_request_id)
    if reporter_id == subject_id:
        raise ValueError("Self-report prohibited")
    if target_type not in CONTENT_TYPES | {"USER"}:
        raise ValueError("Unsupported report target")
    if not category_code or len(category_code)>64 or not category_code.replace('_','').isalnum():
        raise ValueError("Invalid category")
    if details is not None and len(details)>4000:
        raise ValueError("Details too long")
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            # Serialize a reporter's requests, including retries across targets.
            cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s,0))", (f"reporter:{reporter_id}",))
            # Preserve subject/target locking for moderation thresholds.
            cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s,0))", (f"subject:{subject_id}",))
            cur.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s,0))", (f"mod:{target_type}:{target_id}",))
            if client_request_id is not None:
                cur.execute("""SELECT id,case_id,subject_user_id,target_type,target_id,
                                      category_code,details
                    FROM public.moderation_reports
                    WHERE reporter_user_id=%s::uuid
                      AND client_request_id=%s::uuid""",
                    (reporter_id,client_request_id))
                prior_request=cur.fetchone()
                if prior_request:
                    same_payload = (
                        str(prior_request["subject_user_id"]) == subject_id
                        and prior_request["target_type"] == target_type
                        and str(prior_request["target_id"]) == target_id
                        and prior_request["category_code"] == category_code
                        and prior_request["details"] == details
                    )
                    if not same_payload:
                        raise ReportIdempotencyConflict(
                            "client_request_id already used for a different report"
                        )
                    conn.commit()
                    return {
                        "report_id": str(prior_request["id"]),
                        "case_id": str(prior_request["case_id"]),
                        "duplicate": True,
                    }

            cur.execute("""SELECT code,severity,requires_priority_review FROM public.moderation_categories
                WHERE code=%s AND is_enabled=true AND public_reporting_enabled=true""", (category_code,))
            category=cur.fetchone()
            if not category:
                raise ValueError("Reporting category not enabled")
            severity=category["severity"]
            cur.execute("""SELECT id,case_id FROM public.moderation_reports
                WHERE reporter_user_id=%s::uuid AND target_type=%s AND target_id=%s::uuid""",
                (reporter_id,target_type,target_id))
            prior=cur.fetchone()
            if prior:
                conn.commit()
                return {
                    "report_id": str(prior["id"]),
                    "case_id": str(prior["case_id"]),
                    "duplicate": True,
                }
            cur.execute("""SELECT id FROM public.moderation_cases WHERE target_type=%s
                AND target_id=%s::uuid AND status IN ('OPEN','PRIORITY','CRITICAL','UNDER_REVIEW')
                FOR UPDATE""",(target_type,target_id))
            found=cur.fetchone()
            if found:
                case_id=str(found['id'])
            else:
                cur.execute("""INSERT INTO public.moderation_cases
                    (target_type,target_id,subject_user_id,opened_reason)
                    VALUES (%s,%s::uuid,%s::uuid,'USER_REPORT') RETURNING id""",
                    (target_type,target_id,subject_id))
                case_id=str(cur.fetchone()['id'])
            cur.execute("""INSERT INTO public.moderation_reports
                (case_id,reporter_user_id,subject_user_id,target_type,target_id,category_code,
                severity_snapshot,details,client_request_id)
                VALUES (%s::uuid,%s::uuid,%s::uuid,%s,%s::uuid,%s,%s,%s,%s::uuid) RETURNING id""",
                (case_id,reporter_id,subject_id,target_type,target_id,category_code,severity,details,client_request_id))
            report_id=str(cur.fetchone()['id'])
            cur.execute("""SELECT count(DISTINCT reporter_user_id) AS n FROM public.moderation_reports
                WHERE target_type=%s AND target_id=%s::uuid AND status IN ('OPEN','UNDER_REVIEW','CONFIRMED')""",
                (target_type,target_id))
            threshold_a=int(cur.fetchone()['n'])>=3 and target_type in POST_TYPES
            if target_type in POST_TYPES:
                cur.execute("""SELECT count(DISTINCT (r.target_type,r.target_id)) AS n
                    FROM public.moderation_reports r
                    WHERE r.subject_user_id=%s::uuid
                    AND r.target_type IN ('STORY','TRIBE_POST','BOARD_POST','SNAPSHOT')
                    AND r.status IN ('OPEN','UNDER_REVIEW','CONFIRMED')
                    AND r.submitted_at > now()-interval '24 hours'
                    AND (r.target_type <> 'SNAPSHOT' OR EXISTS
                        (SELECT 1 FROM public.snapshots s WHERE s.id=r.target_id
                        AND s.author_id=r.subject_user_id AND s.target IN ('COMMUNITY','TRIBE')))""",(subject_id,))
                threshold_b=int(cur.fetchone()['n'])>=3
            else:
                threshold_b=False
            critical=severity=='CRITICAL'
            if (threshold_a or critical) and target_type in CONTENT_TYPES:
                rule='CRITICAL_BYPASS' if critical else 'CONTENT_SPIKE'
                key=f"{rule}:{target_type}:{target_id}"
                cur.execute("""INSERT INTO public.moderation_rule_firings
                    (rule_code,subject_user_id,target_type,target_id,case_id,decision_key)
                    VALUES (%s,%s::uuid,%s,%s::uuid,%s::uuid,%s)
                    ON CONFLICT (decision_key) DO NOTHING RETURNING id""",
                    (rule,subject_id,target_type,target_id,case_id,key))
                if cur.fetchone():
                    cur.execute("""UPDATE public.moderation_cases SET
                        status=%s,priority=%s,review_due_at=now()+interval '59 minutes',updated_at=now()
                        WHERE id=%s::uuid AND status IN ('OPEN','PRIORITY','CRITICAL','UNDER_REVIEW')""",
                        ('CRITICAL' if critical else 'PRIORITY','CRITICAL' if critical else 'HIGH',case_id))
                    cur.execute("""INSERT INTO public.moderation_content_state
                        (target_type,target_id,owner_user_id,state,reason_code)
                        VALUES (%s,%s::uuid,%s::uuid,'SOFT_HIDDEN',%s)
                        ON CONFLICT (target_type,target_id) DO UPDATE SET
                        state='SOFT_HIDDEN',reason_code=EXCLUDED.reason_code,
                        changed_at=now(),version=moderation_content_state.version+1""",
                        (target_type,target_id,subject_id,rule))
            if threshold_b:
                # One active 12h freeze per subject; new report cannot extend it.
                cur.execute("""SELECT id FROM public.moderation_restrictions
                    WHERE user_id=%s::uuid AND source_rule='RULE_B' AND status='ACTIVE'
                    AND starts_at<=now() AND expires_at>now() LIMIT 1""",(subject_id,))
                if not cur.fetchone():
                    cur.execute("""INSERT INTO public.moderation_restrictions
                        (user_id,case_id,restriction_type,source_rule,reason_code,expires_at)
                        VALUES (%s::uuid,%s::uuid,'POSTING_FREEZE','RULE_B','REPORTED_POST_SPREE',now()+interval '12 hours')
                        RETURNING id""",(subject_id,case_id))
                    freeze_id=str(cur.fetchone()['id'])
                    cur.execute("""INSERT INTO public.moderation_rule_firings
                        (rule_code,subject_user_id,case_id,restriction_id,decision_key)
                        VALUES ('USER_SPREE',%s::uuid,%s::uuid,%s::uuid,%s)""",
                        (subject_id,case_id,freeze_id,f"USER_SPREE:{freeze_id}"))
            _event(cur,case_id=case_id,actor_id=reporter_id,subject_id=subject_id,
                entity_type='REPORT',entity_id=report_id,event_type='REPORT_RECEIVED',
                payload={'target_type':target_type,'target_id':target_id,'category_code':category_code})
            _outbox(cur,'REPORT_RECEIVED','CASE',case_id,f"report:{report_id}",
                {'case_id':case_id,'report_id':report_id,'subject_user_id':subject_id})
        conn.commit()
        return {'report_id':report_id,'case_id':case_id,'duplicate':False,'priority':threshold_a or critical,'rule_b':threshold_b}
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()



def record_first_warning_delivery(*, user_id, notification_id):
    """Trusted notification worker only: acknowledge confirmed delivery once.

    This does not send a notification. The worker must verify delivery with its
    provider before calling this function. Uses PostgreSQL time as authority.
    """
    user_id, notification_id = _uuid(user_id), _uuid(notification_id)
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""INSERT INTO public.moderation_user_state(user_id)
                VALUES (%s::uuid) ON CONFLICT (user_id) DO NOTHING""", (user_id,))
            cur.execute("""SELECT first_warning_delivered_at FROM public.moderation_user_state
                WHERE user_id=%s::uuid FOR UPDATE""", (user_id,))
            row = cur.fetchone()
            if row["first_warning_delivered_at"] is not None:
                conn.commit()
                return {"user_id": user_id, "already_delivered": True}
            cur.execute("""SELECT id FROM public.moderation_strike_batches
                WHERE user_id=%s::uuid AND batch_type='PRE_FIRST_WARNING' FOR UPDATE""", (user_id,))
            batch = cur.fetchone()
            if not batch:
                raise ValueError("No pre-first-warning strike batch exists")
            cur.execute("""UPDATE public.moderation_strike_batches
                SET warning_notification_id=%s::uuid, warning_delivered_at=now()
                WHERE id=%s::uuid AND warning_delivered_at IS NULL""", (notification_id, batch["id"]))
            cur.execute("""UPDATE public.moderation_user_state
                SET first_warning_delivered_at=now(),updated_at=now()
                WHERE user_id=%s::uuid AND first_warning_delivered_at IS NULL""", (user_id,))
            _event(cur, case_id=None, actor_id=None, subject_id=user_id,
                   entity_type="USER", entity_id=user_id, event_type="FIRST_WARNING_DELIVERED",
                   payload={"notification_id": notification_id})
        conn.commit()
        return {"user_id": user_id, "already_delivered": False}
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def decide_appeal(*, appeal_id, reviewer_id, approved, reason):
    """Role-protected caller only; atomically resolve a strike/restriction appeal.

    Strike appeals for a multi-content pre-warning batch require a batch-wide
    review and are rejected here rather than overturning unrelated content.
    Content restoration is intentionally separate: other concealment grounds
    may exist. The returned `needs_content_review` flags this follow-up.
    """
    appeal_id, reviewer_id = _uuid(appeal_id), _uuid(reviewer_id)
    if not isinstance(approved, bool):
        raise ValueError("approved must be boolean")
    if not isinstance(reason, str) or not 5 <= len(reason.strip()) <= 4000:
        raise ValueError("Appeal reason length invalid")
    conn = _get_connection()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT * FROM public.moderation_appeals WHERE id=%s::uuid FOR UPDATE", (appeal_id,))
            appeal = cur.fetchone()
            if not appeal:
                raise ValueError("Appeal not found")
            if appeal["status"] in ("APPROVED", "REJECTED"):
                if (appeal["status"] == "APPROVED") != approved:
                    raise ValueError("Appeal already decided differently")
                conn.commit()
                return {"appeal_id": appeal_id, "already_decided": True}
            if appeal["status"] not in ("PENDING", "UNDER_REVIEW"):
                raise ValueError("Appeal is not reviewable")
            subject = str(appeal["appellant_user_id"])
            strike_id = appeal.get("strike_id")
            restriction_id = appeal.get("restriction_id")
            if approved and strike_id:
                cur.execute("SELECT id,user_id,status FROM public.moderation_strikes WHERE id=%s::uuid FOR UPDATE", (strike_id,))
                strike = cur.fetchone()
                if not strike or str(strike["user_id"]) != subject:
                    raise ValueError("Strike does not belong to appellant")
                cur.execute("SELECT count(*) AS n FROM public.moderation_strike_content WHERE strike_id=%s::uuid", (strike_id,))
                if int(cur.fetchone()["n"]) > 1:
                    raise ValueError("Shared warning batch requires batch-wide adjudication")
                if strike["status"] == "ACTIVE":
                    cur.execute("""UPDATE public.moderation_strikes SET status='OVERTURNED',
                        overturned_at=now(),overturned_by=%s::uuid WHERE id=%s::uuid""", (reviewer_id,strike_id))
                    cur.execute("""UPDATE public.moderation_restrictions SET status='REVOKED',
                        revoked_at=now(),revoked_by=%s::uuid
                        WHERE strike_id=%s::uuid AND status='ACTIVE'""", (reviewer_id,strike_id))
            if approved and restriction_id:
                cur.execute("SELECT id,user_id,status FROM public.moderation_restrictions WHERE id=%s::uuid FOR UPDATE", (restriction_id,))
                restriction = cur.fetchone()
                if not restriction or str(restriction["user_id"]) != subject:
                    raise ValueError("Restriction does not belong to appellant")
                if restriction["status"] == "ACTIVE":
                    cur.execute("""UPDATE public.moderation_restrictions SET status='REVOKED',
                        revoked_at=now(),revoked_by=%s::uuid WHERE id=%s::uuid""", (reviewer_id,restriction_id))
            cur.execute("""UPDATE public.moderation_appeals SET status=%s,
                reviewer_user_id=%s::uuid,decision_notes=%s,decided_at=now()
                WHERE id=%s::uuid""", ("APPROVED" if approved else "REJECTED",reviewer_id,reason,appeal_id))
            _event(cur,case_id=str(appeal["case_id"]) if appeal.get("case_id") else None,
                   actor_id=reviewer_id,subject_id=subject,entity_type="APPEAL",entity_id=appeal_id,
                   event_type="APPEAL_DECIDED",payload={"approved":approved,"needs_content_review":approved})
            _outbox(cur,"APPEAL_DECIDED","APPEAL",appeal_id,f"appeal-decision:{appeal_id}",
                    {"appellant_user_id":subject,"approved":approved,"needs_content_review":approved})
        conn.commit()
        return {"appeal_id":appeal_id,"approved":approved,"needs_content_review":approved}
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()
