"""Regression for AWS PostgreSQL/Cognito import boundaries."""
import ast
import unittest
from pathlib import Path


class AWSNativeImportBoundaryTests(unittest.TestCase):
    def test_feature_routers_do_not_import_legacy_supabase_database(self):
        for filename in ("routers/challenges.py", "routers/sessions.py", "routers/nutrition.py"):
            with self.subTest(filename=filename):
                tree = ast.parse(Path(filename).read_text())
                self.assertFalse(any(
                    isinstance(node, ast.ImportFrom) and node.module == "database"
                    for node in ast.walk(tree)
                ), filename)

    def test_cognito_dependency_import_is_not_eager(self):
        tree = ast.parse(Path("auth_deps.py").read_text())
        self.assertFalse(any(
            isinstance(node, ast.ImportFrom) and node.module == "database"
            for node in tree.body
        ))
        self.assertTrue(any(
            isinstance(node, ast.FunctionDef) and node.name == "create_transient_client"
            for node in tree.body
        ))
