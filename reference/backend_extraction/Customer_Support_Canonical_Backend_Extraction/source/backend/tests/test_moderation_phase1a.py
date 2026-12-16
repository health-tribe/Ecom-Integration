"""Mocked unit tests for moderation policy, access, media, and repository.

All database interactions are mocked — no live DB, no v5 DDL required.
Tests cover:
- Canonical identity and restriction enforcement
- Block/mute checks (bidirectional and directional)
- Content visibility with moderation state
- Group access (tribe membership, policy fallback)
- S3 media authorization (fail-closed)
- Health-exempt posting (private health/wellness/nutrition/fitness)
- Strike ladder calculation
- Rule A/B/C threshold evaluation
- Fail-closed behavior on missing data
"""

from __future__ import annotations

import pytest
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

# ---------------------------------------------------------------------------
# Helpers: build a mock repository
# ---------------------------------------------------------------------------


def _make_mock_repo(**overrides):
    """Create a mock repository with sensible defaults and any overrides."""
    repo = MagicMock()
    # Default to safe values (deny / empty)
    repo.check_block_exists.return_value = False
    repo.check_block_directional.return_value = False
    repo.check_mute_exists.return_value = False
    repo.get_content_state.return_value = None
    repo.get_active_restrictions.return_value = []
    repo.get_active_restriction_types.return_value = set()
    repo.get_active_strikes_count.return_value = 0
    repo.get_tribe_access_policy.return_value = None
    repo.get_tribe_privacy.return_value = "PUBLIC"
    repo.get_tribe_membership.return_value = None
    repo.get_active_tribe_sanctions.return_value = []
    repo.get_snapshot_owner_and_scope.return_value = None
    repo.get_story_owner.return_value = None
    repo.get_board_post_owner.return_value = None
    repo.get_upload_intent_by_key.return_value = None
    repo.count_distinct_reporters_for_target.return_value = 0
    repo.count_distinct_reported_posts_for_user.return_value = 0
    repo.check_rule_firing_exists.return_value = False
    repo.get_user_moderation_state.return_value = None
    repo.list_blocks.return_value = []
    repo.list_mutes.return_value = []
    for key, value in overrides.items():
        setattr(repo, key, MagicMock(return_value=value))
    return repo


# ===================================================================
# ModerationPolicyService tests
# ===================================================================


