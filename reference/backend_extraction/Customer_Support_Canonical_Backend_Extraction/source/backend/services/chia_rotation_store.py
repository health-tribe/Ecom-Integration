"""Fail-closed PostgreSQL adapter for Cognito rotation reservations.

The ordinary API may read rotation state. Privileged activation must be
implemented in a separate worker using isolated executor credentials.
"""

from dataclasses import dataclass
from uuid import UUID

from services.chia_rotation_provisioning import Rotation, RotationBlocked


class PostgresRotationStore:
    def __init__(self, connection_factory):
        self._connection_factory = connection_factory

    def get(self, rotation_id: str) -> Rotation:
        operation_id = str(UUID(rotation_id))

        conn = self._connection_factory()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    SELECT id, canonical_user_id, old_cognito_sub,
                           new_cognito_username, state, new_cognito_sub,
                           mobile_digest
                    FROM public.cognito_identity_rotations
                    WHERE id = %s::uuid
                    """,
                    (operation_id,),
                )
                row = cur.fetchone()
        finally:
            conn.close()

        if not row:
            raise RotationBlocked("Rotation reservation unavailable")

        return Rotation(
            id=str(row[0]),
            canonical_user_id=str(row[1]),
            old_sub=str(row[2]),
            username=str(row[3]),
            state=str(row[4]),
            new_sub=str(row[5]) if row[5] else None,
            mobile_digest=str(row[6]).strip(),
        )

    def transition(
        self,
        rotation_id: str,
        old_state: str,
        new_state: str,
        *,
        sub: str | None = None,
    ) -> None:
        """Use the restricted database-owned CAS transition function."""
        operation_id = str(UUID(rotation_id))

        allowed = (
            (old_state == "reserved" and new_state == "creating" and sub is None)
            or (old_state == "creating" and new_state == "uncertain" and sub is None)
            or (
                old_state in ("creating", "uncertain")
                and new_state == "created"
                and bool(sub)
            )
        )

        if not allowed:
            raise RotationBlocked("Unsupported rotation transition")

        conn = self._connection_factory()
        try:
            with conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        SELECT public.chia_transition_cognito_rotation(
                            %s::uuid, %s::text, %s::text, %s::text
                        )
                        """,
                        (operation_id, old_state, new_state, sub),
                    )
        finally:
            conn.close()

    def validate_reservation(self, rotation_id: str):
        """Read the OTP-bound reservation from authoritative PostgreSQL."""
        from services.chia_rotation_reservation import (
            load_verified_reservation,
        )

        return load_verified_reservation(
            self._connection_factory,
            rotation_id,
        )

    def activate_privileged(
        self,
        rotation_id: str,
        new_sub: str,
    ) -> str:
        raise RotationBlocked(
            "Privileged activation requires isolated identity worker"
        )
