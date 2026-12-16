import unittest
from unittest.mock import patch
import canonical_identity as ci

class Cursor:
    def __init__(self, rows): self.rows = rows
    def __enter__(self): return self
    def __exit__(self, *args): return False
    def execute(self, *args): pass
    def fetchall(self): return self.rows

class Conn:
    def __init__(self, rows): self.rows = rows
    def cursor(self): return Cursor(self.rows)
    def close(self): pass

A = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
B = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

class IdentityStrictBehaviorTests(unittest.TestCase):
    def test_verified_alias_resolves(self):
        with patch.object(ci, "_get_connection", return_value=Conn([(A,B)])):
            self.assertEqual(ci.resolve_many_to_canonical_strict([A]), {A:B})

    def test_inactive_or_unmapped_id_fails_closed(self):
        with patch.object(ci, "_get_connection", return_value=Conn([])):
            with self.assertRaises(ci.CanonicalIdentityLookupError):
                ci.resolve_many_to_canonical_strict([A])

    def test_connection_failure_fails_closed(self):
        with patch.object(ci, "_get_connection", side_effect=RuntimeError("offline")):
            with self.assertRaises(ci.CanonicalIdentityLookupError):
                ci.resolve_many_to_canonical_strict([A])

if __name__ == "__main__": unittest.main()
