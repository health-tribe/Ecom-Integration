"""
MSG91 Service — Email, SMS, and OTP integration.
Uses MSG91 APIs for sending transactional emails, SMS messages, and OTPs.
"""

import os
import httpx
from typing import Optional, List, Dict

from env_config import first_env, load_backend_env

load_backend_env()

MSG91_AUTHKEY = first_env("MSG91_AUTHKEY")
MSG91_BASE = "https://control.msg91.com/api/v5"
MSG91_OTP_BASE = "https://control.msg91.com/api/v5"


class MSG91:
    """MSG91 API client for Email, SMS, and OTP."""

    def __init__(self, authkey: str = None):
        self.authkey = authkey or MSG91_AUTHKEY
        if not self.authkey:
            raise ValueError("MSG91_AUTHKEY not configured")

    @property
    def _headers(self) -> dict:
        return {
            "authkey": self.authkey,
            "Content-Type": "application/json",
            "Accept": "application/json",
        }

    # =============================================
    # SMS
    # =============================================

    async def send_sms(
        self,
        mobile: str,
        template_id: str,
        variables: Optional[Dict[str, str]] = None,
        sender: str = "HLTRB",
    ) -> dict:
        """Send an SMS using MSG91 Flow API.

        Args:
            mobile: Phone number with country code (e.g. "919876543210")
            template_id: MSG91 template/flow ID
            variables: Template variable replacements (e.g. {"name": "John", "otp": "1234"})
            sender: Sender ID (6 chars max)
        """
        payload = {
            "template_id": template_id,
            "short_url": "0",
            "recipients": [
                {
                    "mobiles": mobile,
                    **(variables or {}),
                }
            ],
        }

        async with httpx.AsyncClient() as client:
            resp = await client.post(
                f"{MSG91_BASE}/flow/",
                json=payload,
                headers=self._headers,
                timeout=15,
            )
            return {"status_code": resp.status_code, "response": resp.json() if resp.status_code == 200 else resp.text}

    async def send_sms_bulk(
        self,
        mobiles: List[str],
        template_id: str,
        variables_list: Optional[List[Dict[str, str]]] = None,
    ) -> dict:
        """Send SMS to multiple recipients."""
        recipients = []
        for i, mobile in enumerate(mobiles):
            entry = {"mobiles": mobile}
            if variables_list and i < len(variables_list):
                entry.update(variables_list[i])
            recipients.append(entry)

        payload = {
            "template_id": template_id,
            "short_url": "0",
            "recipients": recipients,
        }

        async with httpx.AsyncClient() as client:
            resp = await client.post(
                f"{MSG91_BASE}/flow/",
                json=payload,
                headers=self._headers,
                timeout=30,
            )
            return {"status_code": resp.status_code, "response": resp.json() if resp.status_code == 200 else resp.text}

    # =============================================
    # EMAIL
    # =============================================

    async def send_email(
        self,
        to: List[dict],
        from_email: str,
        from_name: str,
        subject: str,
        body: Optional[str] = None,
        template_id: Optional[str] = None,
        variables: Optional[Dict[str, str]] = None,
        domain: Optional[str] = None,
    ) -> dict:
        """Send an email via MSG91.

        Args:
            to: List of recipients [{"email": "user@example.com", "name": "User"}]
            from_email: Sender email address
            from_name: Sender display name
            subject: Email subject
            body: HTML body (if not using template)
            template_id: MSG91 email template ID (optional, use instead of body)
            variables: Template variable replacements
            domain: Sending domain configured in MSG91
        """
        payload = {
            "to": to,
            "from": {"email": from_email, "name": from_name},
            "subject": subject,
        }

        if domain:
            payload["domain"] = domain

        if template_id:
            payload["template_id"] = template_id
            if variables:
                payload["variables"] = variables
        elif body:
            payload["body"] = body

        async with httpx.AsyncClient() as client:
            resp = await client.post(
                "https://control.msg91.com/api/v5/email/send",
                json=payload,
                headers=self._headers,
                timeout=15,
            )
            return {"status_code": resp.status_code, "response": resp.json() if resp.status_code == 200 else resp.text}

    # =============================================
    # OTP
    # =============================================

    async def send_otp(
        self,
        mobile: str,
        template_id: str,
        otp_length: int = 6,
        otp_expiry: int = 5,
        email: Optional[str] = None,
    ) -> dict:
        """Send OTP via MSG91.

        Args:
            mobile: Phone number with country code (e.g. "919876543210")
            template_id: MSG91 OTP template ID
            otp_length: OTP digit length (4 or 6)
            otp_expiry: OTP expiry in minutes
            email: Optional email to also send OTP to
        """
        payload = {
            "template_id": template_id,
            "mobile": mobile,
            "otp_length": otp_length,
            "otp_expiry": otp_expiry,
        }
        if email:
            payload["email"] = email

        async with httpx.AsyncClient() as client:
            resp = await client.post(
                f"{MSG91_OTP_BASE}/otp/",
                json=payload,
                headers=self._headers,
                timeout=15,
            )
            return {"status_code": resp.status_code, "response": resp.json() if resp.status_code == 200 else resp.text}

    async def verify_otp(self, mobile: str, otp: str) -> dict:
        """Verify an OTP."""
        params = {"mobile": mobile, "otp": otp}
        async with httpx.AsyncClient() as client:
            resp = await client.get(
                f"{MSG91_OTP_BASE}/otp/verify/",
                params=params,
                headers=self._headers,
                timeout=10,
            )
            return {"status_code": resp.status_code, "response": resp.json() if resp.status_code == 200 else resp.text}

    async def resend_otp(self, mobile: str, retrytype: str = "text") -> dict:
        """Resend OTP. retrytype: 'text' or 'voice'."""
        params = {"mobile": mobile, "retrytype": retrytype}
        async with httpx.AsyncClient() as client:
            resp = await client.get(
                f"{MSG91_OTP_BASE}/otp/retry/",
                params=params,
                headers=self._headers,
                timeout=10,
            )
            return {"status_code": resp.status_code, "response": resp.json() if resp.status_code == 200 else resp.text}


# Singleton instance
def get_msg91(authkey: str = None) -> MSG91:
    return MSG91(authkey=authkey)
