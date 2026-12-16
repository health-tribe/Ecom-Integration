"""Shared MSG91 non-login OTP boundary; no login tokens are minted here."""
import re
from fastapi import HTTPException
from otp_login_service import normalize_mobile_digits, _msg91_auth_key, _msg91_template_id
from msg91_service import get_msg91
from services.msg91_otp_response import confirmed_success
from services.otp_proof_ledger import begin_send, finish_send, claim_verify, mark_uncertain, consume_verified_purpose


async def send_purpose_otp(mobile: str, purpose: str) -> None:
    digits = normalize_mobile_digits(mobile)
    try:
        attempt_id = begin_send(digits, purpose=purpose)
    except RuntimeError as exc:
        if (purpose == 'account_deletion'
                and str(exc) == 'An OTP generation is already active'):
            raise HTTPException(
                status_code=409,
                detail={
                    'code': 'OTP_ALREADY_ACTIVE',
                    'message': 'An OTP is already active. Use it or wait before requesting another.',
                },
            ) from exc
        raise HTTPException(
            status_code=503,
            detail={
                'code': 'OTP_SEND_UNAVAILABLE',
                'message': 'Unable to send verification code. Please try again.',
            } if purpose == 'account_deletion' else 'OTP request unavailable',
        ) from exc
    except Exception as exc:
        raise HTTPException(
            status_code=503,
            detail={
                'code': 'OTP_SEND_UNAVAILABLE',
                'message': 'Unable to send verification code. Please try again.',
            } if purpose == 'account_deletion' else 'OTP request unavailable',
        ) from exc

    try:
        response = await get_msg91(_msg91_auth_key()).send_otp(
            mobile=digits, template_id=_msg91_template_id(),
            otp_length=6, otp_expiry=5,
        )
        accepted = confirmed_success(response)
    except Exception:
        accepted = False

    try:
        finish_send(attempt_id, delivered=accepted)
    except Exception as exc:
        raise HTTPException(
            status_code=503,
            detail={
                'code': 'OTP_SEND_UNAVAILABLE',
                'message': 'Unable to send verification code. Please try again.',
            } if purpose == 'account_deletion' else 'OTP request unavailable',
        ) from exc

    if not accepted:
        raise HTTPException(
            status_code=503,
            detail={
                'code': 'OTP_SEND_UNAVAILABLE',
                'message': 'Unable to send verification code. Please try again.',
            } if purpose == 'account_deletion' else 'OTP provider unavailable',
        )


async def verify_purpose_otp(mobile: str, otp: str, purpose: str) -> None:
    import logging as _otp_logging
    _otp_logger = _otp_logging.getLogger('healthtribe.otp_diagnostic')
    # HEALTHTRIBE_OTP_DIAGNOSTIC_V5
    digits = normalize_mobile_digits(mobile)
    invalid = {
        'code': 'OTP_INVALID_OR_EXPIRED',
        'message': 'Invalid or expired verification code. Request a new code.',
    }
    unavailable = {
        'code': 'OTP_VERIFICATION_UNAVAILABLE',
        'message': 'Unable to verify the code right now. Please try again.',
    }

    def detail(value, legacy):
        return value if purpose == 'account_deletion' else legacy

    if not re.fullmatch(r'[0-9]{6}', str(otp or '')):
        raise HTTPException(
            status_code=401,
            detail=detail(invalid, 'Invalid or expired OTP'),
        )

    try:
        attempt_id = claim_verify(digits, otp, purpose=purpose)
    except RuntimeError as exc:
        if str(exc) == 'No usable OTP generation':
            raise HTTPException(
                status_code=401,
                detail=detail(invalid, 'Invalid or expired OTP'),
            ) from exc
        raise HTTPException(
            status_code=503,
            detail=detail(unavailable, 'OTP verification unavailable'),
        ) from exc
    except Exception as exc:
        raise HTTPException(
            status_code=503,
            detail=detail(unavailable, 'OTP verification unavailable'),
        ) from exc

    try:
        result = await get_msg91(_msg91_auth_key()).verify_otp(
            mobile=digits, otp=otp,
        )
    except Exception as exc:
        if purpose == 'account_deletion':
            _otp_logger.warning('otp_diag stage=provider_exception exception_class=%s', type(exc).__name__)
        try:
            mark_uncertain(attempt_id)
        except Exception:
            pass
        raise HTTPException(
            status_code=503,
            detail=detail(unavailable, 'OTP verification unavailable'),
        ) from exc

    if purpose == 'account_deletion':
        _otp_status = result.get('status_code') if isinstance(result, dict) else None
        _otp_logger.info('otp_diag stage=provider_response http_status=%s accepted=%s', _otp_status if isinstance(_otp_status, int) else 'unknown', confirmed_success(result))
    if not confirmed_success(result):
        try:
            mark_uncertain(attempt_id)
        except Exception:
            pass
        raise HTTPException(
            status_code=401,
            detail=detail(invalid, 'Invalid or expired OTP'),
        )

    try:
        consume_verified_purpose(attempt_id, purpose=purpose)
    except Exception as exc:
        if purpose == 'account_deletion':
            _otp_logger.warning('otp_diag stage=proof_finalize_failed exception_class=%s', type(exc).__name__)
        try:
            mark_uncertain(attempt_id)
        except Exception:
            pass
        raise HTTPException(
            status_code=503,
            detail=detail(unavailable, 'OTP verification unavailable'),
        ) from exc

    if purpose == 'account_deletion':
        _otp_logger.info('otp_diag stage=proof_finalized')
