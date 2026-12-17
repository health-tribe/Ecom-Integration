"""Pydantic v2 HTTP schemas for Phase 3B Attachment & Staged Evidence routes (Python 3.9)."""
from typing import Any, Dict, Optional

from pydantic import BaseModel, ConfigDict, Field

from customer_support.domain.enums import AttachmentVisibility, ScanStatus


class AttachmentUploadRequestBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    filename: str = Field(..., min_length=1, max_length=120)
    mime_type: str = Field(..., min_length=3, max_length=128)
    size_bytes: int = Field(..., ge=1, le=26214400)
    sha256: str = Field(..., min_length=64, max_length=64)
    visibility: AttachmentVisibility = AttachmentVisibility.CUSTOMER_PUBLIC
    message_id: Optional[str] = Field(default=None, max_length=64)
    partner_case_id: Optional[str] = Field(default=None, max_length=64)
    partner_id: Optional[str] = Field(default=None, max_length=64)


class TicketAttachmentView(BaseModel):
    id: str
    ticket_id: str
    message_id: Optional[str]
    partner_case_id: Optional[str]
    partner_id: Optional[str]
    uploaded_by_id: str
    uploaded_by_type: str
    object_key: str
    object_version: str = ""
    filename: str
    sha256: str
    mime_type: str
    size_bytes: int
    scan_status: ScanStatus
    scan_job_id: Optional[str] = None
    scan_attempt: int = 0
    verified_object_version: Optional[str] = None
    verified_sha256: Optional[str] = None
    scanner_actor_id: Optional[str] = None
    visibility: AttachmentVisibility
    legal_hold: bool
    created_at: str
    updated_at: str


class AttachmentUploadResponse(BaseModel):
    attachment: TicketAttachmentView
    upload: Dict[str, Any]


class StagedAttachmentView(BaseModel):
    id: str
    customer_id: str
    object_key: str = ""
    object_version: str = ""
    filename: str
    sha256: str
    mime_type: str
    size_bytes: int
    scan_status: ScanStatus
    scan_job_id: Optional[str] = None
    scan_attempt: int = 0
    visibility: AttachmentVisibility
    intended_ticket_id: Optional[str] = None
    promotion_state: str = "NONE"
    promoted_ticket_id: Optional[str]
    legal_hold: bool = False
    created_at: str
    expires_at: str


class StagedUploadResponse(BaseModel):
    staged: StagedAttachmentView
    upload: Dict[str, Any]


class AttachmentDownloadResponse(BaseModel):
    attachment_id: str
    ticket_id: str
    download_url: str
    ttl_seconds: int
    filename: str
    mime_type: str


class ScanResultBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    scan_status: ScanStatus
    attachment_id: Optional[str] = Field(default=None, max_length=64)
    object_key: str = Field(..., min_length=3, max_length=512)
    object_version: str = Field(..., min_length=1, max_length=128)
    sha256: str = Field(..., min_length=64, max_length=64)
    size_bytes: int = Field(..., ge=1, le=26214400)
    scan_job_id: str = Field(..., min_length=3, max_length=128)
    scan_attempt: int = Field(..., ge=1)
    reason: Optional[str] = Field(default=None, max_length=300)


class LegalHoldBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    legal_hold: bool
    reason: str = Field(..., min_length=3, max_length=500)


class DeleteAttachmentBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str = Field(..., min_length=3, max_length=500)