class TestModerationPolicyService:
    """Test restriction checks and rule evaluation."""

    def _make_service(self, **repo_overrides):
        from services.moderation_policy import ModerationPolicyService
        repo = _make_mock_repo(**repo_overrides)
        return ModerationPolicyService(repository=repo), repo

    # -- Posting restrictions --

    def test_can_publish_no_restrictions(self):
        svc, _ = self._make_service()
        allowed, reason = svc.check_can_publish("user-1", "STORY")
        assert allowed is True
        assert reason is None

    def test_can_publish_blocked_by_posting_freeze(self):
        svc, _ = self._make_service(
            get_active_restriction_types={"POSTING_FREEZE"},
        )
        allowed, reason = svc.check_can_publish("user-1", "STORY")
        assert allowed is False
        assert reason == "POSTING_FREEZE"

    def test_can_publish_blocked_by_social_disabled(self):
        svc, _ = self._make_service(
            get_active_restriction_types={"SOCIAL_DISABLED"},
        )
        allowed, reason = svc.check_can_publish("user-1", "SNAPSHOT")
        assert allowed is False
        assert reason == "SOCIAL_DISABLED"

    def test_can_publish_health_exempt_despite_freeze(self):
        """Private health logging is NEVER restricted by social freezes."""
        svc, _ = self._make_service(
            get_active_restriction_types={"POSTING_FREEZE", "SOCIAL_DISABLED"},
        )
        allowed, reason = svc.check_can_publish("user-1", "HEALTH_LOG")
        assert allowed is True
        assert reason is None

    def test_can_publish_wellness_exempt(self):
        svc, _ = self._make_service(
            get_active_restriction_types={"SOCIAL_DISABLED"},
        )
        allowed, _ = svc.check_can_publish("user-1", "WELLNESS_SUBMISSION")
        assert allowed is True

    def test_can_publish_nutrition_exempt(self):
        svc, _ = self._make_service(
            get_active_restriction_types={"POSTING_FREEZE"},
        )
        allowed, _ = svc.check_can_publish("user-1", "NUTRITION_ENTRY")
        assert allowed is True

    def test_can_publish_fitness_exempt(self):
        svc, _ = self._make_service(
            get_active_restriction_types={"POSTING_FREEZE"},
        )
        allowed, _ = svc.check_can_publish("user-1", "FITNESS_LOG")
        assert allowed is True

    # -- Interaction restrictions --

    def test_can_interact_comment_blocked(self):
        svc, _ = self._make_service(
            get_active_restriction_types={"COMMENT_RESTRICTED"},
        )
        from moderation_schemas.moderation import InteractionKind
        allowed, reason = svc.check_can_interact("user-1", InteractionKind.COMMENT)
        assert allowed is False
        assert reason == "COMMENT_RESTRICTED"

    def test_can_interact_like_allowed_with_posting_freeze(self):
        """Posting freeze doesn't block likes — only full social disability does."""
        svc, _ = self._make_service(
            get_active_restriction_types={"POSTING_FREEZE"},
        )
        from moderation_schemas.moderation import InteractionKind
        allowed, _ = svc.check_can_interact("user-1", InteractionKind.LIKE)
        assert allowed is True

    def test_can_interact_follow_blocked_by_social_disabled(self):
        svc, _ = self._make_service(
            get_active_restriction_types={"SOCIAL_DISABLED"},
        )
        from moderation_schemas.moderation import InteractionKind
        allowed, _ = svc.check_can_interact("user-1", InteractionKind.FOLLOW)
        assert allowed is False

    # -- Effective restrictions --

    def test_get_effective_restrictions_returns_repo_data(self):
        restrictions = [
            {"id": "r1", "restriction_type": "POSTING_FREEZE", "status": "ACTIVE"},
        ]
        svc, _ = self._make_service(get_active_restrictions=restrictions)
        result = svc.get_effective_restrictions("user-1")
        assert len(result) == 1
        assert result[0]["restriction_type"] == "POSTING_FREEZE"

    # -- Rule A --

    def test_rule_a_below_threshold(self):
        svc, _ = self._make_service(
            count_distinct_reporters_for_target=2,
        )
        assert svc.evaluate_rule_a("STORY", "target-1") is False

    def test_rule_a_at_threshold(self):
        svc, _ = self._make_service(
            count_distinct_reporters_for_target=3,
        )
        assert svc.evaluate_rule_a("STORY", "target-1") is True

    def test_rule_a_above_threshold(self):
        svc, _ = self._make_service(
            count_distinct_reporters_for_target=5,
        )
        assert svc.evaluate_rule_a("STORY", "target-1") is True

    # -- Rule B --

    def test_rule_b_below_threshold(self):
        svc, _ = self._make_service(
            count_distinct_reported_posts_for_user=2,
        )
        assert svc.evaluate_rule_b("user-1") is False

    def test_rule_b_at_threshold(self):
        svc, _ = self._make_service(
            count_distinct_reported_posts_for_user=3,
        )
        assert svc.evaluate_rule_b("user-1") is True

    # -- Rule C --

    def test_rule_c_critical(self):
        svc, _ = self._make_service()
        assert svc.evaluate_rule_c("CRITICAL") is True

    def test_rule_c_non_critical(self):
        svc, _ = self._make_service()
        assert svc.evaluate_rule_c("STANDARD") is False
        assert svc.evaluate_rule_c("HIGH") is False
        assert svc.evaluate_rule_c("MINOR") is False

    # -- Strike ladder --

    def test_strike_ladder_warning_range(self):
        svc, _ = self._make_service()
        assert svc.calculate_restriction_days(1) is None
        assert svc.calculate_restriction_days(2) is None
        assert svc.calculate_restriction_days(6) is None

    def test_strike_ladder_timed_restrictions(self):
        svc, _ = self._make_service()
        assert svc.calculate_restriction_days(7) == 1
        assert svc.calculate_restriction_days(8) == 3
        assert svc.calculate_restriction_days(9) == 7
        assert svc.calculate_restriction_days(10) == 30
        assert svc.calculate_restriction_days(15) == 30

    # -- Rule firing dedup --

    def test_rule_firing_not_duplicate(self):
        svc, _ = self._make_service(check_rule_firing_exists=False)
        assert svc.is_rule_firing_duplicate("key-1") is False

    def test_rule_firing_is_duplicate(self):
        svc, _ = self._make_service(check_rule_firing_exists=True)
        assert svc.is_rule_firing_duplicate("key-1") is True

    # -- First warning check --

    def test_should_issue_warning_no_state(self):
        svc, _ = self._make_service(get_user_moderation_state=None)
        assert svc.should_issue_warning("user-1") is True

    def test_should_issue_warning_no_prior_warning(self):
        svc, _ = self._make_service(
            get_user_moderation_state={"first_warning_delivered_at": None},
        )
        assert svc.should_issue_warning("user-1") is True

    def test_should_not_issue_warning_already_warned(self):
        svc, _ = self._make_service(
            get_user_moderation_state={
                "first_warning_delivered_at": "2026-01-01T00:00:00+00:00",
            },
        )
        assert svc.should_issue_warning("user-1") is False


