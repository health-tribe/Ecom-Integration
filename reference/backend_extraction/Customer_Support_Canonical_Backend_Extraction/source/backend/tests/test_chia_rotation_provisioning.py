import unittest
from unittest.mock import MagicMock, patch
from types import SimpleNamespace
from services.chia_rotation_provisioning import Rotation, RotationBlocked, reconcile_rotation
from services.otp_proof_ledger import _digest

# Deterministic test-only HMAC key. Never use a real UAT credential.
TEST_OTP_HMAC_KEY = "chia-unit-test-key-only-" + ("x" * 40)



class TestRotation(unittest.TestCase):
    def setUp(self):
        self.key_patch = patch.dict(
            'os.environ',
            {'OTP_AUTH_DIGEST_KEY': TEST_OTP_HMAC_KEY}
        )
        self.key_patch.start()
        self.addCleanup(self.key_patch.stop)

    def test_no_create_when_uncertain(self):
        store = MagicMock()
        store.get.return_value = Rotation('op','owner','old','ht-a3f04ab2-3ea2-4415-8afc-070e55018697','uncertain',None,_digest('phone','919876543210'))
        store.validate_reservation.side_effect = lambda rid: SimpleNamespace(
            rotation_id=store.get.return_value.id,
            canonical_user_id=store.get.return_value.canonical_user_id,
            old_sub=store.get.return_value.old_sub,
            new_username=store.get.return_value.username,
            mobile_digest=store.get.return_value.mobile_digest,
        )
        client = MagicMock()
        with patch('services.chia_rotation_provisioning.validate_rotation_principal', return_value='new'), \
             patch('services.chia_rotation_provisioning._e164', return_value='+919876543210'):
            store.activate_privileged.return_value = 'owner'
            self.assertEqual(reconcile_rotation(store=store,cognito=client,pool_id='uat',rotation_id='op',verified_mobile='9876543210'), 'new')
        client.admin_create_user.assert_not_called()
        store.transition.assert_called_once_with('op','uncertain','created',sub='new')

    def test_reserved_provisions_without_password(self):
        store = MagicMock()
        store.get.return_value = Rotation('op','owner','old','ht-a3f04ab2-3ea2-4415-8afc-070e55018697','reserved',None,_digest('phone','919876543210'))
        store.validate_reservation.side_effect = lambda rid: SimpleNamespace(
            rotation_id=store.get.return_value.id,
            canonical_user_id=store.get.return_value.canonical_user_id,
            old_sub=store.get.return_value.old_sub,
            new_username=store.get.return_value.username,
            mobile_digest=store.get.return_value.mobile_digest,
        )
        store.activate_privileged.return_value = 'owner'
        client=MagicMock()
        with patch('services.chia_rotation_provisioning.validate_rotation_principal', return_value='new'), \
             patch('services.chia_rotation_provisioning._e164', return_value='+919876543210'):
            reconcile_rotation(store=store,cognito=client,pool_id='uat',rotation_id='op',verified_mobile='9876543210')
        kwargs=client.admin_create_user.call_args.kwargs
        self.assertNotIn('TemporaryPassword',kwargs)
        self.assertEqual(kwargs['MessageAction'],'SUPPRESS')

    def test_create_uncertainty_no_second_create(self):
        store=MagicMock()
        store.get.return_value=Rotation('op','owner','old','ht-a3f04ab2-3ea2-4415-8afc-070e55018697','reserved',None,_digest('phone','919876543210'))
        store.validate_reservation.side_effect = lambda rid: SimpleNamespace(
            rotation_id=store.get.return_value.id,
            canonical_user_id=store.get.return_value.canonical_user_id,
            old_sub=store.get.return_value.old_sub,
            new_username=store.get.return_value.username,
            mobile_digest=store.get.return_value.mobile_digest,
        )
        client=MagicMock()
        client.admin_create_user.side_effect=TimeoutError()
        with patch('services.chia_rotation_provisioning._e164',return_value='+919876543210'):
            with self.assertRaises(RotationBlocked):
                reconcile_rotation(store=store,cognito=client,pool_id='uat',rotation_id='op',verified_mobile='9876543210')
        store.transition.assert_any_call('op','creating','uncertain')


    def test_rejects_mismatched_mobile_before_cognito(self):
        store = MagicMock()
        store.get.return_value = Rotation(
            'op', 'owner', 'old', 'ht-a3f04ab2-3ea2-4415-8afc-070e55018697',
            'reserved', None, _digest('phone', '919876543210')
        )
        store.validate_reservation.side_effect = lambda rid: SimpleNamespace(
            rotation_id=store.get.return_value.id,
            canonical_user_id=store.get.return_value.canonical_user_id,
            old_sub=store.get.return_value.old_sub,
            new_username=store.get.return_value.username,
            mobile_digest=store.get.return_value.mobile_digest,
        )
        client = MagicMock()

        with self.assertRaises(RotationBlocked):
            reconcile_rotation(
                store=store,
                cognito=client,
                pool_id='uat',
                rotation_id='op',
                verified_mobile='9123456780'
            )

        client.admin_create_user.assert_not_called()
        client.admin_get_user.assert_not_called()
        store.transition.assert_not_called()
