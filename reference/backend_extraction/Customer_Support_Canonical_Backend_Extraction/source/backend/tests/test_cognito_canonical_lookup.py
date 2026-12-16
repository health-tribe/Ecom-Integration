from unittest.mock import Mock

import pytest

from services.cognito_canonical_lookup import (
    CanonicalCognitoMappingError,
    find_canonical_cognito_mapping,
)

OWNER = "11111111-1111-4111-8111-111111111111"
ALIAS = "22222222-2222-4222-8222-222222222222"


def cursor_for(owner_row, subjects):
    cur = Mock()
    cur.fetchone.return_value = owner_row
    cur.fetchall.return_value = subjects
    return cur


def test_historical_alias_resolves():
    cur = cursor_for(
        (False, False, OWNER, True),
        [("existing-sub", ALIAS, "legacy@example.invalid")],
    )

    assert find_canonical_cognito_mapping(cur, OWNER) == (
        "existing-sub",
        ALIAS,
        "legacy@example.invalid",
    )


def test_new_user_has_no_subject():
    cur = cursor_for((False, False, OWNER, True), [])

    assert find_canonical_cognito_mapping(cur, OWNER) is None


@pytest.mark.parametrize(
    "owner_row",
    [
        None,
        (True, False, OWNER, True),
        (False, True, OWNER, True),
        (False, False, OWNER, False),
        (False, False, ALIAS, True),
    ],
)
def test_invalid_owner_is_rejected(owner_row):
    cur = cursor_for(owner_row, [])

    with pytest.raises(CanonicalCognitoMappingError):
        find_canonical_cognito_mapping(cur, OWNER)


def test_multiple_subjects_are_rejected():
    cur = cursor_for(
        (False, False, OWNER, True),
        [
            ("subject-one", OWNER, None),
            ("subject-two", ALIAS, None),
        ],
    )

    with pytest.raises(CanonicalCognitoMappingError):
        find_canonical_cognito_mapping(cur, OWNER)


def test_missing_subject_is_rejected():
    cur = cursor_for(
        (False, False, OWNER, True),
        [(None, ALIAS, None)],
    )

    with pytest.raises(CanonicalCognitoMappingError):
        find_canonical_cognito_mapping(cur, OWNER)
