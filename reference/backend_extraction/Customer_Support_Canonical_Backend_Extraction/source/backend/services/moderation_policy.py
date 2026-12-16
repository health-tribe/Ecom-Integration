"""Moderation policy evaluation service.

Orchestrates restriction checks and rule evaluation using the moderation
repository.  All decisions are PostgreSQL-authoritative — cache is never
used as an enforcement source.

**Scope exclusion**: posting restrictions apply to social publication only.
Private health logging (``/api/health/*``), wellness, nutrition, and
fitness APIs are NEVER restricted by a social posting freeze.
"""

from __future__ import annotations

import logging
from typing import List, Optional, Set

from moderation_schemas.moderation import (
    InteractionKind,
    RestrictionType,
)

logger = logging.getLogger("healthtribe.moderation.policy")

# Types that are NEVER affected by social posting restrictions.
# These correspond to private health tracking, therapy, nutrition, fitness.
_HEALTH_EXEMPT_TARGET_TYPES: frozenset[str] = frozenset({
    "HEALTH_LOG",
    "WELLNESS_SUBMISSION",
    "NUTRITION_ENTRY",
    "FITNESS_LOG",
    "THERAPY_NOTE",
    "VITAL_READING",
})

# Restriction types that block social posting
_POSTING_RESTRICTION_TYPES: frozenset[str] = frozenset({
    RestrictionType.POSTING_FREEZE.value,
    RestrictionType.POSTING_RESTRICTED.value,
    RestrictionType.SOCIAL_DISABLED.value,
    RestrictionType.PROVISIONAL_SOCIAL_SUSPENSION.value,
})

# Restriction types that block commenting
_COMMENT_RESTRICTION_TYPES: frozenset[str] = frozenset({
    RestrictionType.COMMENT_RESTRICTED.value,
    RestrictionType.SOCIAL_DISABLED.value,
    RestrictionType.PROVISIONAL_SOCIAL_SUSPENSION.value,
})

# Restriction types that block all social interactions
_SOCIAL_DISABLED_TYPES: frozenset[str] = frozenset({
    RestrictionType.SOCIAL_DISABLED.value,
    RestrictionType.PROVISIONAL_SOCIAL_SUSPENSION.value,
})

# Strike ladder: strike count -> restriction duration in days
# 1-2: warning only; 3-6: hide offending content only; 7+=timed restriction
STRIKE_LADDER: dict[int, Optional[int]] = {
    7: 1,
    8: 3,
    9: 7,
}
# 10+ = 30 days
STRIKE_LADDER_DEFAULT_DAYS: int = 30
STRIKE_EXPIRY_DAYS: int = 365

# Rule thresholds
RULE_A_REPORTER_THRESHOLD: int = 3
RULE_B_POST_THRESHOLD: int = 3
RULE_B_WINDOW_HOURS: int = 24
RULE_B_FREEZE_HOURS: int = 12


