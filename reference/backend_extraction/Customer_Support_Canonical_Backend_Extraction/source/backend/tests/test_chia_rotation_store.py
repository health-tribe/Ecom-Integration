import unittest
from unittest.mock import MagicMock

from services.chia_rotation_store import PostgresRotationStore
from services.chia_rotation_provisioning import RotationBlocked


class TestPostgresRotationStore(unittest.TestCase):

    def setUp(self):
        self.conn = MagicMock()

        # Simulate psycopg2 connection context-manager behavior:
        # commit on success, rollback on exception.
        def transaction_exit(exc_type, exc_value, traceback):
            if exc_type is None:
                self.conn.commit()
            else:
                self.conn.rollback()
            return False

        self.conn.__exit__.side_effect = transaction_exit
        self.cursor = self.conn.cursor.return_value.__enter__.return_value
        self.store = PostgresRotationStore(lambda: self.conn)
        self.rotation_id = "11111111-1111-4111-8111-111111111111"

    def test_get_existing_rotation(self):
        self.cursor.fetchone.return_value = (
            self.rotation_id,
            "22222222-2222-4222-8222-222222222222",
            "legacy-sub",
            "ht-a3f04ab2-3ea2-4415-8afc-070e55018697",
            "reserved",
            None,
            "a" * 64,
        )

        result = self.store.get(self.rotation_id)

        self.assertEqual(result.old_sub, "legacy-sub")
        self.assertEqual(result.state, "reserved")
        self.assertEqual(result.mobile_digest, "a" * 64)

    def test_missing_rotation_rejected(self):
        self.cursor.fetchone.return_value = None

        with self.assertRaises(RotationBlocked):
            self.store.get(self.rotation_id)

    def test_transition_conflict_rejected(self):
        # The restricted PostgreSQL CAS function raises on conflict.
        self.cursor.execute.side_effect = RuntimeError(
            "rotation transition conflict"
        )

        with self.assertRaises(RuntimeError):
            self.store.transition(
                self.rotation_id,
                "reserved",
                "creating",
            )

        self.conn.rollback.assert_called()
        self.conn.close.assert_called_once()

    def test_privileged_activation_unavailable(self):
        with self.assertRaises(RotationBlocked):
            self.store.activate_privileged(
                self.rotation_id,
                "new-sub",
            )


if __name__ == "__main__":
    unittest.main()
