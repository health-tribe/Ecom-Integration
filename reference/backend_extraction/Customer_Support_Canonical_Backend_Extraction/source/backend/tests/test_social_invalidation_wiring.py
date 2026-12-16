"""AST regression checks for the five social mutation hooks and privacy update."""
import ast
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'routers' / 'users.py').read_text(encoding='utf-8')
TREE = ast.parse(SOURCE)
FUNCTIONS = {n.name: n for n in TREE.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}


class SocialInvalidationWiringTests(unittest.TestCase):
    def test_every_relationship_mutation_wired(self):
        for name in ('follow_user', 'unfollow_user', 'accept_follow_request',
                     'decline_follow_request', 'remove_follower'):
            with self.subTest(name=name):
                fn = FUNCTIONS[name]
                self.assertIn('request', [a.arg for a in fn.args.args])
                calls = [n for n in ast.walk(fn) if isinstance(n, ast.Call) and
                         isinstance(n.func, ast.Name) and n.func.id == '_invalidate_social_projections']
                self.assertEqual(1, len(calls))
                self.assertEqual(3, len(calls[0].args))

    def test_privacy_update_invalidates_discover(self):
        fn = FUNCTIONS['update_profile_privacy']
        calls = [n for n in ast.walk(fn) if isinstance(n, ast.Call) and
                 isinstance(n.func, ast.Name) and n.func.id == '_invalidate_social_projections']
        self.assertEqual(1, len(calls))
        self.assertTrue(any(k.arg == 'privacy_changed' and isinstance(k.value, ast.Constant) and k.value.value is True
                            for k in calls[0].keywords))

    def test_cache_failures_suppressed(self):
        fn = FUNCTIONS['_invalidate_social_projections']
        self.assertTrue(any(isinstance(n, ast.Try) and n.handlers for n in ast.walk(fn)))
        invoked = {n.func.id for n in ast.walk(fn) if isinstance(n, ast.Call) and isinstance(n.func, ast.Name)}
        self.assertTrue({'invalidate_graph', 'invalidate_friends_for_viewer', 'invalidate_discover_stories'} <= invoked)


if __name__ == '__main__':
    unittest.main()