# ===================================================================
# ModerationAccessService tests
# ===================================================================


class TestModerationAccessService:
    """Test content visibility, tribe access, and block/mute checks."""

    def _make_service(self, **repo_overrides):
        from services.moderation_access import ModerationAccessService
        repo = _make_mock_repo(**repo_overrides)
        return ModerationAccessService(repository=repo), repo

    # -- Block checks --

    def test_block_check_no_block(self):
        svc, _ = self._make_service(check_block_exists=False)
        assert svc.check_user_block("a", "b") is False

    def test_block_check_blocked(self):
        svc, _ = self._make_service(check_block_exists=True)
        assert svc.check_user_block("a", "b") is True

    def test_block_check_self_never_blocked(self):
        svc, _ = self._make_service(check_block_exists=True)
        assert svc.check_user_block("a", "a") is False

    # -- Mute checks --

    def test_mute_check_no_mute(self):
        svc, _ = self._make_service(check_mute_exists=False)
        assert svc.check_user_mute("a", "b") is False

    def test_mute_check_muted(self):
        svc, _ = self._make_service(check_mute_exists=True)
        assert svc.check_user_mute("a", "b") is True

    def test_mute_check_self_never_muted(self):
        svc, _ = self._make_service(check_mute_exists=True)
        assert svc.check_user_mute("a", "a") is False

    # -- Content visibility --

    def test_content_visible_no_state(self):
        svc, repo = self._make_service(
            get_snapshot_owner_and_scope=("owner-1", "COMMUNITY", None),
        )
        assert svc.can_view_content("viewer-1", "SNAPSHOT", "snap-1",
                                     content_owner_id="owner-1") is True

    def test_content_hidden_soft_hidden(self):
        svc, _ = self._make_service(
            get_content_state={"state": "SOFT_HIDDEN"},
        )
        assert svc.can_view_content("viewer-1", "SNAPSHOT", "snap-1") is False

    def test_content_hidden_blocked(self):
        svc, _ = self._make_service(
            get_content_state={"state": "BLOCKED"},
        )
        assert svc.can_view_content("viewer-1", "STORY", "story-1") is False

    def test_hidden_story_media_denies_presigned_access(self):
        svc, _ = self._make_service(
            get_content_state={"state": "SOFT_HIDDEN"},
            get_upload_intent_by_key={
                "uploader_user_id": "owner-1",
                "attached_target_type": "STORY",
                "attached_target_id": "story-1",
            },
            get_story_owner="owner-1",
        )
        assert svc.can_view_media("viewer-1", "story-assets", "owner/hidden.jpg") is False

    def test_content_visible_when_restored(self):
        svc, _ = self._make_service(
            get_content_state={"state": "RESTORED"},
            get_story_owner="owner-1",
        )
        assert svc.can_view_content("viewer-1", "STORY", "story-1",
                                     content_owner_id="owner-1") is True

    def test_content_denied_when_blocked_by_owner(self):
        svc, repo = self._make_service(
            get_story_owner="owner-1",
        )
        repo.check_block_exists.return_value = True
        assert svc.can_view_content("viewer-1", "STORY", "story-1") is False

    def test_content_denied_when_owner_unknown(self):
        """Fail closed: unknown content owner → deny."""
        svc, _ = self._make_service(
            get_story_owner=None,
        )
        assert svc.can_view_content("viewer-1", "STORY", "nonexistent") is False

    # -- Snapshot scope checks --

    def test_personal_snapshot_owner_can_view(self):
        svc, _ = self._make_service(
            get_snapshot_owner_and_scope=("owner-1", "PERSONAL", None),
        )
        assert svc.can_view_content("owner-1", "SNAPSHOT", "snap-1",
                                     content_owner_id="owner-1") is True

    def test_personal_snapshot_other_user_denied(self):
        svc, _ = self._make_service(
            get_snapshot_owner_and_scope=("owner-1", "PERSONAL", None),
        )
        assert svc.can_view_content("other-1", "SNAPSHOT", "snap-1",
                                     content_owner_id="owner-1") is False

    def test_community_snapshot_any_user_can_view(self):
        svc, _ = self._make_service(
            get_snapshot_owner_and_scope=("owner-1", "COMMUNITY", None),
        )
        assert svc.can_view_content("anyone", "SNAPSHOT", "snap-1",
                                     content_owner_id="owner-1") is True

    def test_tribe_snapshot_member_can_view(self):
        svc, repo = self._make_service(
            get_snapshot_owner_and_scope=("owner-1", "TRIBE", "tribe-1"),
        )
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        assert svc.can_view_content("member-1", "SNAPSHOT", "snap-1",
                                     content_owner_id="owner-1") is True

    def test_tribe_snapshot_non_member_denied(self):
        svc, repo = self._make_service(
            get_snapshot_owner_and_scope=("owner-1", "TRIBE", "tribe-1"),
        )
        repo.get_tribe_membership.return_value = None
        assert svc.can_view_content("outsider", "SNAPSHOT", "snap-1",
                                     content_owner_id="owner-1") is False

    # -- Tribe access --

    def test_can_view_public_tribe(self):
        svc, _ = self._make_service(get_tribe_privacy="PUBLIC")
        assert svc.can_view_tribe("anyone", "tribe-1") is True

    def test_cannot_view_private_tribe_without_membership(self):
        svc, repo = self._make_service(get_tribe_privacy="PRIVATE")
        repo.get_tribe_membership.return_value = None
        assert svc.can_view_tribe("outsider", "tribe-1") is False

    def test_can_view_private_tribe_as_member(self):
        svc, repo = self._make_service(get_tribe_privacy="PRIVATE")
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        assert svc.can_view_tribe("member-1", "tribe-1") is True

    def test_invite_only_tribe_denied_for_non_member(self):
        svc, repo = self._make_service(get_tribe_privacy="INVITE_ONLY")
        repo.get_tribe_membership.return_value = None
        assert svc.can_view_tribe("outsider", "tribe-1") is False

    def test_nonexistent_tribe(self):
        svc, _ = self._make_service(get_tribe_privacy=None)
        assert svc.can_view_tribe("anyone", "nonexistent") is False

    # -- Tribe access policy override --

    def test_tribe_policy_public_content(self):
        policy = {
            "status": "ACTIVE",
            "content_visibility": "PUBLIC",
        }
        svc, repo = self._make_service(get_tribe_access_policy=policy)
        assert svc.can_view_tribe("anyone", "tribe-1") is True

    def test_tribe_policy_members_only(self):
        policy = {
            "status": "ACTIVE",
            "content_visibility": "MEMBERS_ONLY",
        }
        svc, repo = self._make_service(get_tribe_access_policy=policy)
        repo.get_tribe_membership.return_value = None
        assert svc.can_view_tribe("outsider", "tribe-1") is False

    def test_tribe_policy_suspended(self):
        policy = {
            "status": "SUSPENDED",
            "content_visibility": "PUBLIC",
        }
        svc, _ = self._make_service(get_tribe_access_policy=policy)
        assert svc.can_view_tribe("anyone", "tribe-1") is False

    # -- Tribe posting --

    def test_can_post_to_tribe_as_member(self):
        svc, repo = self._make_service()
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        allowed, reason = svc.can_post_to_tribe("user-1", "tribe-1")
        assert allowed is True

    def test_cannot_post_to_tribe_as_non_member(self):
        svc, repo = self._make_service()
        repo.get_tribe_membership.return_value = None
        allowed, reason = svc.can_post_to_tribe("user-1", "tribe-1")
        assert allowed is False

    def test_cannot_post_to_frozen_tribe(self):
        policy = {"status": "FROZEN", "posting_policy": "MEMBERS_ONLY"}
        svc, repo = self._make_service(get_tribe_access_policy=policy)
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        allowed, reason = svc.can_post_to_tribe("user-1", "tribe-1")
        assert allowed is False
        assert "frozen" in reason.lower()

    def test_admins_only_posting_policy(self):
        policy = {"status": "ACTIVE", "posting_policy": "ADMINS_ONLY"}
        svc, repo = self._make_service(get_tribe_access_policy=policy)
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        allowed, reason = svc.can_post_to_tribe("user-1", "tribe-1")
        assert allowed is False

    def test_banned_user_cannot_post(self):
        svc, repo = self._make_service()
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        repo.get_active_tribe_sanctions.return_value = [
            {"action": "BAN", "reason": "Bad behavior"},
        ]
        allowed, reason = svc.can_post_to_tribe("user-1", "tribe-1")
        assert allowed is False

    # -- Tribe commenting --

    def test_can_comment_in_tribe(self):
        svc, repo = self._make_service()
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        allowed, _ = svc.can_comment_in_tribe("user-1", "tribe-1")
        assert allowed is True

    def test_comments_disabled_in_tribe(self):
        policy = {"comment_policy": "DISABLED"}
        svc, repo = self._make_service(get_tribe_access_policy=policy)
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        allowed, reason = svc.can_comment_in_tribe("user-1", "tribe-1")
        assert allowed is False
        assert "disabled" in reason.lower()

    def test_muted_user_cannot_comment(self):
        svc, repo = self._make_service()
        repo.get_tribe_membership.return_value = {"status": "JOINED", "role": "MEMBER"}
        repo.get_active_tribe_sanctions.return_value = [
            {"action": "MUTE_COMMENTING", "reason": "warned"},
        ]
        allowed, _ = svc.can_comment_in_tribe("user-1", "tribe-1")
        assert allowed is False

    # -- Member list access --

    def test_can_list_members_public_tribe(self):
        svc, _ = self._make_service(get_tribe_privacy="PUBLIC")
        assert svc.can_list_tribe_members("anyone", "tribe-1") is True

    def test_cannot_list_members_private_tribe(self):
        svc, repo = self._make_service(get_tribe_privacy="PRIVATE")
        repo.get_tribe_membership.return_value = None
        assert svc.can_list_tribe_members("outsider", "tribe-1") is False


