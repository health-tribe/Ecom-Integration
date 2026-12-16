"""Offline trigger tests; no AWS credentials or DB network calls."""
import copy
import os
import unittest
from unittest.mock import patch
from lambdas.cognito_otp import define_auth_challenge as define
from lambdas.cognito_otp import create_auth_challenge as create
from lambdas.cognito_otp import verify_auth_challenge_response as verify


def event(source, request):
    return {
        'triggerSource': source, 'userPoolId': 'ap-south-1_test',
        'callerContext': {'clientId': 'test-client'},
        'userName': 'stable-login-identifier',
        'request': {'userAttributes': {'sub': 'stable-test-sub'}, **request},
        'response': {},
    }


class TriggerTests(unittest.TestCase):
    def setUp(self):
        self.env = patch.dict(os.environ, {'COGNITO_USER_POOL_ID': 'ap-south-1_test',
                                            'COGNITO_CLIENT_ID': 'test-client'})
        self.env.start()
        self.addCleanup(self.env.stop)

    def test_define_requests_challenge_without_issuing_tokens(self):
        result = define.lambda_handler(event('DefineAuthChallenge_Authentication', {'session': []}), None)
        self.assertFalse(result['response']['issueTokens'])
        self.assertFalse(result['response']['failAuthentication'])
        self.assertEqual(result['response']['challengeName'], 'CUSTOM_CHALLENGE')

    def test_define_grants_only_one_successful_custom_challenge(self):
        base = event('DefineAuthChallenge_Authentication', {'session': [
            {'challengeName': 'CUSTOM_CHALLENGE', 'challengeResult': True}]})
        self.assertTrue(define.lambda_handler(base, None)['response']['issueTokens'])
        for session in ([{'challengeName': 'CUSTOM_CHALLENGE', 'challengeResult': False}],
                        [{'challengeName': 'PASSWORD_VERIFIER', 'challengeResult': True}],
                        [{'challengeName': 'CUSTOM_CHALLENGE', 'challengeResult': True},
                         {'challengeName': 'CUSTOM_CHALLENGE', 'challengeResult': True}]):
            sample = event('DefineAuthChallenge_Authentication', {'session': session})
            self.assertFalse(define.lambda_handler(sample, None)['response']['issueTokens'])
            self.assertTrue(sample['response']['failAuthentication'])

    def test_create_emits_no_secret_or_contact(self):
        sample = event('CreateAuthChallenge_Authentication', {'challengeName': 'CUSTOM_CHALLENGE'})
        with patch.object(create, 'insert_challenge') as insert:
            result = create.lambda_handler(sample, None)
        self.assertEqual(len(result['response']['publicChallengeParameters']), 1)
        self.assertEqual(result['response']['publicChallengeParameters']['challenge_id'],
                         result['response']['privateChallengeParameters']['challenge_id'])
        self.assertNotIn('nonce', result['response']['publicChallengeParameters'])
        self.assertTrue(result['response']['privateChallengeParameters']['nonce'])
        self.assertEqual(insert.call_count, 1)

    def test_verify_rejects_failed_proof(self):
        sample = event('VerifyAuthChallengeResponse_Authentication', {
            'privateChallengeParameters': {'challenge_id': 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa'},
            'challengeAnswer': 'x' * 43, 'clientMetadata': {'otp_verified': 'true'}})
        with patch.object(verify, 'redeem_grant', return_value=False) as redeem:
            result = verify.lambda_handler(sample, None)
        self.assertFalse(result['response']['answerCorrect'])
        self.assertEqual(redeem.call_count, 1)

    def test_rejects_wrong_client_and_unknown_user(self):
        for source, handler in [
            ('DefineAuthChallenge_Authentication', define.lambda_handler),
            ('CreateAuthChallenge_Authentication', create.lambda_handler),
            ('VerifyAuthChallengeResponse_Authentication', verify.lambda_handler),
        ]:
            sample = event(source, {'session': [], 'challengeName': 'CUSTOM_CHALLENGE'})
            sample['callerContext']['clientId'] = 'wrong-client'
            with self.assertRaises(ValueError):
                handler(sample, None)
            sample['callerContext']['clientId'] = 'test-client'
            sample['request']['userNotFound'] = True
            with self.assertRaises(ValueError):
                handler(sample, None)


if __name__ == '__main__':
    unittest.main()
