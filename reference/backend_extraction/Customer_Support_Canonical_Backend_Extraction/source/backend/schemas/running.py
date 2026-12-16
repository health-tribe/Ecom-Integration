
from typing import Literal
from uuid import UUID

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    AwareDatetime,
    FiniteFloat,
)


class GPSPoint(BaseModel):

    model_config = ConfigDict(extra="forbid")

    sequence_number: int = Field(ge=0, strict=True)

    segment_index: int = Field(default=0, ge=0, strict=True)

    latitude: FiniteFloat = Field(ge=-90, le=90)

    longitude: FiniteFloat = Field(ge=-180, le=180)

    accuracy_metres: FiniteFloat = Field(
        ge=0,
        le=99999999.99
    )

    altitude_metres: FiniteFloat | None = Field(
        default=None,
        ge=-99999999.99,
        le=99999999.99
    )

    recorded_at: AwareDatetime


class RunningStartRequest(BaseModel):

    model_config = ConfigDict(extra="forbid")

    client_session_id: UUID

    started_at: AwareDatetime


class RunningCompleteRequest(BaseModel):

    model_config = ConfigDict(extra="forbid")

    client_session_id: UUID

    started_at: AwareDatetime

    ended_at: AwareDatetime

    total_paused_seconds: int = Field(
        default=0,
        ge=0,
        strict=True
    )

    points: list[GPSPoint] = Field(
        min_length=2,
        max_length=20000
    )


class RunningSessionResponse(BaseModel):

    session_id: UUID

    client_session_id: UUID

    status: Literal[
        "ACTIVE",
        "COMPLETED",
        "ABORTED"
    ]

    validation_status: Literal[
        "PENDING",
        "ACCEPTED",
        "REJECTED"
    ]

    distance_metres: float

    duration_seconds: int | None = None

    started_at: AwareDatetime

    ended_at: AwareDatetime | None = None

    challenge_sync_status: Literal[
        "NOT_IMPLEMENTED",
        "PENDING",
        "SYNCED",
        "FAILED"
    ] = "NOT_IMPLEMENTED"

    
class RunningRoutePoint(GPSPoint):

    is_accepted: bool

    rejection_reason: str | None = None


class RunningSessionDetailsResponse(BaseModel):

    session: RunningSessionResponse

    points: list[RunningRoutePoint]