# ===================================================================
# ModerationMediaService tests
# ===================================================================


class TestModerationMediaService:
    """Test S3 authorization and upload intent validation."""

    def _make_service(self, **repo_overrides):
        from services.moderation_media import ModerationMediaService
        repo = _make_mock_repo(**repo_overrides)
        return ModerationMediaService(repository=repo), repo

    # -- Upload permission --

    def test_upload_allowed_no_restrictions(self):
        svc, _ = self._make_service()
        allowed, reason = svc.check_upload_allowed("user-1", "STORY")
        assert allowed is True

    def test_upload_blocked_by_posting_freeze(self):
        svc, repo = self._make_service()
        repo.get_active_restriction_types.return_value = {"POSTING_FREEZE"}
        allowed, reason = svc.check_upload_allowed("user-1", "STORY")
        assert allowed is False
        assert "POSTING_FREEZE" in reason

    def test_upload_health_exempt(self):
        svc, repo = self._make_service()
        repo.get_active_restriction_types.return_value = {"POSTING_FREEZE"}
        allowed, _ = svc.check_upload_allowed("user-1", "HEALTH_LOG")
        assert allowed is True

    def test_upload_invalid_content_type(self):
        svc, _ = self._make_service()
        allowed, reason = svc.check_upload_allowed(
            "user-1", "STORY", content_type="application/pdf",
        )
        assert allowed is False
        assert "not allowed" in reason.lower()

    def test_upload_too_large(self):
        svc, _ = self._make_service()
        allowed, reason = svc.check_upload_allowed(
            "user-1", "STORY", expected_size=200 * 1024 * 1024,
        )
        assert allowed is False
        assert "too large" in reason.lower()

    # -- Media GET authorization --

    def test_presigned_get_denied_no_intent(self):
        """Fail closed: no intent and no path resolution → deny."""
        svc, _ = self._make_service()
        assert svc.authorize_presigned_get(
            "viewer-1", "snapshots", "unknown/path.jpg",
        ) is False

    def test_presigned_get_denied_blocked_content(self):
        svc, repo = self._make_service()
        repo.get_upload_intent_by_key.return_value = {
            "uploader_user_id": "owner-1",
            "attached_target_type": "SNAPSHOT",
            "attached_target_id": "snap-1",
        }
        repo.get_content_state.return_value = {"state": "BLOCKED"}
        assert svc.authorize_presigned_get(
            "viewer-1", "snapshots", "some/key.jpg",
        ) is False

    # -- Upload ownership --

    def test_validate_ownership_correct(self):
        svc, _ = self._make_service(
            get_upload_intent_by_key={
                "uploader_user_id": "user-1",
                "status": "ISSUED",
                "bucket_name": "snapshots",
                "object_key": "path.jpg",
                "expires_at": "2099-01-01T00:00:00+00:00",
            },
        )
        valid, err = svc.validate_upload_ownership(
            "snapshots", "path.jpg", "user-1",
        )
        assert valid is True

    def test_validate_ownership_mismatch(self):
        svc, _ = self._make_service(
            get_upload_intent_by_key={
                "uploader_user_id": "user-1",
                "status": "ISSUED",
            },
        )
        valid, err = svc.validate_upload_ownership(
            "snapshots", "path.jpg", "user-2",
        )
        assert valid is False
        assert "mismatch" in err.lower()

    def test_validate_ownership_no_intent(self):
        svc, _ = self._make_service(get_upload_intent_by_key=None)
        valid, err = svc.validate_upload_ownership(
            "snapshots", "path.jpg", "user-1",
        )
        assert valid is False

    def test_validate_ownership_revoked(self):
        svc, _ = self._make_service(
            get_upload_intent_by_key={
                "uploader_user_id": "user-1",
                "status": "REVOKED",
                "bucket_name": "snapshots",
                "object_key": "path.jpg",
                "expires_at": "2099-01-01T00:00:00+00:00",
            },
        )
        valid, err = svc.validate_upload_ownership(
            "snapshots", "path.jpg", "user-1",
        )
        assert valid is False
        assert "revoked" in err.lower()


