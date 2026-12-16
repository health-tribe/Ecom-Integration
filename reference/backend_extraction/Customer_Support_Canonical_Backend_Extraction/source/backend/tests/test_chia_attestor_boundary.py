from pathlib import Path

def test_attestor_has_strict_environment_and_independent_token_check():
    code = Path('services/chia_login_attestor.py').read_text()
    assert "verify_pending_access_token(token=access_token" in code
    assert "row[4] != 'created'" in code
    assert "expected_canary_user_id" in code

def test_issuer_denies_public_execute():
    code = Path('migrations/20261026_chia_integrated_pending_auth_REVIEW.sql').read_text()
    assert 'REVOKE ALL ON FUNCTION' in code
    assert 'NO GRANT' in code
