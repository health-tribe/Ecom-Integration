"""Moderation access control service.

Viewer-specific checks for content visibility, tribe access, media
authorization, and user blocking.  All decisions are PostgreSQL-authoritative.

Deny on:
- Missing canonical mapping or ambiguous ownership (fail closed)
- Any bidirectional block relationship
- Hidden/blocked content state
- Missing tribe membership for non-public groups
- Active tribe-level sanctions
"""

from __future__ import annotations

import logging
from typing import Optional

from moderation_schemas.moderation import (
    ContentState,
    ModerationTargetType,
    SnapshotScope,
)

logger = logging.getLogger("healthtribe.moderation.access")


class ModerationAccessService:
    """Stateless access control — all state comes from the repository layer."""

    def __init__(self, repository=None):
        if repository is None:
            from repositories import moderation as _repo
            repository = _repo
        self._repo = repository

    # ------------------------------------------------------------------
    # User block / mute checks
    # ------------------------------------------------------------------

    def check_user_block(
        self,
        viewer_id: str,
        target_id: str,
    ) -> bool:
        """Return True if a bidirectional block exists between the two users.

        Fails closed: database errors propagate as exceptions.
        """
        if viewer_id == target_id:
            return False
        return self._repo.check_block_exists(viewer_id, target_id)

    def check_user_mute(
        self,
        viewer_id: str,
        target_id: str,
    ) -> bool:
        """Return True if the viewer has muted the target (directional)."""
        if viewer_id == target_id:
            return False
        return self._repo.check_mute_exists(viewer_id, target_id)

    # ------------------------------------------------------------------
    # Content visibility
    # ------------------------------------------------------------------

    def can_view_content(
        self,
        viewer_id: str,
        target_type: str,
        target_id: str,
        *,
        content_owner_id: Optional[str] = None,
    ) -> bool:
        """Check whether a viewer may see a specific piece of content.

        Checks in order:
        1. Content moderation state (SOFT_HIDDEN / BLOCKED → deny)
        2. Block relationship between viewer and content owner
        3. Scope-specific checks (tribe membership, audience, etc.)

        If ``content_owner_id`` is not provided, it is resolved from the
        content table.  If resolution fails, access is denied (fail closed).
        """
        # 1. Check moderation state
        state_row = self._repo.get_content_state(target_type, target_id)
        if state_row is not None:
            state = state_row.get("state")
            if state in (ContentState.SOFT_HIDDEN.value, ContentState.BLOCKED.value):
                # Hidden/blocked content is invisible to non-admin viewers
                logger.debug(
                    "Content %s/%s denied: state=%s",
                    target_type, target_id, state,
                )
                return False

        # 2. Resolve owner if not provided
        if content_owner_id is None:
            content_owner_id = self._resolve_content_owner(
                target_type, target_id,
            )
        if content_owner_id is None:
            # Cannot determine owner → fail closed
            logger.warning(
                "Content owner resolution failed for %s/%s — denying access",
                target_type, target_id,
            )
            return False

        # Caller-provided owner must never override the persisted owner.
        if target_type in (ModerationTargetType.STORY.value, ModerationTargetType.BOARD_POST.value):
            persisted_owner = self._resolve_content_owner(target_type, target_id)
            if persisted_owner is None or str(persisted_owner) != str(content_owner_id):
                return False

        # 3. Block check (viewer ↔ content owner)
        if viewer_id != content_owner_id:
            if self._repo.check_block_exists(viewer_id, content_owner_id):
                return False

        # 4. Scope-specific checks for snapshots
        if target_type == ModerationTargetType.SNAPSHOT.value:
            return self._check_snapshot_access(
                viewer_id, target_id, content_owner_id,
            )

        return True

    def _resolve_content_owner(
        self,
        target_type: str,
        target_id: str,
    ) -> Optional[str]:
        """Resolve the canonical owner UUID for a content target."""
        if target_type == ModerationTargetType.SNAPSHOT.value:
            result = self._repo.get_snapshot_owner_and_scope(target_id)
            return result[0] if result else None

        if target_type == ModerationTargetType.STORY.value:
            return self._repo.get_story_owner(target_id)

        if target_type == ModerationTargetType.BOARD_POST.value:
            return self._repo.get_board_post_owner(target_id)

        logger.warning(
            "No owner resolver for target_type=%s", target_type,
        )
        return None

    def _check_snapshot_access(
        self,
        viewer_id: str,
        snapshot_id: str,
        owner_id: str,
    ) -> bool:
        """Scope-specific access check for snapshots."""
        result = self._repo.get_snapshot_owner_and_scope(snapshot_id)
        if result is None:
            return False

        _, scope, target_id = result

        if scope == SnapshotScope.PERSONAL.value:
            # Personal snapshots: only the owner can see them
            return viewer_id == owner_id

        if scope == SnapshotScope.COMMUNITY.value:
            # Community snapshots: any authenticated user (block already checked)
            return True

        if scope == SnapshotScope.TRIBE.value:
            if target_id is None:
                return False
            # Tribe-scoped Snapshots require active JOINED membership.
            # Public discoverability does not grant access to member content.
            if not self._is_tribe_member(viewer_id, target_id):
                return False
            return self.can_view_tribe(viewer_id, target_id)

    # ------------------------------------------------------------------
    # Tribe access
    # ------------------------------------------------------------------

    def can_view_tribe(
        self,
        viewer_id: str,
        tribe_id: str,
    ) -> bool:
        """Check whether a viewer can see a tribe's detail/content.

        Resolves the effective access policy:
        - If ``tribe_access_policy`` row exists → use it
        - Otherwise → fall back to ``tribes.privacy``
        """
        policy = self._repo.get_tribe_access_policy(tribe_id)

        if policy is not None:
            status = policy.get("status", "ACTIVE")
            if status in ("SUSPENDED", "ARCHIVED"):
                return False
            content_vis = policy.get("content_visibility", "MEMBERS_ONLY")
            if content_vis == "PUBLIC":
                return True
            # MEMBERS_ONLY → check membership
            return self._is_tribe_member(viewer_id, tribe_id)

        # Fallback to legacy tribes.privacy
        privacy = self._repo.get_tribe_privacy(tribe_id)
        if privacy is None:
            # Tribe doesn't exist
            return False
        if privacy == "PUBLIC":
            return True
        # PRIVATE / INVITE_ONLY → must be a member
        return self._is_tribe_member(viewer_id, tribe_id)

    def can_list_tribe_members(
        self,
        viewer_id: str,
        tribe_id: str,
    ) -> bool:
        """Check whether a viewer can see a tribe's member list.

        For non-PUBLIC groups, membership is required.
        """
        policy = self._repo.get_tribe_access_policy(tribe_id)
        if policy is not None:
            content_vis = policy.get("content_visibility", "MEMBERS_ONLY")
            if content_vis == "PUBLIC":
                return True
            return self._is_tribe_member(viewer_id, tribe_id)

        privacy = self._repo.get_tribe_privacy(tribe_id)
        if privacy is None:
            return False
        if privacy == "PUBLIC":
            return True
        return self._is_tribe_member(viewer_id, tribe_id)

    def can_post_to_tribe(
        self,
        user_id: str,
        tribe_id: str,
    ) -> tuple[bool, Optional[str]]:
        """Check whether a user can post to a tribe.

        Returns ``(allowed, denial_reason_or_None)``.
        Checks: membership, posting policy, active sanctions.
        """
        membership = self._repo.get_tribe_membership(tribe_id, user_id)
        if membership is None or membership.get("status") != "JOINED":
            return (False, "Not a member of this tribe")

        role = membership.get("role", "MEMBER")

        # Check posting policy
        policy = self._repo.get_tribe_access_policy(tribe_id)
        if policy is not None:
            status = policy.get("status", "ACTIVE")
            if status in ("FROZEN", "SUSPENDED", "ARCHIVED"):
                return (False, f"Tribe is {status.lower()}")

            posting_policy = policy.get("posting_policy", "MEMBERS_ONLY")
            if posting_policy == "OWNER_ONLY" and role != "OWNER":
                return (False, "Only the tribe owner can post")
            if posting_policy == "ADMINS_ONLY" and role not in ("OWNER", "ADMIN"):
                return (False, "Only tribe admins can post")

        # Check active sanctions
        sanctions = self._repo.get_active_tribe_sanctions(tribe_id, user_id)
        for s in sanctions:
            if s.get("action") in ("MUTE_POSTING", "BAN"):
                return (False, f"Posting restricted: {s.get('reason', 'tribe sanction')}")

        return (True, None)

    def can_comment_in_tribe(
        self,
        user_id: str,
        tribe_id: str,
    ) -> tuple[bool, Optional[str]]:
        """Check whether a user can comment in a tribe.

        Returns ``(allowed, denial_reason_or_None)``.
        """
        membership = self._repo.get_tribe_membership(tribe_id, user_id)
        if membership is None or membership.get("status") != "JOINED":
            return (False, "Not a member of this tribe")

        role = membership.get("role", "MEMBER")

        policy = self._repo.get_tribe_access_policy(tribe_id)
        if policy is not None:
            comment_policy = policy.get("comment_policy", "MEMBERS_ONLY")
            if comment_policy == "DISABLED":
                return (False, "Comments are disabled in this tribe")
            if comment_policy == "ADMINS_ONLY" and role not in ("OWNER", "ADMIN"):
                return (False, "Only admins can comment")

        # Check sanctions
        sanctions = self._repo.get_active_tribe_sanctions(tribe_id, user_id)
        for s in sanctions:
            if s.get("action") in ("MUTE_COMMENTING", "BAN"):
                return (False, f"Commenting restricted: {s.get('reason', 'tribe sanction')}")

        return (True, None)

    def _is_tribe_member(
        self,
        user_id: str,
        tribe_id: str,
    ) -> bool:
        """Check whether a user is a JOINED member of a tribe."""
        if not user_id:
            return False
        membership = self._repo.get_tribe_membership(tribe_id, user_id)
        if membership is None:
            return False
        return membership.get("status") == "JOINED"

    # ------------------------------------------------------------------
    # Media authorization
    # ------------------------------------------------------------------

    def can_view_media(
        self,
        viewer_id: str,
        bucket: str,
        object_key: str,
    ) -> bool:
        """Check whether a viewer can access a media file via presigned GET.

        Resolves the object key to a content record, then checks
        visibility through the content access path.

        If the object key cannot be resolved to a content record, access
        is denied (fail closed).
        """
        owner_and_scope = self._resolve_media_owner(bucket, object_key)
        if owner_and_scope is None:
            logger.warning(
                "Media owner resolution failed for %s/%s — denying",
                bucket, object_key,
            )
            return False

        owner_id, target_type, target_id = owner_and_scope

        return self.can_view_content(
            viewer_id,
            target_type,
            target_id,
            content_owner_id=owner_id,
        )

    def _resolve_media_owner(
        self,
        bucket: str,
        object_key: str,
    ) -> Optional[tuple[str, str, str]]:
        """Resolve S3 coordinates to (owner_id, target_type, target_id).

        Uses the upload intent table when available, otherwise attempts
        path-based resolution for known bucket conventions.
        """
        # Try upload intent first (authoritative when v5 tables are live)
        intent = self._repo.get_upload_intent_by_key(bucket, object_key)
        if intent is not None:
            owner = intent.get("uploader_user_id")
            attached_type = intent.get("attached_target_type")
            attached_id = intent.get("attached_target_id")
            if owner and attached_type and attached_id:
                return (owner, attached_type, attached_id)

        # Fallback: path-based resolution for known bucket patterns
        # snapshots/{user_id}/{ts}_{rand}.jpg
        if bucket == "snapshots":
            parts = object_key.split("/", 2)
            if len(parts) >= 2:
                candidate_owner = parts[0]
                # We can't resolve to a specific snapshot from the path alone.
                # Deny until intent table is populated.
                logger.debug(
                    "Snapshot media %s has no intent record — denying",
                    object_key,
                )
                return None

        # story-assets, board-assets: similar pattern
        logger.debug(
            "Cannot resolve media owner for %s/%s",
            bucket, object_key,
        )
        return None