# ===================================================================
# Schema validation tests
# ===================================================================


class TestModerationSchemas:
    """Test Pydantic schema validation."""

    def test_report_create_valid(self):
        from moderation_schemas.moderation import ModerationReportCreate
        report = ModerationReportCreate(
            target_type="STORY",
            target_id="12345678-1234-1234-1234-123456789012",
            category_code="HARASSMENT",
        )
        assert report.target_type.value == "STORY"

    def test_report_create_invalid_uuid(self):
        from moderation_schemas.moderation import ModerationReportCreate
        with pytest.raises(Exception):
            ModerationReportCreate(
                target_type="STORY",
                target_id="not-a-uuid",
                category_code="HARASSMENT",
            )

    def test_report_create_invalid_category_code(self):
        from moderation_schemas.moderation import ModerationReportCreate
        with pytest.raises(Exception):
            ModerationReportCreate(
                target_type="STORY",
                target_id="12345678-1234-1234-1234-123456789012",
                category_code="lowercase-bad",
            )

    def test_appeal_create_exactly_one_target(self):
        from moderation_schemas.moderation import AppealCreate
        # Valid: exactly one ID
        appeal = AppealCreate(
            case_id="12345678-1234-1234-1234-123456789012",
            reason="I disagree with this decision",
        )
        assert appeal.case_id is not None

    def test_appeal_create_zero_targets_rejected(self):
        from moderation_schemas.moderation import AppealCreate
        with pytest.raises(Exception):
            AppealCreate(reason="No target specified")

    def test_appeal_create_multiple_targets_rejected(self):
        from moderation_schemas.moderation import AppealCreate
        with pytest.raises(Exception):
            AppealCreate(
                case_id="12345678-1234-1234-1234-123456789012",
                strike_id="12345678-1234-1234-1234-123456789013",
                reason="Two targets",
            )

    def test_tribe_access_policy_update_validation(self):
        from moderation_schemas.moderation import TribeAccessPolicyUpdate
        update = TribeAccessPolicyUpdate(
            discovery_visibility="LISTED",
            posting_policy="ADMINS_ONLY",
        )
        assert update.discovery_visibility == "LISTED"

    def test_tribe_access_policy_update_invalid_value(self):
        from moderation_schemas.moderation import TribeAccessPolicyUpdate
        with pytest.raises(Exception):
            TribeAccessPolicyUpdate(discovery_visibility="INVALID")

    def test_appeal_decision_must_be_terminal(self):
        from moderation_schemas.moderation import AppealDecisionRequest
        with pytest.raises(Exception):
            AppealDecisionRequest(
                decision="PENDING",
                notes="Not a terminal state",
            )


