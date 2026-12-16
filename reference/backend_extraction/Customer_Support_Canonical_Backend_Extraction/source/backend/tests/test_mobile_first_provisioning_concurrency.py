import os
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from unittest.mock import MagicMock, patch

from services.mobile_cognito_provisioning import (
    MobileProvisioningUnavailable,
    ensure_mobile_cognito_principal,
)

OWNER = "11111111-1111-4111-8111-111111111111"
MOBILE = "9876543210"
OP_ID = "33333333-3333-4333-8333-333333333333"


def test_only_one_request_reaches_cognito_creation():
    barrier = Barrier(2)
    lock_winner = iter([1, 0])
    from threading import Lock

    guard = Lock()
    aws_client = MagicMock()

    def reserve(*args):
        barrier.wait(timeout=5)
        return OP_ID, "ht-33333333-3333-4333-8333-333333333333", "reserved"

    def connection_factory():
        conn = MagicMock()
        cursor = conn.cursor.return_value.__enter__.return_value

        def execute(query, params=None):
            if "SET state='creating'" in str(query):
                with guard:
                    cursor.rowcount = next(lock_winner)
            return None

        cursor.execute.side_effect = execute
        return conn

    def attempt(_):
        try:
            return ensure_mobile_cognito_principal(OWNER, MOBILE)
        except MobileProvisioningUnavailable:
            return "rejected"

    with (
        patch(
            "services.mobile_cognito_provisioning.reserve_mobile_owner",
            side_effect=reserve,
        ),
        patch(
            "repositories.profiles._get_connection",
            side_effect=connection_factory,
        ),
        patch.dict(
            os.environ,
            {"COGNITO_USER_POOL_ID": "ap-south-1_TEST"},
        ),
        patch("boto3.client", return_value=aws_client),
        patch(
            "services.mobile_cognito_provisioning.validate_new_cognito_principal",
            return_value="new-test-sub",
        ),
        patch(
            "services.mobile_cognito_provisioning._commit_new_mobile_mapping",
            return_value=None,
        ),
    ):
        with ThreadPoolExecutor(max_workers=2) as executor:
            results = list(executor.map(attempt, range(2)))

    assert results.count("new-test-sub") == 1
    assert results.count("rejected") == 1
    assert aws_client.admin_create_user.call_count == 1
