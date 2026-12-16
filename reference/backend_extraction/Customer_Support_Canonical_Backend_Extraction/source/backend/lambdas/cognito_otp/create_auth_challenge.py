"""Create an opaque, account-bound challenge in durable storage."""
from .common import assert_allowed, fresh_challenge, insert_challenge


def lambda_handler(event, context):
    identity = assert_allowed(event)
    if (event.get('request') or {}).get('challengeName') != 'CUSTOM_CHALLENGE':
        raise ValueError('Unexpected challenge type')
    challenge_id, nonce = fresh_challenge()
    insert_challenge(identity, challenge_id, nonce)
    response = event.setdefault('response', {})
    response['publicChallengeParameters'] = {'challenge_id': challenge_id}
    response['privateChallengeParameters'] = {'challenge_id': challenge_id, 'nonce': nonce}
    response['challengeMetadata'] = 'HT_MOBILE_OTP_V1'
    return event