# ===================================================================
# Fail-closed behavior tests
# ===================================================================


class TestFailClosedBehavior:
    """Verify that missing data always results in access denial."""

    def _make_access_service(self, **overrides):
        from services.moderation_access import ModerationAccessService
        repo = _make_mock_repo(**overrides)
        return ModerationAccessService(repository=repo), repo

    def test_unknown_target_type_denies(self):
        svc, repo = self._make_access_service()
        # No owner resolver for UNKNOWN_TYPE
        assert svc.can_view_content("viewer", "UNKNOWN_TYPE", "id-1") is False

    def test_nonexistent_snapshot_denies(self):
        svc, _ = self._make_access_service(get_snapshot_owner_and_scope=None)
        assert svc.can_view_content("viewer", "SNAPSHOT", "nonexistent") is False

    def test_nonexistent_story_denies(self):
        svc, _ = self._make_access_service(get_story_owner=None)
        assert svc.can_view_content("viewer", "STORY", "nonexistent") is False

    def test_nonexistent_board_post_denies(self):
        svc, _ = self._make_access_service(get_board_post_owner=None)
        assert svc.can_view_content("viewer", "BOARD_POST", "nonexistent") is False

    def test_media_no_intent_no_path_denies(self):
        svc, _ = self._make_access_service()
        assert svc.can_view_media("viewer", "snapshots", "unknown.jpg") is False

    def test_nonexistent_tribe_denies_view(self):
        svc, _ = self._make_access_service(get_tribe_privacy=None)
        assert svc.can_view_tribe("viewer", "nonexistent") is False

    def test_nonexistent_tribe_denies_member_list(self):
        svc, _ = self._make_access_service(get_tribe_privacy=None)
        assert svc.can_list_tribe_members("viewer", "nonexistent") is False


