"""Fail-closed custom challenge state machine (no client metadata trust)."""
from .common import assert_allowed


def lambda_handler(event, context):
    # Reject unknown clients and invalid events, rather than approving a login.
    assert_allowed(event)
    request = event.get('request') or {}
    session = request.get('session') or []
    response = event.setdefault('response', {})
    response.update(issueTokens=False, failAuthentication=True)
    if not session:
        response.update(challengeName='CUSTOM_CHALLENGE', failAuthentication=False)
        return event
    if len(session) == 1:
        entry = session[0]
        if entry.get('challengeName') == 'CUSTOM_CHALLENGE' and entry.get('challengeResult') is True:
            response.update(issueTokens=True, failAuthentication=False)
    return event
