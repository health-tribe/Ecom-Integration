from pathlib import Path
from unittest.mock import patch
import pytest


def test_provisioning_never_selects_existing_account_for_password_change():
    source = Path('services/mobile_cognito_provisioning.py').read_text()
    assert "if op_id == 'existing':" in source
    assert "if state != 'reserved':" in source
    assert "state='creating'" in source
    assert "admin_set_user_password" not in source
    assert "MessageAction='SUPPRESS'" in source


def test_migration_enforces_unique_phone_and_owner():
    source = Path('migrations/20261022_mobile_provisioning.sql').read_text()
    assert 'mobile_digest char(64) NOT NULL UNIQUE' in source
    assert 'canonical_user_id uuid NOT NULL UNIQUE' in source


def test_reused_provider_code_is_blocked_across_purposes():
    source = Path('migrations/20261021_otp_proof_generation.sql').read_text()
    assert 'otp_auth_verified_code_once' in source
    assert 'ON public.otp_auth_login_sends(mobile_digest, code_digest)' in source


def test_linking_does_not_use_login_session():
    source = Path('routers/auth.py').read_text()
    part = source.split('async def link_mobile_verify(', 1)[1].split('@router.', 1)[0]
    assert 'await verify_login_otp(' not in part
    assert 'Mobile linking temporarily unavailable' in part
