"""Cognito Verify trigger: preserve ordinary OTP behavior by default.

Pending CHIA is an explicitly enabled, separate path. All errors fail closed.
"""
import os
from .common import assert_allowed, redeem_grant
from .pending_verify_adapter import redeem_pending_grant


def lambda_handler(event, context):
    response = event.setdefault('response', {})
    response['answerCorrect'] = False
    identity = assert_allowed(event)
    request = event.get('request') or {}
    params = request.get('privateChallengeParameters') or {}
    challenge_id = params.get('challenge_id')
    nonce = params.get('nonce')
    answer = request.get('challengeAnswer')

    # Existing mapped identities always use the original function first.
    if redeem_grant(identity, challenge_id, answer, nonce):
        response['answerCorrect'] = True
        return event

    # Separate one-time, exact-sub App Review grant. Normal grants remain unchanged.
    from .apple_review_verify import redeem_review_grant
    if redeem_review_grant(identity, challenge_id, answer, nonce):
        response['answerCorrect'] = True
        return event

    # OFF is the safe default for both live environments. No call to pending SQL.
    if os.environ.get('CHIA_PENDING_AUTH_ENABLED') != 'true':
        return event

    # Pending path may only grant login through a verified, one-time SQL grant.
    # DB errors propagate (Cognito rejects challenge), never yield success.
    response['answerCorrect'] = redeem_pending_grant(
        identity, challenge_id, answer, nonce
    ) is True
    return event
