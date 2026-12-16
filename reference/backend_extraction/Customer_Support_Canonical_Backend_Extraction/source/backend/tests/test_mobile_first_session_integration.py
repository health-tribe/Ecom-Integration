from unittest.mock import MagicMock, Mock, patch

import pytest

from services.cognito_canonical_lookup import (
    CanonicalCognitoMappingError,
)
from services.cognito_otp_session import (
    OTPAuthUnavailable,
    _mapped_identity,
)
from services.mobile_cognito_provisioning import (
    ensure_existing_mapped_subject,
)

OWNER = "11111111-1111-4111-8111-111111111111"
ALIAS = "22222222-2222-4222-8222-222222222222"
SUB = "approved-sub"


def test_historical_subject_uses_manual_username():
    cur = Mock()
    cur.fetchone.side_effect = [
        (None,),
        ("approved-mobile-username",),
    ]

    with patch(
        "services.cognito_canonical_lookup.find_canonical_cognito_mapping",
        return_value=(SUB, ALIAS, None),
    ):
        result = _mapped_identity(cur, OWNER)

    assert result == (SUB, "approved-mobile-username")
    assert cur.execute.call_args_list[0].args[1] == (ALIAS, SUB)
    assert cur.execute.call_args_list[1].args[1] == (ALIAS, SUB)


def test_conflicting_subject_rejected_by_otp_session():
    cur = Mock()

    with patch(
        "services.cognito_canonical_lookup.find_canonical_cognito_mapping",
        side_effect=CanonicalCognitoMappingError("Conflicting subjects"),
    ):
        with pytest.raises(OTPAuthUnavailable):
            _mapped_identity(cur, OWNER)


def test_existing_subject_reused_through_alias():
    conn = MagicMock()
    conn.cursor.return_value.__enter__.return_value = MagicMock()

    with (
        patch(
            "repositories.profiles._get_connection",
            return_value=conn,
        ),
        patch(
            "services.cognito_canonical_lookup.find_canonical_cognito_mapping",
            return_value=(SUB, ALIAS, None),
        ) as lookup,
    ):
        result = ensure_existing_mapped_subject(OWNER)

    assert result == SUB
    lookup.assert_called_once()


def test_missing_existing_subject_rejected():
    conn = MagicMock()
    conn.cursor.return_value.__enter__.return_value = MagicMock()

    with (
        patch(
            "repositories.profiles._get_connection",
            return_value=conn,
        ),
        patch(
            "services.cognito_canonical_lookup.find_canonical_cognito_mapping",
            return_value=None,
        ),
    ):
        with pytest.raises(RuntimeError):
            ensure_existing_mapped_subject(OWNER)
