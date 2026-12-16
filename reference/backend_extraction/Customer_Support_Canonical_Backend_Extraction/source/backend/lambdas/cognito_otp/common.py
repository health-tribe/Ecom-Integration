"""Cognito CUSTOM_AUTH challenge primitives (UAT-bound, fail closed).

Database credentials come from a dedicated Secrets Manager secret, never from
Lambda environment values or client challenge parameters.
"""
import hashlib
import json
import os
import secrets
import uuid
from functools import lru_cache


def _required(value):
    if not isinstance(value, str) or not value.strip():
        raise ValueError('Missing required Cognito event field')
    return value.strip()


def event_identity(event):
    if not isinstance(event, dict):
        raise ValueError('Invalid Cognito event')
    req = event.get('request') or {}
    return {
        'pool_id': _required(event.get('userPoolId')),
        'client_id': _required((event.get('callerContext') or {}).get('clientId')),
        'username': _required(event.get('userName')),
        'sub': _required((req.get('userAttributes') or {}).get('sub')),
    }


def assert_allowed(event):
    identity = event_identity(event)
    if identity['pool_id'] != _required(os.environ.get('COGNITO_USER_POOL_ID')):
        raise ValueError('Unapproved pool')
    if identity['client_id'] != _required(os.environ.get('COGNITO_CLIENT_ID')):
        raise ValueError('Unapproved client')
    if event.get('triggerSource') not in {
        'DefineAuthChallenge_Authentication',
        'CreateAuthChallenge_Authentication',
        'VerifyAuthChallengeResponse_Authentication',
    }:
        raise ValueError('Unapproved trigger')
    if event.get('request', {}).get('userNotFound') is True:
        raise ValueError('Unknown Cognito user')
    return identity


def digest(value):
    return hashlib.sha256(value.encode('utf-8')).hexdigest()


def fresh_challenge():
    return str(uuid.uuid4()), secrets.token_urlsafe(32)


@lru_cache(maxsize=1)
def _db_credentials():
    import boto3
    from botocore.config import Config

    secret_id = _required(os.environ.get('OTP_DB_SECRET_ARN'))
    region = _required(
        os.environ.get('AWS_REGION') or os.environ.get('AWS_DEFAULT_REGION')
    )
    pool_id = _required(os.environ.get('COGNITO_USER_POOL_ID'))

    approved_databases = {
        'ap-south-1_2VgUbt450': {
            'host': 'health-tribe-db.cray6m0227hq.ap-south-1.rds.amazonaws.com',
            'dbname': 'htpostgres17',
            'username': 'healthtribe_otp_lambda_uat',
        },
    }

    approved_secrets = {
        'ap-south-1_2VgUbt450':
            'arn:aws:secretsmanager:ap-south-1:497119757289:secret:healthtribe/uat/cognito-otp-db-VDpQyk',
    }

    expected = approved_databases.get(pool_id)

    if expected is None or secret_id != approved_secrets.get(pool_id):
        raise ValueError('Unapproved Cognito pool or OTP database secret')

    response = boto3.client(
        'secretsmanager',
        region_name=region,
        config=Config(
            connect_timeout=3,
            read_timeout=5,
            retries={'max_attempts': 2},
        ),
    ).get_secret_value(SecretId=secret_id)

    data = json.loads(_required(response.get('SecretString')))

    if not isinstance(data, dict) or any(
        data.get(k) != v for k, v in expected.items()
    ):
        raise ValueError('OTP database secret identity mismatch')

    if (
        data.get('port') != 5432
        or not isinstance(data.get('password'), str)
        or not data['password']
    ):
        raise ValueError('OTP database secret invalid')

    return data


def get_connection():
    import psycopg2
    values = _db_credentials()
    return psycopg2.connect(
        host=values['host'], port=values['port'], dbname=values['dbname'],
        user=values['username'], password=values['password'],
        connect_timeout=4, sslmode='require',
        application_name='healthtribe-cognito-otp',
    )


def insert_challenge(identity, challenge_id, nonce, ttl_seconds=180):
    conn = get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("""
                    INSERT INTO public.otp_auth_challenges
                    (id, pool_id, client_id, cognito_username, cognito_sub,
                     nonce_digest, expires_at)
                    VALUES (%s::uuid, %s, %s, %s, %s, %s,
                            clock_timestamp() + (%s * interval '1 second'))
                """, (challenge_id, identity['pool_id'], identity['client_id'],
                      identity['username'], identity['sub'], digest(nonce), ttl_seconds))
    finally:
        conn.close()


def redeem_grant(identity, challenge_id, answer, nonce):
    if not isinstance(answer, str) or not (32 <= len(answer) <= 256):
        return False
    if not isinstance(nonce, str) or not (32 <= len(nonce) <= 256):
        return False
    try:
        challenge_uuid = uuid.UUID(challenge_id)
    except (ValueError, TypeError, AttributeError):
        return False
    conn = get_connection()
    try:
        with conn:
            with conn.cursor() as cur:
                cur.execute("""
                    SELECT public.consume_otp_auth_grant(
                        %s::uuid, %s::char(64), %s, %s, %s, %s, %s
                    )
                """, (str(challenge_uuid), digest(answer), identity['pool_id'],
                      identity['client_id'], identity['username'], identity['sub'], nonce))
                row = cur.fetchone()
                return bool(row and row[0] is True)
    finally:
        conn.close()
