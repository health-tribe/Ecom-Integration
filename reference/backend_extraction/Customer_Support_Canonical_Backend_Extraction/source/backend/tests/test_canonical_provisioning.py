"""Canonical provisioning regression contract tests for the OTP entry path."""
import ast
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]

class ProvisioningContractTests(unittest.TestCase):
    def test_provisioning_is_guarded_and_idempotent(self):
        source = (ROOT / "canonical_identity.py").read_text()
        tree = ast.parse(source)
        funcs = {n.name:n for n in tree.body if isinstance(n, ast.FunctionDef)}
        self.assertIn("ensure_canonical_login_identity", funcs)
        snippet = ast.get_source_segment(source, funcs["ensure_canonical_login_identity"])
        self.assertIn("ON CONFLICT (auth_user_id) DO NOTHING", snippet)
        self.assertIn("FOR UPDATE", snippet)
        self.assertIn("if not row[1]", snippet)
        self.assertIn("conn.rollback()", snippet)

    def test_otp_uses_strict_resolution_then_provisioning(self):
        source = (ROOT / "otp_login_service.py").read_text()
        tree = ast.parse(source)
        funcs = {n.name:n for n in tree.body if isinstance(n, ast.AsyncFunctionDef)}
        snippet = ast.get_source_segment(source, funcs["_complete_phone_login"])
        self.assertIn("_resolve_or_create_verified_mobile_owner(mobile_no)", snippet)
        self.assertIn("issue_mobile_otp_session(", snippet)
        self.assertLess(
            snippet.index("_resolve_or_create_verified_mobile_owner(mobile_no)"),
            snippet.index("issue_mobile_otp_session("),
        )
        self.assertNotIn("canonical_user_id = resolve_canonical_user_id(\n        user_id", snippet)

    def test_profile_failure_is_not_swallowed(self):
        source = (ROOT / "otp_login_service.py").read_text()
        tree = ast.parse(source)
        funcs = {n.name:n for n in tree.body if isinstance(n, ast.FunctionDef)}
        snippet = ast.get_source_segment(source, funcs["_upsert_phone_profile"])
        self.assertIn("raise HTTPException(status_code=503", snippet)

if __name__ == "__main__":
    unittest.main()
