"""Regression for historical-alias challenge read authorization.

These structural checks are complemented by the full backend suite; an
integration test must still validate aggregate participant semantics.
"""
import ast
import unittest
from pathlib import Path


class ChallengeAliasReadsTest(unittest.TestCase):
    def test_alias_aware_query_in_read_routes(self):
        tree = ast.parse(Path("routers/challenges.py").read_text())
        names = {"get_ongoing_challenges", "get_challenge_history", "get_challenge_detail", "get_challenge_result"}
        found = set()
        for node in ast.walk(tree):
            if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) or node.name not in names:
                continue
            found.add(node.name)
            calls = [n for n in ast.walk(node) if isinstance(n, ast.Call) and isinstance(n.func, ast.Attribute) and n.func.attr == "in_"]
            self.assertTrue(any(len(c.args)==2 and isinstance(c.args[0],ast.Constant) and c.args[0].value=="user_id" and isinstance(c.args[1],ast.Call) and isinstance(c.args[1].func,ast.Name) and c.args[1].func.id=="get_linked_user_ids" for c in calls),node.name)
        self.assertEqual(found,names)
