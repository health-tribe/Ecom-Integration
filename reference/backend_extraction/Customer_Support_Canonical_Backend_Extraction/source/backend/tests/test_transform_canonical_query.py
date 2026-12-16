import ast
import unittest
from pathlib import Path


class TransformCanonicalQueryTests(unittest.TestCase):

    def test_challenge_participant_uses_linked_ids(self):
        source = Path(
            "routers/transformation.py"
        ).read_text()

        tree = ast.parse(source)

        functions = [
            node for node in ast.walk(tree)
            if isinstance(
                node, (ast.FunctionDef, ast.AsyncFunctionDef)
            ) and node.name == "challenge_update"
        ]

        self.assertEqual(len(functions), 1)

        calls = [
            node for node in ast.walk(functions[0])
            if isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and node.func.attr == "in_"
            and len(node.args) == 2
            and isinstance(node.args[0], ast.Constant)
            and node.args[0].value == "user_id"
        ]

        self.assertTrue(
            any(
                isinstance(call.args[1], ast.Call)
                and isinstance(
                    call.args[1].func, ast.Name
                )
                and call.args[1].func.id
                    == "get_linked_user_ids"
                for call in calls
            ),
            "Challenge participant lookup must include "
            "all authorized historical aliases."
        )