class ModerationPolicyService:
    """Stateless service — all state comes from the repository layer.

    Each method accepts repository callables so the service can be tested
    with mocked dependencies without importing the repository module
    directly at class level.
    """

    def __init__(self, repository=None):
        """Accept an optional repository module/object for DI in tests."""
        if repository is None:
            from repositories import moderation as _repo
            repository = _repo
        self._repo = repository

    # ------------------------------------------------------------------
    # Restriction checks
    # ------------------------------------------------------------------

    def check_can_publish(
        self,
        user_id: str,
        target_type: str,
    ) -> tuple[bool, Optional[str]]:
        """Check whether a user may create/publish social content.

        Returns ``(allowed, restriction_type_or_None)``.

        Health-exempt target types always return ``(True, None)``.
        """
        if target_type in _HEALTH_EXEMPT_TARGET_TYPES:
            return (True, None)

        active_types = self._repo.get_active_restriction_types(user_id)

        blocking = active_types & _POSTING_RESTRICTION_TYPES
        if blocking:
            # Return the most severe restriction
            for rt in (
                RestrictionType.SOCIAL_DISABLED.value,
                RestrictionType.PROVISIONAL_SOCIAL_SUSPENSION.value,
                RestrictionType.POSTING_FREEZE.value,
                RestrictionType.POSTING_RESTRICTED.value,
            ):
                if rt in blocking:
                    return (False, rt)

        return (True, None)

    def check_can_interact(
        self,
        user_id: str,
        interaction: InteractionKind,
    ) -> tuple[bool, Optional[str]]:
        """Check whether a user may perform a social interaction.

        Returns ``(allowed, restriction_type_or_None)``.
        """
        active_types = self._repo.get_active_restriction_types(user_id)

        if interaction == InteractionKind.COMMENT:
            blocking = active_types & _COMMENT_RESTRICTION_TYPES
        elif interaction in (
            InteractionKind.POST,
        ):
            blocking = active_types & _POSTING_RESTRICTION_TYPES
        elif interaction in (
            InteractionKind.LIKE,
            InteractionKind.FIRE,
            InteractionKind.FOLLOW,
            InteractionKind.MESSAGE,
        ):
            # Only full social disability blocks likes/fires/follows
            blocking = active_types & _SOCIAL_DISABLED_TYPES
        else:
            blocking = set()

        if blocking:
            return (False, next(iter(blocking)))

        return (True, None)

    def get_effective_restrictions(
        self,
        user_id: str,
    ) -> List[dict]:
        """Return all active restrictions for a user.

        The list is authoritative at DB time.  Expired rows are excluded
        by the repository query.
        """
        return self._repo.get_active_restrictions(user_id)

    # ------------------------------------------------------------------
    # Rule evaluation (threshold checks — no writes in Phase 1A)
    # ------------------------------------------------------------------

    def evaluate_rule_a(
        self,
        target_type: str,
        target_id: str,
    ) -> bool:
        """Rule A: 3 distinct canonical reporters on one content target.

        Returns True if the threshold is met (soft-hide + priority case
        should be created by the caller).
        """
        count = self._repo.count_distinct_reporters_for_target(
            target_type, target_id,
        )
        return count >= RULE_A_REPORTER_THRESHOLD

    def evaluate_rule_b(
        self,
        subject_user_id: str,
    ) -> bool:
        """Rule B: 3 distinct reported posts by one user in rolling 24h.

        Returns True if the threshold is met (12h posting freeze should
        be created by the caller).
        """
        count = self._repo.count_distinct_reported_posts_for_user(
            subject_user_id,
            window_hours=RULE_B_WINDOW_HOURS,
        )
        return count >= RULE_B_POST_THRESHOLD

    def evaluate_rule_c(
        self,
        category_severity: str,
    ) -> bool:
        """Rule C: CRITICAL category from trusted server configuration.

        Returns True if the severity is CRITICAL.  The category severity
        is always read from the server-side ``moderation_categories``
        table, never from client input.
        """
        return category_severity == "CRITICAL"

    # ------------------------------------------------------------------
    # Strike ladder calculation (read-only in Phase 1A)
    # ------------------------------------------------------------------

    def calculate_restriction_days(
        self,
        active_strike_count: int,
    ) -> Optional[int]:
        """Calculate the restriction duration in days from the strike ladder.

        Returns None for strikes 1-6 (warning/hide only, no timed restriction).
        Returns the day count for strikes 7+.
        """
        if active_strike_count < 7:
            return None
        return STRIKE_LADDER.get(
            active_strike_count,
            STRIKE_LADDER_DEFAULT_DAYS,
        )

    def should_issue_warning(
        self,
        user_id: str,
    ) -> bool:
        """Check if this is the user's first violation (strikes 1-2 = warning)."""
        state = self._repo.get_user_moderation_state(user_id)
        if state is None:
            return True
        return state.get("first_warning_delivered_at") is None

    def is_rule_firing_duplicate(
        self,
        decision_key: str,
    ) -> bool:
        """Check if a rule firing with this decision_key already occurred."""
        return self._repo.check_rule_firing_exists(decision_key)
