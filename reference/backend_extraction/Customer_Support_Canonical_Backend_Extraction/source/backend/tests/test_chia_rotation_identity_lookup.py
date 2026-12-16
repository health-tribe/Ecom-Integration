"""Completed Cognito migrations remain login-accessible with rotation disabled."""

from unittest.mock import Mock

import pytest

from services.cognito_otp_session import _mapped_identity, OTPAuthUnavailable

OWNER = "11111111-1111-4111-8111-111111111111"


@pytest.mark.parametrize("flag", ["false", "true"])
def test_active_mapping_independent_of_rotation_flag(monkeypatch, flag):
    monkeypatch.setenv("CHIA_IDENTITY_ROTATION_ENABLED", flag)
    cur = Mock()
    cur.fetchone.side_effect = [
        ("new-sub", "legacy@example.invalid"),
        ("new-username",),
    ]

    assert _mapped_identity(cur, OWNER) == ("new-sub", "new-username")
    assert "chia_active_cognito_username" in cur.execute.call_args.args[0]
    assert cur.execute.call_count == 1


@pytest.mark.parametrize("flag", ["false", "true"])
def test_legacy_fallback_independent_of_rotation_flag(monkeypatch, flag):
    monkeypatch.setenv("CHIA_IDENTITY_ROTATION_ENABLED", flag)
    cur = Mock()
    cur.fetchone.side_effect = [
        ("legacy-sub", None),
        (None,),
        (None,),
        ("legacy-username",),
    ]

    assert _mapped_identity(cur, OWNER) == ("legacy-sub", "legacy-username")
    assert any(
        "otp_mobile_provisioning" in call.args[0]
        for call in cur.execute.call_args_list
    )
    assert cur.execute.call_count == 3


def test_legacy_email_mapping_without_rotation(monkeypatch):
    monkeypatch.delenv("CHIA_IDENTITY_ROTATION_ENABLED", raising=False)
    cur = Mock()
    cur.fetchone.side_effect = [
        ("legacy-sub", "existing@example.invalid"),
        (None,),
        (None,),
    ]

    assert _mapped_identity(cur, OWNER) == (
        "legacy-sub", "existing@example.invalid"
    )


def test_missing_mapping_fails_closed():
    cur = Mock()
    cur.fetchone.return_value = None

    with pytest.raises(OTPAuthUnavailable):
        _mapped_identity(cur, OWNER)


def test_manual_cognito_username_resolution():
    cur = Mock()
    cur.fetchone.side_effect = [
        ("new-cognito-sub", None),
        (None,),
        ("ht-33333333-3333-4333-8333-333333333333",),
    ]

    assert _mapped_identity(cur, OWNER) == (
        "new-cognito-sub",
        "ht-33333333-3333-4333-8333-333333333333",
    )

    queries = [call.args[0] for call in cur.execute.call_args_list]

    assert any(
        "chia_manual_cognito_username" in query
        for query in queries
    )

    assert not any(
        "otp_mobile_provisioning" in query
        for query in queries
    )


@pytest.fixture(autouse=True)
def _mock_canonical_subject_lookup(monkeypatch):
    """Keep legacy username tests focused on username resolution.

    The first cursor result in these tests represents the Cognito identity.
    Owner and alias validation is exercised in separate lookup tests.
    """
    def lookup(cur, canonical_user_id):
        row = cur.fetchone()
        if row is None:
            return None
        return str(row[0]), str(canonical_user_id), row[1]

    monkeypatch.setattr(
        "services.cognito_canonical_lookup.find_canonical_cognito_mapping",
        lookup,
    )