# Phase 1A.1 — security regression tests.
def test_story_access_rejects_spoofed_owner():
    from unittest.mock import Mock
    from services.moderation_access import ModerationAccessService
    repo = Mock()
    repo.get_content_state.return_value = None
    repo.get_story_owner.return_value = "actual-owner"
    service = ModerationAccessService(repo)
    assert service.can_view_content("viewer", "STORY", "story-id", content_owner_id="fake-owner") is False


def test_media_upload_rejects_attached_intent():
    from unittest.mock import Mock
    from datetime import datetime, timedelta, timezone
    from services.moderation_media import ModerationMediaService
    repo = Mock()
    repo.get_upload_intent_by_key.return_value = {
        "bucket_name": "story-assets", "object_key": "key",
        "uploader_user_id": "u", "status": "ATTACHED",
        "expires_at": (datetime.now(timezone.utc) + timedelta(minutes=3)).isoformat(),
    }
    svc = ModerationMediaService(repo, Mock(), Mock())
    allowed, reason = svc.validate_upload_ownership("story-assets", "key", "u")
    assert allowed is False
    assert "attached" in reason.lower()


def test_rule_b_excludes_personal_snapshot_sql_contract():
    """Rule B must not count PERSONAL snapshots or mismatched authors."""
    from inspect import getsource
    from repositories.moderation import count_distinct_reported_posts_for_user
    query_source = getsource(count_distinct_reported_posts_for_user)
    assert "target_type <> 'SNAPSHOT'" in query_source
    assert "s.target IN ('COMMUNITY', 'TRIBE')" in query_source
    assert "s.author_id = moderation_reports.subject_user_id" in query_source
    assert "s.id = moderation_reports.target_id" in query_source


