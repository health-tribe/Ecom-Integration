
import hashlib
import json
from datetime import timezone, datetime, timedelta

from schemas.running import RunningCompleteRequest
from services.distance_calculator import haversine_distance


MAX_ACCURACY_METRES = 30.0
MAX_SPEED_METRES_PER_SECOND = 10.0
MAX_GPS_GAP_SECONDS = 30
MIN_MOVEMENT_METRES = 3.0

MAX_SESSION_DURATION_SECONDS = 43200
MAX_BACKDATE_DAYS = 7
CLOCK_SKEW_SECONDS = 300


def validate_running_session(
    request: RunningCompleteRequest
) -> dict:

    started_at = request.started_at.astimezone(timezone.utc)
    ended_at = request.ended_at.astimezone(timezone.utc)

    now = datetime.now(timezone.utc)

    elapsed_seconds = (
        ended_at - started_at
    ).total_seconds()

    # 1. Validate session timestamps

    if elapsed_seconds <= 0:
        raise ValueError(
            "End time must be after start time"
        )

    if elapsed_seconds > MAX_SESSION_DURATION_SECONDS:
        raise ValueError(
            "Running session exceeds maximum duration"
        )

    if ended_at > now + timedelta(
        seconds=CLOCK_SKEW_SECONDS
    ):
        raise ValueError(
            "Running session cannot end in the future"
        )

    if started_at < now - timedelta(
        days=MAX_BACKDATE_DAYS
    ):
        raise ValueError(
            "Running session is too old"
        )

    if request.total_paused_seconds >= elapsed_seconds:
        raise ValueError(
            "Invalid paused duration"
        )

    duration_seconds = int(
        elapsed_seconds - request.total_paused_seconds
    )

    if duration_seconds <= 0:
        raise ValueError(
            "Active running duration must be positive"
        )

    # 2. Initialize validation variables

    total_distance = 0.0

    accepted_points = 0
    rejected_points = 0
    counted_edges = 0
    gap_breaks = 0
    segment_breaks = 0
    teleport_breaks = 0
    max_gap_seconds = 0.0
    route_breaks = []
    accepted_route_points = []

    previous_point = None
    previous_timestamp = None
    previous_segment = None

    validated_points = []

    # 3. Process every GPS point

    for index, point in enumerate(request.points):

        point_data = point.model_dump()

        point_data["is_accepted"] = False
        point_data["rejection_reason"] = None

        recorded_at = point.recorded_at.astimezone(
            timezone.utc
        )

        # Validate sequence

        if point.sequence_number != index:
            raise ValueError(
                "GPS sequence must be continuous "
                "and start at zero"
            )

        # Validate timestamp boundaries

        if not started_at <= recorded_at <= ended_at:
            raise ValueError(
                "GPS point outside session time"
            )

        # Validate timestamp ordering

        if (
            previous_timestamp is not None
            and recorded_at <= previous_timestamp
        ):
            raise ValueError(
                "GPS timestamps must be increasing"
            )

        # Validate segment ordering

        if (
            previous_segment is not None
            and point.segment_index < previous_segment
        ):
            raise ValueError(
                "Invalid GPS segment ordering"
            )

        previous_timestamp = recorded_at
        previous_segment = point.segment_index

        # 4. Check GPS accuracy

        if point.accuracy_metres > MAX_ACCURACY_METRES:

            point_data["rejection_reason"] = (
                "LOW_GPS_ACCURACY"
            )

            rejected_points += 1
            validated_points.append(point_data)

            # Keep previous_point as anchor to prevent low-accuracy anchor-reset bypass.
            continue

        # 5. Accept first point as route anchor

        if previous_point is None:

            point_data["is_accepted"] = True

            accepted_points += 1
            accepted_route_points.append(point)
            validated_points.append(point_data)

            previous_point = point
            continue

        # 6. Handle pause and resume

        if point.segment_index != previous_point.segment_index:

            time_difference = (
                recorded_at
                - previous_point.recorded_at.astimezone(
                    timezone.utc
                )
            ).total_seconds()
            jump_distance = haversine_distance(
                previous_point.latitude,
                previous_point.longitude,
                point.latitude,
                point.longitude
            )
            segment_breaks += 1
            route_breaks.append({
                "sequence_number": point.sequence_number,
                "break_type": "SEGMENT_CHANGE",
                "gap_seconds": round(time_difference, 2),
                "jump_metres": round(jump_distance, 2),
            })

            point_data["is_accepted"] = True

            accepted_points += 1
            accepted_route_points.append(point)
            validated_points.append(point_data)

            previous_point = point
            continue

        # 7. Calculate time difference

        time_difference = (
            recorded_at
            - previous_point.recorded_at.astimezone(
                timezone.utc
            )
        ).total_seconds()

        # Do not calculate distance across long GPS gaps; reject impossible teleport jumps

        if time_difference > MAX_GPS_GAP_SECONDS:

            jump_distance = haversine_distance(
                previous_point.latitude,
                previous_point.longitude,
                point.latitude,
                point.longitude
            )
            max_gap_seconds = max(max_gap_seconds, time_difference)
            implied_speed = jump_distance / time_difference

            if implied_speed > MAX_SPEED_METRES_PER_SECOND:
                point_data["rejection_reason"] = "DISCONTINUITY_TELEPORT"
                rejected_points += 1
                teleport_breaks += 1
                route_breaks.append({
                    "sequence_number": point.sequence_number,
                    "break_type": "TELEPORT_GAP",
                    "gap_seconds": round(time_difference, 2),
                    "jump_metres": round(jump_distance, 2),
                })
                validated_points.append(point_data)
                continue

            gap_breaks += 1
            route_breaks.append({
                "sequence_number": point.sequence_number,
                "break_type": "GPS_GAP",
                "gap_seconds": round(time_difference, 2),
                "jump_metres": round(jump_distance, 2),
            })

            point_data["is_accepted"] = True

            accepted_points += 1
            accepted_route_points.append(point)
            validated_points.append(point_data)

            previous_point = point
            continue

        # 8. Calculate distance between GPS points

        distance = haversine_distance(
            previous_point.latitude,
            previous_point.longitude,
            point.latitude,
            point.longitude
        )

        # 9. Check unrealistic speed

        speed = distance / time_difference

        if speed > MAX_SPEED_METRES_PER_SECOND:

            point_data["rejection_reason"] = (
                "UNREALISTIC_SPEED"
            )

            rejected_points += 1
            validated_points.append(point_data)

            # Keep previous_point as anchor to prevent speed-spike anchor-reset bypass.
            continue

        # 10. Ignore small GPS movements

        movement_threshold = max(
            MIN_MOVEMENT_METRES,
            0.5 * max(
                previous_point.accuracy_metres,
                point.accuracy_metres
            )
        )

        if distance < movement_threshold:

            point_data["rejection_reason"] = (
                "BELOW_MOVEMENT_THRESHOLD"
            )

            rejected_points += 1
            validated_points.append(point_data)

            continue

        # 11. Accept valid running distance

        total_distance += distance
        counted_edges += 1

        point_data["is_accepted"] = True

        accepted_points += 1
        accepted_route_points.append(point)

        validated_points.append(point_data)

        previous_point = point

    # 12. Determine final validation status & route fingerprint

    if teleport_breaks > 0:
        total_distance = 0.0
        validation_status = "REJECTED"
    else:
        total_distance = round(total_distance, 2)
        validation_status = (
            "ACCEPTED"
            if total_distance > 0
            else "REJECTED"
        )

    route_fingerprint = None
    if validation_status == "ACCEPTED" and len(accepted_route_points) >= 2:
        t0 = accepted_route_points[0].recorded_at.astimezone(timezone.utc)
        fingerprint_payload = [
            [
                round(p.latitude, 5),
                round(p.longitude, 5),
                round((p.recorded_at.astimezone(timezone.utc) - t0).total_seconds(), 1),
                p.segment_index,
            ]
            for p in accepted_route_points
        ]
        route_fingerprint = hashlib.sha256(
            json.dumps(
                fingerprint_payload,
                separators=(",", ":"),
                allow_nan=False,
            ).encode("utf-8")
        ).hexdigest()

    validation_details = {
        "total_points": len(request.points),
        "accepted_points": accepted_points,
        "rejected_points": rejected_points,
        "counted_edges": counted_edges,
        "gap_breaks": gap_breaks,
        "segment_breaks": segment_breaks,
        "teleport_breaks": teleport_breaks,
        "max_gap_seconds": round(max_gap_seconds, 2),
        "route_breaks": route_breaks,
    }
    if teleport_breaks > 0:
        validation_details["rejection_reason"] = "ROUTE_DISCONTINUITY_TELEPORT"

    # 13. Return validation result

    return {
        "validation_status": validation_status,
        "distance_metres": total_distance,
        "duration_seconds": duration_seconds,
        "points": validated_points,
        "route_fingerprint": route_fingerprint,
        "validation_details": validation_details,
    }

