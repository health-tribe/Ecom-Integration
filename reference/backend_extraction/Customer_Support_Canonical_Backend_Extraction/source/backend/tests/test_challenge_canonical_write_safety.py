import ast
import unittest
from pathlib import Path


class ChallengeCanonicalWriteSafetyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tree = ast.parse(Path("routers/challenges.py").read_text())
        cls.functions = {
            n.name: n for n in cls.tree.body
            if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
        }

    def test_progress_targets_one_participant_primary_key(self):
        fn = self.functions["log_progress"]
        calls = [n for n in ast.walk(fn) if isinstance(n, ast.Call)]
        self.assertTrue(any(isinstance(n.func, ast.Name) and n.func.id == "_single_owned_challenge_participant" for n in calls))
        self.assertTrue(any(isinstance(n.func, ast.Attribute) and n.func.attr == "eq" and len(n.args) == 2 and isinstance(n.args[0], ast.Constant) and n.args[0].value == "id" for n in calls))

    def test_alias_duplicates_fail_before_writes(self):
        fn = self.functions["_single_owned_challenge_participant"]
        self.assertIn("409", ast.unparse(fn))
        self.assertIn("in_(", ast.unparse(fn))

    def test_creator_and_abort_authorization_are_alias_aware(self):
        self.assertIn("get_linked_user_ids", ast.unparse(self.functions["finish_challenge"]))
        self.assertIn("_single_owned_challenge_participant", ast.unparse(self.functions["abort_challenge"]))
