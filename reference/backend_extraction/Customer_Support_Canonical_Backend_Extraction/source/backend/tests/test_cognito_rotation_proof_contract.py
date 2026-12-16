"""Contract tests for the CHIA verified-mobile rotation migration."""

from pathlib import Path


SQL = Path(
    "migrations/20261023_verified_mobile_identity_rotation.sql"
).read_text()


def test_rotation_requires_verified_send():
    assert "verified_send_id uuid NOT NULL" in SQL
    assert "s.state = 'verified'" in SQL
    assert "s.expires_at > clock_timestamp()" in SQL


def test_rotation_preserves_canonical_owner():
    assert "NEW.canonical_user_id IS DISTINCT FROM OLD.canonical_user_id" in SQL
    assert "NEW.old_cognito_sub IS DISTINCT FROM OLD.old_cognito_sub" in SQL


def test_rotation_requires_single_use_proof_claim():
    assert "otp_auth_verified_attempts" in SQL
    assert "consumed_at IS NULL" in SQL
    assert "FOR UPDATE" in SQL


def test_rotation_requires_atomic_active_mapping():
    assert "UPDATE public.auth_identities" in SQL
    assert "new_cognito_sub" in SQL


def test_rotation_prevents_reopening_active_state():
    assert "OLD.state = 'active'" in SQL
    assert "Activated Cognito rotation is immutable" in SQL
