from pathlib import Path


def test_nonlogin_routes_use_shared_purpose_boundary():
    auth = Path('routers/auth.py').read_text()
    account = Path('routers/account.py').read_text()
    for purpose in ('mobile_link', 'password_recovery'):
        assert f'"{purpose}"' in auth or f"'{purpose}'" in auth
    for purpose in ('account_deactivation', 'account_deletion'):
        assert purpose in account
    assert 'verify_purpose_otp' in account
    assert 'verify_purpose_otp' in auth


def test_login_ledger_has_purpose_claim():
    source = Path('services/otp_proof_ledger.py').read_text()
    assert "AND purpose=%s AND state='sent'" in source
    assert 'consume_verified_purpose' in source