def test_phase1a2b_s3_head_metadata_contract():
    from services.moderation_media import validate_s3_head_metadata
    assert validate_s3_head_metadata({"ContentLength": 5, "ContentType": "image/jpeg"}, expected_type="image/jpeg", max_bytes=10)[0]
    assert not validate_s3_head_metadata({"ContentLength": 0, "ContentType": "image/jpeg"}, expected_type="image/jpeg", max_bytes=10)[0]
    assert not validate_s3_head_metadata({"ContentLength": 5, "ContentType": "text/html"}, expected_type="image/jpeg", max_bytes=10)[0]


def test_phase1a2b_guards_are_disabled_by_default():
    from pathlib import Path
    assert 'HT_MODERATION_CONTENT_READ_GUARD", "0"' in Path("routers/stories.py").read_text()
    board_src = Path("routers/board.py").read_text()
    board_section = board_src.split("def get_board_asset(", 1)[1].split("@router.post", 1)[0]
    assert "authorize_board_asset(" in board_section
    assert "HT_MODERATION_BOARD_MEDIA_GUARD" not in board_section


def test_phase1a2c_valid_uploaded_intent_s3_head():
    from datetime import datetime, timedelta, timezone
    from unittest.mock import Mock
    from services.moderation_media import verify_upload_object
    repo=Mock()
    repo.get_upload_intent_by_key.return_value={
      "uploader_user_id":"u", "bucket_name":"story-assets", "object_key":"safe/key",
      "purpose":"STORY", "status":"UPLOADED", "content_type":"image/jpeg",
      "expected_byte_size":5,
      "expires_at": (datetime.now(timezone.utc)+timedelta(minutes=2)).isoformat()}
    client=Mock();client.head_object.return_value={"ContentLength":5,"ContentType":"image/jpeg"}
    ok,err,head=verify_upload_object(s3_client=client,repository=repo,bucket="story-assets",
       object_key="safe/key",uploader_user_id="u",purpose="STORY")
    assert ok and err is None and head["ContentLength"] == 5
    client.head_object.assert_called_once_with(Bucket="story-assets",Key="safe/key")


def test_phase1a2c_mismatched_owner_never_calls_s3():
    from unittest.mock import Mock
    from services.moderation_media import verify_upload_object
    repo=Mock(); repo.get_upload_intent_by_key.return_value={
      "uploader_user_id":"other", "bucket_name":"story-assets", "object_key":"safe/key", "purpose":"STORY"}
    client=Mock()
    ok,err,_=verify_upload_object(s3_client=client,repository=repo,bucket="story-assets",
      object_key="safe/key",uploader_user_id="u",purpose="STORY")
    assert not ok and "ownership" in err.lower()
    client.head_object.assert_not_called()


def test_phase1a2c_atomic_attach_query_contract():
    from inspect import getsource
    from repositories.moderation import attach_verified_media
    s=getsource(attach_verified_media)
    assert "status = 'UPLOADED'" in s
    assert "expires_at > now()" in s
    assert "uploader_user_id = %s::uuid" in s
    assert "RETURNING id" in s
    assert "conn.rollback()" in s
