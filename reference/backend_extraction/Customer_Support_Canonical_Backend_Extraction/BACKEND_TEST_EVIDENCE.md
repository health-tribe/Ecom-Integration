# Health Tribe — Test Evidence (`BACKEND_TEST_EVIDENCE.md`)

## 1. Test Framework & Suite Overview
- **Framework**: `pytest 9.2.0` with `anyio 4.16.0`
- **Discovered Test Files**: `100+` test files in `backend/tests/` and `backend/auth_isolated/tests/`.
- **Safety Policy**: Full suite was **NOT** executed because integration tests in `backend/tests/` connect to PostgreSQL and/or external services.

## 2. Safely Executed Isolated Unit Tests
Executed command:
```powershell
$env:PYTHONPATH="backend"; backend\.venv\Scripts\pytest.exe backend\auth_isolated\tests\test_principal.py -v
```
**Observed Output**:
- `16 passed in 0.08s` (`test_normalization`, `test_bad_mobile_rejected` x4, `test_principal_must_be_confirmed`, `test_passwordless_preflight_passes`, `test_preflight_rejects_password_client`, `test_preflight_rejects_password_only_pool`, `test_preflight_rejects_required_email`, `test_preflight_rejects_aws_failure`, `test_preflight_before_reservation_transition`, `test_successful_provisioning_commits_verified_subject`, `test_ambiguous_create_never_retries`, `test_unreserved_operation_makes_no_aws_calls`, `test_cognito_invalid_sub_never_commits`).

## 3. Discovered Relevant Tests (Not Executed)
- **Auth & Identity**: `backend/tests/test_identity_strict_behavior.py`, `test_mobile_first_provisioning_concurrency.py`, `test_p0_cognito_session_status.py`, `test_otp_transaction_safety.py`
- **Commerce & Payments**: `backend/phase8_api_smoke_test.py`, `backend/phase8_commerce_diagnostics.py` (no dedicated `test_commerce_refunds.py` unit suite found in `backend/tests/`)
- **Wallet & UCGE**: `backend/tests/test_ucge_phase3_wallet.py`, `test_ucge_phase5_rewards.py`, `test_ucge_currency_config.py`, `test_w1_currency_valuation.py`
- **Challenges & Running**: `backend/tests/test_running_integrity.py`, `test_running_ucge_sync.py`, `test_step_challenges.py`, `test_klik_your_meal_challenge.py`
- **Moderation & Erasure**: `backend/tests/test_moderation_b2_idempotency.py`, `test_moderation_b1_transactions.py`, `test_phase6_erasure_lifecycle.py`
- **Storage**: `backend/tests/test_phase7_real_s3_api.py`
