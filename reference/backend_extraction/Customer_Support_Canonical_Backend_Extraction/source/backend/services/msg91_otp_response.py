"""Fail-closed MSG91 OTP response predicates.

Provider-specific success values MUST be confirmed against live/sandbox MSG91
responses before enabling custom-auth. No transport-only success inference.
"""


def confirmed_success(result):
    if not isinstance(result, dict) or result.get("status_code") != 200:
        return False
    body = result.get("response")
    return (isinstance(body, dict)
            and str(body.get("type", "")).strip().lower() == "success"
            and not body.get("error"))
