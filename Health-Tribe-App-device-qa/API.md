# HealthTribe API Documentation

> **Version**: 4.2.0
> **Base URL**: `https://htt-flutter-production.up.railway.app` (Production) | `http://localhost:8000` (Local)
> **Interactive Docs**: `/docs` (Swagger) | `/api-docs` (Styled)
> **Total Endpoints**: 263
> **Changelog (4.2.0)**: Added Workout Sessions (9), Dashboard (1), Thoughts (12), User alias routes (/api/user/*), OTP-based password change, SMS OTP field rename (phone→mobile, token→otp), `POST /api/auth/resend-otp`, optional `buddy_id` body on `DELETE /api/challenges-v2/buddy/remove`.

---

## Table of Contents

1. [Authentication](#authentication)
2. [Enums](#enums)
3. [Error Handling](#error-handling)
4. [Auth API](#auth-api)
5. [Users API](#users-api)
6. [Health API](#health-api)
7. [Experts API](#experts-api)
8. [Programs API](#programs-api)
9. [Masterclass API](#masterclass-api)
10. [Platform API](#platform-api)
11. [Snapshots API](#snapshots-api)
12. [Challenges & Buddies API](#challenges--buddies-api)
13. [Bug Reports API](#bug-reports-api)
14. [Messaging API](#messaging-api)
15. [Tribes API](#tribes-api)
16. [Notifications API](#notifications-api)
17. [App Actions](#app-actions)
18. [MindMirror API](#mindmirror-api)
19. [TribeFit / Workouts](#tribefit--workouts)
20. [Metadata & Utilities](#metadata--utilities)
21. [Vision Board API](#vision-board-api)
22. [Nutrition API](#nutrition-api)
23. [Admin API](#admin-api)
24. [Slash Demon API](#slash-demon-api)
25. [Workout Sessions API](#workout-sessions-api)
26. [Dashboard API](#dashboard-api)
27. [User (alias) API](#user-alias-api)
28. [Thoughts API](#thoughts-api)
29. [Full Endpoint Reference](#full-endpoint-reference)

---

## Authentication

All authenticated endpoints use **JWT Bearer tokens** via Supabase Auth.

```
Authorization: Bearer <access_token>
```

Obtain `access_token` from `/api/auth/login` or `/api/auth/signup`. Refresh via `/api/auth/refresh`.

### Flutter Setup

```dart
headers: {
  'Content-Type': 'application/json',
  'Authorization': 'Bearer $accessToken',
}
```

---

## Enums

| Enum | Values |
|------|--------|
| `PrivacyType` | `PUBLIC`, `PRIVATE`, `INVITE_ONLY` |
| `MemberStatus` | `NONE`, `REQUESTED`, `INVITED`, `JOINED`, `OWNER` |
| `MemberRole` | `OWNER`, `ADMIN`, `MEMBER` |
| `GoalType` | `WEIGHT_LOSS`, `STAY_ACCOUNTABLE`, `BETTER_SLEEP`, `STRESS_RELIEF`, `MUSCLE_BUILDING`, `ENDURANCE` |
| `ExperienceLevel` | `BEGINNER`, `INTERMEDIATE`, `ADVANCED`, `EXPERT` |
| `NotificationType` | `PUSH_REMINDER`, `SOCIAL_NUDGE`, `CHALLENGE_INVITE`, `FRIEND_REQUEST`, `ACTIVITY_INVITE` |
| `FilterType` | `ALL`, `CHALLENGES`, `INVITES`, `REQUESTS` |
| `FilterTag` | `SLEEP`, `GUIDED`, `RELAX`, `MEDITATION`, `FOCUS` |
| `LevelType` | `BEGINNER`, `INTERMEDIATE`, `ADVANCED` |
| `WorkoutTypeTab` | `GYM_WORKOUT`, `WITH_WEIGHT`, `WORKOUT`, `FREE_WORKOUT` |
| `IntensityLevel` | `LOW`, `MEDIUM`, `HIGH` |
| `ItemTag` | `WORKOUTS`, `REHAB`, `TOP_RATED` |
| `SplitType` | `THREE_DAY_SPLIT`, `FULL_BODY`, `PUSH_PULL_LEGS` |
| `MuscleGroup` | `LEGS`, `CHEST`, `SHOULDER`, `TRICEPS`, `BACK`, `BICEPS`, `REST` |
| `BuddyStatus` | `PENDING`, `ACCEPTED`, `DECLINED`, `REMOVED` |
| `ChallengeStatus` | `ONGOING`, `FINISHED`, `ABORTED` |
| `SessionStatus` (Workout) | `ACTIVE`, `PAUSED`, `COMPLETED`, `ABORTED` |
| `FitnessGoal` | `weight_loss`, `muscle_gain`, `maintenance`, `endurance` |
| `Gender` | `male`, `female`, `other` |
| `DiarySource` (Nutrition) | `manual`, `search`, `ai_scan`, `voice` |
| `PostTarget` | `TRIBE`, `COMMUNITY`, `PERSONAL` |
| `ActionStatus` | `PENDING`, `ACCEPTED`, `DECLINED` |
| `AppointmentStatus` | `pending`, `confirmed`, `completed`, `cancelled` |
| `IssueCategory` | `BUG`, `UI_ISSUE`, `CRASH`, `PERFORMANCE`, `FEATURE_REQUEST`, `OTHER` |
| `IssuePriority` | `LOW`, `MEDIUM`, `HIGH`, `CRITICAL` |
| `IssueStatus` | `OPEN`, `IN_PROGRESS`, `FIXED`, `NOT_FIXED`, `CLOSED`, `DUPLICATE` |

---

## Error Handling

All errors return:

```json
{ "detail": "Human-readable error message" }
```

| Code | Meaning |
|------|---------|
| `400` | Bad Request -- invalid input, missing fields |
| `401` | Unauthorized -- missing/invalid auth |
| `403` | Forbidden -- insufficient permissions or role |
| `404` | Not Found -- resource doesn't exist |
| `409` | Conflict -- duplicate data |
| `422` | Validation Error -- invalid UUID, Pydantic failure |
| `429` | Rate Limited -- AI endpoint throttled |
| `500` | Server Error -- unexpected failure |

### Error Response Guarantees (v4.1)

- All error responses contain human-readable, **generic** messages — no internal stack traces, database errors, or raw exception text is ever exposed to clients.
- All exceptions are logged server-side via Python `logging` module before returning the error response.
- All UUID path/body parameters are validated before any database query. Invalid UUIDs return `422`.
- All mutation endpoints (POST/PUT/DELETE) on user-scoped data verify ownership before executing.

---

## Auth API

**Prefix**: `/api/auth`

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | POST | `/api/auth/signup` | Public | Register new user |
| 2 | POST | `/api/auth/login` | Public | Email/password login |
| 3 | POST | `/api/auth/send-otp` | Public | Send SMS OTP (mobile) |
| 4 | POST | `/api/auth/verify-otp` | Public | Verify SMS OTP (mobile + otp) |
| 5 | POST | `/api/auth/resend-otp` | Public | Resend SMS OTP |
| 6 | POST | `/api/auth/refresh` | Public | Refresh access token |
| 7 | POST | `/api/auth/forgot-password` | Public | Send password reset email |
| 8 | POST | `/api/auth/logout` | Bearer | End session |
| 9 | GET | `/api/auth/session` | Bearer | Validate session, get profile + roles |
| 10 | PUT | `/api/auth/update-password` | Bearer | **DEPRECATED** (410 Gone) — use OTP-based `/api/user/changepassword` flow |
| 11 | GET | `/api/auth/roles` | Bearer | Get user's roles |
| 12 | GET | `/api/auth/validate-access/{resource}/{resource_id}` | Bearer | Check access to resource |

### POST `/api/auth/signup`

**Request:**
```json
{
  "email": "user@example.com",
  "password": "SecurePass123!",
  "full_name": "John Doe",
  "mobile_no": "+919876543210"
}
```

| Field | Type | Required | Validation |
|-------|------|----------|------------|
| `email` | string | Yes | Valid email |
| `password` | string | Yes | Min 6 chars |
| `full_name` | string | Yes | Max 100 chars |
| `mobile_no` | string | No | Max 15 chars |

**Response (201):**
```json
{
  "user": { "id": "uuid", "email": "user@example.com" },
  "session": {
    "access_token": "eyJ...",
    "refresh_token": "abc..."
  },
  "message": "Signed up successfully"
}
```

### POST `/api/auth/login`

**Request:**
```json
{
  "email": "user@example.com",
  "password": "SecurePass123!"
}
```

**Response (200):**
```json
{
  "user": { "id": "uuid", "email": "user@example.com" },
  "session": {
    "access_token": "eyJ...",
    "refresh_token": "abc..."
  },
  "roles": ["user", "expert"]
}
```

**Errors:** `400` missing fields, `401` invalid credentials or email not confirmed.

### POST `/api/auth/send-otp`

> **Breaking change (v4.2)**: Request field renamed `phone` → `mobile`. Input is now a **10-digit national number**; the server prepends `+91` before calling Supabase. Old `phone` field no longer accepted.

**Request:**
```json
{
  "mobile": "9876543210"
}
```

| Field | Type | Required | Validation |
|-------|------|----------|------------|
| `mobile` | string | Yes | Exactly 10 digits, no leading `+` or country code |

**Response (200):**
```json
{
  "message": "OTP sent successfully"
}
```

**Errors:** `400` invalid mobile format (not 10 digits), `429` rate limited.

### POST `/api/auth/verify-otp`

> **Breaking change (v4.2)**: Request fields renamed `phone` → `mobile`, `token` → `otp`. Response field `user.phone` → `user.mobile`.

**Request:**
```json
{
  "mobile": "9876543210",
  "otp": "123456"
}
```

**Response (200):**
```json
{
  "user": { "id": "uuid", "mobile": "9876543210" },
  "session": {
    "access_token": "eyJ...",
    "refresh_token": "abc..."
  },
  "roles": ["user"]
}
```

**Errors:** `400` missing fields, `401` invalid or expired OTP.

### POST `/api/auth/resend-otp`

Resend the SMS OTP to the same mobile number. Subject to the same rate limits as `send-otp`.

**Request:**
```json
{
  "mobile": "9876543210"
}
```

**Response (200):** `{ "message": "OTP resent" }`

**Errors:** `400` invalid mobile format, `429` rate limited.

### POST `/api/auth/refresh`

**Request:**
```json
{ "refresh_token": "abc..." }
```

**Response (200):**
```json
{
  "session": {
    "access_token": "eyJ...",
    "refresh_token": "new_abc..."
  }
}
```

### POST `/api/auth/forgot-password`

**Request:**
```json
{
  "email": "user@example.com",
  "redirect_to": "https://app.example.com/reset"
}
```

**Response (200):** `{ "message": "Password reset email sent" }`

Always returns success to prevent email enumeration.

### GET `/api/auth/session`

**Response (200):**
```json
{
  "user": { "id": "uuid" },
  "profile": {
    "id": "uuid",
    "full_name": "John Doe",
    "email": "user@example.com",
    "mobile_no": "+919876543210",
    "avatar_url": null,
    "created_at": "2026-01-01T00:00:00Z"
  },
  "roles": ["user"]
}
```

### PUT `/api/auth/update-password` (DEPRECATED — returns 410 Gone)

> **Removed in v4.2.** This endpoint returns `410 Gone` and forwards clients to the OTP-based password change flow. Use:
> 1. `POST /api/user/changepassword/request-otp` — server sends OTP to registered mobile
> 2. `POST /api/user/changepassword` with `{ otp, new_password }`
>
> See [User (alias) API](#user-alias-api) for full details.

**Response (410):**
```json
{
  "error": {
    "code": "GONE",
    "message": "Use /api/user/changepassword/request-otp and /api/user/changepassword"
  }
}
```

### GET `/api/auth/roles`

**Response (200):** `{ "roles": ["user", "expert"] }`

### GET `/api/auth/validate-access/{resource}/{resource_id}`

| URL Param | Values |
|-----------|--------|
| `resource` | `masterclass`, `program`, `expert` |
| `resource_id` | UUID |

**Response (200):**
```json
{
  "has_access": true,
  "resource": "program",
  "resource_id": "uuid"
}
```

**Access logic:**
- `masterclass`: User has `user_masterclass_access` record
- `program`: User has `program_enrollments` with `is_paid = true`
- `expert`: User has appointment or enrolled in a mapped program

---

## Users API

**Prefix**: `/api/users-v2` | **Auth**: Bearer (all endpoints)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/users-v2/profile` | Get own profile |
| 2 | PUT | `/api/users-v2/profile` | Update profile |
| 3 | GET | `/api/users-v2/roles` | Get roles |
| 4 | GET | `/api/users-v2/vitals` | List vitals |
| 5 | POST | `/api/users-v2/vitals` | Add vital record |
| 6 | GET | `/api/users-v2/documents` | List documents |
| 7 | POST | `/api/users-v2/documents` | Upload document metadata |
| 8 | DELETE | `/api/users-v2/documents/{doc_id}` | Delete document |
| 9 | GET | `/api/users-v2/notifications` | List notifications |
| 10 | PUT | `/api/users-v2/notifications/{id}/read` | Mark notification read |
| 11 | PUT | `/api/users-v2/notifications/read-all` | Mark all read |
| 12 | GET | `/api/users-v2/activity` | Activity log |
| 13 | GET | `/api/users-v2/certificates` | User's certificates |
| 14 | GET | `/api/users-v2/reminder-preferences` | Get reminder preferences |
| 15 | PUT | `/api/users-v2/reminder-preferences` | Update reminder preferences |
| 16 | GET | `/api/users-v2/dashboard-summary` | Aggregated dashboard data |

### GET `/api/users-v2/profile`

**Response (200):**
```json
{
  "id": "uuid",
  "full_name": "John Doe",
  "email": "user@example.com",
  "mobile_no": "+919876543210",
  "avatar_url": null,
  "created_at": "2026-01-01T00:00:00Z"
}
```

### PUT `/api/users-v2/profile`

**Request** (all fields optional):
```json
{
  "full_name": "Jane Doe",
  "mobile_no": "+919876543211",
  "avatar_url": "https://..."
}
```

### GET `/api/users-v2/vitals`

| Query Param | Type | Default | Notes |
|-------------|------|---------|-------|
| `metric_type` | string | -- | Filter by type (e.g. `weight`, `blood_pressure`) |
| `limit` | int | 30 | Max records |

### POST `/api/users-v2/vitals`

**Request:**
```json
{
  "metric_type": "weight",
  "value": 72.5,
  "unit": "kg",
  "source": "manual",
  "recorded_at": "2026-03-01T10:00:00Z"
}
```

**Response (201):** Created vital record with `id` and timestamps.

### POST `/api/users-v2/documents`

**Request:**
```json
{
  "title": "Blood Report Q1",
  "file_url": "https://...",
  "file_type": "pdf"
}
```

**Response (201):** Created document record.

### GET `/api/users-v2/notifications`

| Query Param | Type | Notes |
|-------------|------|-------|
| `unread` | bool | Filter unread only |

### PUT `/api/users-v2/reminder-preferences`

**Request:**
```json
{
  "daily_reminder_enabled": true,
  "daily_reminder_time": "09:00",
  "inactivity_nudge_enabled": true,
  "inactivity_nudge_days": 3,
  "milestone_reminder_enabled": true,
  "deadline_reminder_enabled": true,
  "timezone": "Asia/Kolkata"
}
```

### GET `/api/users-v2/dashboard-summary`

**Response (200):**
```json
{
  "enrolled_programs": [
    { "id": "uuid", "program_id": "uuid", "is_paid": true, "programs": { "title": "..." } }
  ],
  "upcoming_appointments": [
    { "id": "uuid", "scheduled_at": "...", "status": "confirmed", "expert_name": "Dr. X", "expert_avatar": "..." }
  ],
  "unread_notifications": 5,
  "total_certificates": 2,
  "masterclass_access_count": 3
}
```

---

## Health API

**Prefix**: `/api/health` | **Auth**: Bearer (all endpoints)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/health/vitals` | List vitals |
| 2 | POST | `/api/health/vitals` | Add vital record |
| 3 | DELETE | `/api/health/vitals/{id}` | Delete vital |
| 4 | GET | `/api/health/documents` | List documents |
| 5 | POST | `/api/health/documents` | Upload document metadata |
| 6 | DELETE | `/api/health/documents/{id}` | Delete document |
| 7 | GET | `/api/health/vital-sharing` | List sharing preferences |
| 8 | PUT | `/api/health/vital-sharing` | Set sharing preference |
| 9 | GET | `/api/health/document-sharing` | List active shares |
| 10 | POST | `/api/health/document-sharing` | Share document with expert |
| 11 | PUT | `/api/health/document-sharing/{id}/revoke` | Revoke sharing |
| 12 | GET | `/api/health/comments` | List health comments |
| 13 | POST | `/api/health/comments` | Add comment |
| 14 | GET | `/api/health/sharing-audit` | Audit trail |
| 15 | GET | `/api/health/prescriptions/{appointmentId}` | View prescription |
| 16 | GET | `/api/health/food-recommendations` | Food recommendations |
| 17 | GET | `/api/health/insights` | Health insights |
| 18 | GET | `/api/health/disease-profile` | Saved disease profile |
| 19 | POST | `/api/health/disease-profile/generate` | AI-generate disease profile |
| 20 | POST | `/api/health/reanalyze` | AI consolidated analysis |
| 21 | POST | `/api/health/parse-lab-report` | AI-parse lab reports |
| 22 | POST | `/api/health/chat` | AI health chat (SSE) |

### PUT `/api/health/vital-sharing`

**Request:**
```json
{
  "expert_id": "uuid",
  "metric_type": "weight",
  "is_shared": true
}
```

### POST `/api/health/document-sharing`

**Request (201):**
```json
{
  "document_id": "uuid",
  "expert_id": "uuid"
}
```

### POST `/api/health/comments`

**Request (201):**
```json
{
  "content": "Feeling better today",
  "expert_id": "uuid"
}
```

Response includes enriched `author_name` and `author_avatar`.

### GET `/api/health/comments`

| Query Param | Type | Notes |
|-------------|------|-------|
| `expert_id` | UUID | Filter by expert |

### GET `/api/health/sharing-audit`

| Query Param | Type | Default |
|-------------|------|---------|
| `limit` | int | 50 |

### GET `/api/health/food-recommendations`

| Query Param | Type | Notes |
|-------------|------|-------|
| `insight_id` | UUID | Filter by insight |

### GET `/api/health/insights`

| Query Param | Type | Default |
|-------------|------|---------|
| `limit` | int | 20 |

### GET `/api/health/disease-profile`

| Query Param | Type | Options |
|-------------|------|---------|
| `time_range` | string | `24h`, `7d`, `30d` |

**Response (200):**
```json
{
  "id": "uuid",
  "summary": "AI-generated health overview",
  "diagnosed_conditions": [
    { "condition": "name", "status": "active", "severity": "mild", "evidence": "...", "emoji": "..." }
  ],
  "nutrition_deficiencies": [
    { "nutrient": "name", "current_value": "...", "normal_range": "...", "severity": "moderate", "recommendation": "...", "emoji": "..." }
  ],
  "risk_factors": [
    { "factor": "name", "level": "low", "detail": "...", "emoji": "..." }
  ],
  "reports_analyzed": 5,
  "time_range": "30d",
  "created_at": "2026-03-01T00:00:00Z"
}
```

### POST `/api/health/disease-profile/generate`

**Request:**
```json
{
  "time_range": "30d",
  "force": false
}
```

**Response:** Same as GET disease-profile, plus `"cached": true/false` and `"success": true`. Set `force: true` to regenerate.

### POST `/api/health/reanalyze`

**Request:** `{}` (empty body)

**Response (200):**
```json
{
  "success": true,
  "consolidated_summary": "Comprehensive health summary...",
  "key_concerns": ["concern 1", "concern 2"],
  "improvements": ["improvement 1"],
  "other_findings": [
    { "category": "...", "test_name": "...", "value": "...", "unit": "...", "status": "normal", "interpretation": "...", "severity": "info" }
  ],
  "food_recommendations": {
    "recommended": [{ "food_name": "...", "emoji": "...", "reason": "...", "severity": "info" }],
    "avoid": [{ "food_name": "...", "emoji": "...", "reason": "...", "severity": "warning" }],
    "moderate": [{ "food_name": "...", "emoji": "...", "reason": "...", "severity": "info" }]
  },
  "insight_id": "uuid"
}
```

**Errors:** `400` (no health data), `429` (rate limited)

### POST `/api/health/parse-lab-report`

**Request:**
```json
{
  "document_ids": ["uuid-1", "uuid-2"]
}
```

**Response (200):**
```json
{
  "success": true,
  "insights": [
    { "id": "uuid", "summary": "...", "other_findings": [...], "report_date": "2026-03-01", "label": "CBC" }
  ],
  "vitals_extracted": 5
}
```

### POST `/api/health/chat` (SSE Stream)

**Request:**
```json
{
  "messages": [
    { "role": "user", "content": "What does my recent blood work show?" }
  ]
}
```

**Response:** Server-Sent Events (OpenAI-compatible format):
```
data: {"choices":[{"delta":{"content":"Based on your recent..."}}]}
data: {"choices":[{"delta":{"content":" blood work results..."}}]}
data: [DONE]
```

**Flutter SSE Implementation:**
```dart
final response = await dio.post(
  '/api/health/chat',
  data: {'messages': conversationHistory},
  options: Options(
    responseType: ResponseType.stream,
    headers: {'Authorization': 'Bearer $accessToken'},
  ),
);

final stream = response.data.stream;
await for (final chunk in stream.transform(utf8.decoder)) {
  for (final line in chunk.split('\n')) {
    if (line.startsWith('data: ') && line != 'data: [DONE]') {
      final json = jsonDecode(line.substring(6));
      final content = json['choices']?[0]?['delta']?['content'] ?? '';
      // Append content to UI
    }
  }
}
```

AI responses include safety disclaimers and will not provide medical diagnoses.

---

## Experts API

**Prefix**: `/api/experts`

### Public Endpoints (No Auth)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/experts/categories` | All expert categories |
| 2 | GET | `/api/experts/list` | Browse experts |
| 3 | GET | `/api/experts/detail/{expert_id}` | Expert profile + availability |
| 4 | GET | `/api/experts/availability/{expert_id}` | Expert time slots |

### GET `/api/experts/list`

| Query Param | Type | Notes |
|-------------|------|-------|
| `category_id` | UUID or `"all"` | Filter by category |
| `search` | string | Search name/category/specialization |

**Response (200):**
```json
[
  {
    "id": "uuid",
    "full_name": "Dr. Shreya Naik",
    "avatar_url": "...",
    "bio": "...",
    "specializations": ["Cardiology"],
    "certifications": ["DM Cardio"],
    "category_id": "uuid",
    "category_name": "Doctor",
    "category_icon": "stethoscope"
  }
]
```

### User Endpoints (Bearer Auth)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 5 | POST | `/api/experts/book` | Book appointment |
| 6 | GET | `/api/experts/appointments` | List appointments |
| 7 | PUT | `/api/experts/appointments/{id}/cancel` | Cancel appointment |
| 8 | GET | `/api/experts/remarks/{appointment_id}` | View remarks/prescription |
| 9 | GET | `/api/experts/my-experts` | Experts assigned to user |

### POST `/api/experts/book`

**Request:**
```json
{
  "expert_id": "uuid",
  "scheduled_at": "2026-03-15T10:00:00Z",
  "duration_minutes": 30,
  "notes": "First consultation"
}
```

| Field | Validation |
|-------|------------|
| `scheduled_at` | Must be in the future |
| `duration_minutes` | Must be 15, 30, 45, or 60 |

**Response (201):** Created appointment object.

### GET `/api/experts/appointments`

| Query Param | Type | Notes |
|-------------|------|-------|
| `status` | string | `pending`, `confirmed`, `completed`, `cancelled` |

### Expert-Role Endpoints (Bearer + `expert` role)

These endpoints require the user to have an `expert` role. Returns `403` if not an expert.

| # | Method | Path | Description |
|---|--------|------|-------------|
| 10 | GET | `/api/experts/expert/profile` | Own expert profile |
| 11 | PUT | `/api/experts/expert/profile` | Update bio/specializations/certifications |
| 12 | GET | `/api/experts/expert/availability` | Own availability slots |
| 13 | POST | `/api/experts/expert/availability` | Add availability slot |
| 14 | DELETE | `/api/experts/expert/availability/{slot_id}` | Remove slot |
| 15 | GET | `/api/experts/expert/appointments` | Expert's appointments |
| 16 | PUT | `/api/experts/expert/appointments/{id}` | Update status/meeting link |
| 17 | POST | `/api/experts/expert/remarks` | Add/update appointment remarks |
| 18 | GET | `/api/experts/expert/clients` | List clients |
| 19 | GET | `/api/experts/expert/data-permissions` | Data access permissions |
| 20 | GET | `/api/experts/expert/shared-vitals/{user_id}` | View user's shared vitals |
| 21 | GET | `/api/experts/expert/shared-documents/{user_id}` | View user's shared documents |

### PUT `/api/experts/expert/profile`

**Request:**
```json
{
  "bio": "Updated bio...",
  "specializations": ["Cardiology", "Internal Medicine"],
  "certifications": ["MD", "DM Cardio"]
}
```

### PUT `/api/experts/expert/appointments/{id}`

**Request:**
```json
{
  "status": "confirmed",
  "meeting_link": "https://meet.google.com/..."
}
```

Status values: `pending`, `confirmed`, `completed`, `cancelled`.

### POST `/api/experts/expert/remarks`

**Request (201):**
```json
{
  "appointment_id": "uuid",
  "remarks": "Patient shows improvement...",
  "sections": {
    "observations": { "content": "...", "shared": true },
    "recommendations": { "content": "...", "shared": true }
  },
  "prescriptions": [
    { "name": "Med A", "dosage": "500mg", "shared": true }
  ],
  "shared_with_user": true
}
```

---

## Programs API

**Prefix**: `/api/programs`

### Public Endpoints (No Auth)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/programs/list` | Published programs |
| 2 | GET | `/api/programs/detail/{program_id}` | Full detail with phases, milestones, pricing, experts |

### GET `/api/programs/detail/{program_id}`

**Response (200):**
```json
{
  "id": "uuid",
  "title": "Lifestyle Upgrade",
  "description": "...",
  "price": 15000,
  "gst_percent": 18,
  "phases": [...],
  "milestones": [...],
  "pricing": [...],
  "experts": [
    {
      "id": "uuid",
      "full_name": "Dr. X",
      "avatar_url": "...",
      "specializations": [...],
      "mappings": [{ "phase_id": "...", "milestone_id": "..." }]
    }
  ]
}
```

### Protected Endpoints (Bearer Auth)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 3 | GET | `/api/programs/enrollments` | All user enrollments |
| 4 | GET | `/api/programs/enrollment/{program_id}` | Single enrollment status |
| 5 | GET | `/api/programs/sessions/{program_id}` | Sessions with expert names |
| 6 | GET | `/api/programs/my-sessions/{program_id}` | User's session participation |
| 7 | GET | `/api/programs/experts/{program_id}` | Experts mapped to program |
| 8 | POST | `/api/programs/request-expert` | Request expert assignment |
| 9 | POST | `/api/programs/request-completion` | Request session completion |
| 10 | GET | `/api/programs/progress-summary/{program_id}` | Completion percentage |

### POST `/api/programs/request-expert`

**Request (201):**
```json
{
  "program_id": "uuid",
  "milestone_id": "uuid"
}
```

### POST `/api/programs/request-completion`

**Request (201):**
```json
{
  "session_id": "uuid"
}
```

### GET `/api/programs/progress-summary/{program_id}`

**Response (200):**
```json
{
  "total": 12,
  "completed": 5,
  "percentage": 42
}
```

---

## Masterclass API

**Prefix**: `/api/masterclass`

### Public Endpoints (No Auth)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/masterclass/list` | Published masterclasses |
| 2 | GET | `/api/masterclass/detail/{masterclass_id}` | Masterclass + module list |

### Protected Endpoints (Bearer Auth)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 3 | GET | `/api/masterclass/access` | Masterclasses user has access to |
| 4 | GET | `/api/masterclass/module/{module_id}` | Full module content (requires access) |
| 5 | GET | `/api/masterclass/progress/{masterclass_id}` | User's progress records |
| 6 | POST | `/api/masterclass/progress` | Mark module as complete |
| 7 | DELETE | `/api/masterclass/progress/module/{module_id}` | Unmark module completion |
| 8 | GET | `/api/masterclass/certificates` | User's certificates |
| 9 | GET | `/api/masterclass/progress-summary/{masterclass_id}` | Completion percentage |

### POST `/api/masterclass/progress`

**Request (201):**
```json
{
  "masterclass_id": "uuid",
  "module_id": "uuid"
}
```

### GET `/api/masterclass/progress-summary/{masterclass_id}`

**Response (200):**
```json
{
  "total": 7,
  "completed": 4,
  "percentage": 57
}
```

Module content (`GET /module/{id}`) returns `403` if user lacks `user_masterclass_access` record.

---

## Platform API

**Prefix**: `/api/platform` | **Auth**: None (all public)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/platform/settings` | Platform settings |
| 2 | GET | `/api/platform/reviews` | Approved reviews |
| 3 | GET | `/api/platform/campaigns/active` | Active campaigns |
| 4 | GET | `/api/platform/campaign/{slug}` | Campaign by slug |

### GET `/api/platform/settings`

| Query Param | Type | Notes |
|-------------|------|-------|
| `keys` | string | Comma-separated keys (returns all if omitted) |

**Response (200):**
```json
{
  "platform_name": "Masterclass by The Health Tribe",
  "landing_hero_title": "Transform Your Health"
}
```

### GET `/api/platform/reviews`

| Query Param | Type | Default |
|-------------|------|---------|
| `limit` | int | 20 |

---

## Snapshots API

**Prefix**: `/api/snapshots` | **Auth**: Bearer (all endpoints)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | POST | `/api/snapshots/` | Create snapshot post |
| 2 | GET | `/api/snapshots/` | List snapshots (filtered) |
| 3 | GET | `/api/snapshots/{snapshot_id}` | Get single snapshot |
| 4 | DELETE | `/api/snapshots/{snapshot_id}` | Delete own snapshot |
| 5 | GET | `/api/snapshots/feed/personal` | Personal feed |
| 6 | GET | `/api/snapshots/feed/tribe/{tribe_id}` | Tribe feed |
| 7 | GET | `/api/snapshots/feed/community` | Community feed |
| 8 | POST | `/api/snapshots/upload-url` | Generate signed upload URL |

### POST `/api/snapshots/`

**Request:**
```json
{
  "image_url": "https://...supabase.co/storage/v1/snapshots/...",
  "caption": "Morning workout done!",
  "target": "TRIBE",
  "target_id": "uuid-of-tribe"
}
```

| Field | Type | Required | Validation |
|-------|------|----------|------------|
| `image_url` | string | Yes | Valid URL |
| `caption` | string | No | Max 500 chars |
| `target` | PostTarget | Yes | `TRIBE`, `COMMUNITY`, `PERSONAL` |
| `target_id` | UUID | When target=TRIBE | Must be tribe member |

**Response (201):**
```json
{
  "id": "uuid",
  "author_id": "uuid",
  "image_url": "https://...",
  "caption": "Morning workout done!",
  "target": "TRIBE",
  "target_id": "uuid",
  "created_at": "2026-03-27T10:00:00Z",
  "author_name": "John Doe",
  "author_avatar": "https://..."
}
```

### GET `/api/snapshots/`

| Query Param | Type | Default |
|-------------|------|---------|
| `target` | PostTarget | -- |
| `target_id` | UUID | -- |
| `page` | int | 1 |
| `limit` | int | 20 (max 50) |

### Feed Endpoints

All feed endpoints support `page` and `limit` query params. Responses include `author_name` and `author_avatar`.

### POST `/api/snapshots/upload-url`

**Response (200):**
```json
{
  "signed_url": "https://...supabase.co/storage/v1/upload/sign/snapshots/...",
  "path": "snapshots/{userId}/{timestamp}_{random}.jpg",
  "token": "upload-token"
}
```

**Flutter Upload Flow:**
```dart
// 1. Get signed URL
final urlRes = await dio.post('/api/snapshots/upload-url', ...);

// 2. Upload image to storage
await dio.put(urlRes.data['signed_url'], data: imageBytes,
  options: Options(headers: {'Content-Type': 'image/jpeg'}));

// 3. Create snapshot with storage URL
final publicUrl = '${supabaseUrl}/storage/v1/object/public/${urlRes.data['path']}';
await dio.post('/api/snapshots/', data: {
  'image_url': publicUrl, 'caption': 'My snapshot!', 'target': 'COMMUNITY',
});
```

---

## Challenges & Buddies API

**Prefix**: `/api/challenges-v2` | **Auth**: Bearer (all endpoints)

### Buddy Management

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/challenges-v2/buddy` | Get current buddy |
| 2 | POST | `/api/challenges-v2/buddy/request` | Send buddy request |
| 3 | GET | `/api/challenges-v2/buddy/requests` | Pending buddy requests |
| 4 | PUT | `/api/challenges-v2/buddy/requests/{id}/respond` | Accept/decline request |
| 5 | DELETE | `/api/challenges-v2/buddy/remove` | Remove buddy (accepts optional `{buddy_id}` body — v4.2) |
| 6 | GET | `/api/challenges-v2/buddy/friends` | List all friends |

### POST `/api/challenges-v2/buddy/request`

**Request (201):**
```json
{ "buddy_id": "uuid-of-target-user" }
```

### PUT `/api/challenges-v2/buddy/requests/{id}/respond`

**Request:**
```json
{ "status": "ACCEPTED" }
```

Values: `ACCEPTED`, `DECLINED`

### DELETE `/api/challenges-v2/buddy/remove`

> **Changed in v4.2**: Now accepts an optional JSON body with a specific `buddy_id`. Omitting the body preserves the pre-v4.2 behavior of removing the caller's sole accepted buddy.

**Request (both variants valid):**

1. No body — removes the caller's current (sole) accepted buddy pair:
```http
DELETE /api/challenges-v2/buddy/remove
```

2. Targeted removal:
```json
{ "buddy_id": "uuid-of-buddy-to-remove" }
```

**Response (200):** `{ "status": "removed" }`

**Errors:** `404` no active buddy found, `422` invalid `buddy_id` UUID, `403` the UUID is not one of the caller's accepted buddies.

### Challenge Lifecycle

| # | Method | Path | Description |
|---|--------|------|-------------|
| 7 | GET | `/api/challenges-v2/templates` | Challenge templates |
| 8 | GET | `/api/challenges-v2/templates/{id}` | Template detail |
| 9 | POST | `/api/challenges-v2/send` | Create challenge & invite |
| 10 | GET | `/api/challenges-v2/ongoing` | Ongoing challenges |
| 11 | GET | `/api/challenges-v2/history` | Challenge history |
| 12 | GET | `/api/challenges-v2/{id}` | Challenge detail + participants |
| 13 | PUT | `/api/challenges-v2/{id}/progress` | Log daily progress |
| 14 | PUT | `/api/challenges-v2/{id}/finish` | Complete (creator only) |
| 15 | PUT | `/api/challenges-v2/{id}/abort` | Abort challenge |
| 16 | GET | `/api/challenges-v2/{id}/result` | Final stats & winner |

### POST `/api/challenges-v2/send`

**Request (201):**
```json
{
  "template_id": "uuid",
  "friend_ids": ["uuid-1", "uuid-2"]
}
```

### GET `/api/challenges-v2/history`

| Query Param | Type | Default |
|-------------|------|---------|
| `status` | ChallengeStatus | -- |
| `page` | int | 1 |
| `limit` | int | 20 |

### PUT `/api/challenges-v2/{id}/progress`

**Request:**
```json
{
  "progress": 0.85,
  "steps_logged": 8500
}
```

---

## Bug Reports API

**Prefix**: `/api/bug-reports` | **Auth**: Bearer (all endpoints)

### User Endpoints

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | POST | `/api/bug-reports/` | Submit bug report (multipart) |
| 2 | POST | `/api/bug-reports/upload-screenshot` | Upload screenshot |
| 3 | GET | `/api/bug-reports/my` | Get own bug reports |
| 4 | GET | `/api/bug-reports/my/{report_id}` | Get specific report |
| 5 | PUT | `/api/bug-reports/my/{report_id}` | Update own report (OPEN only) |
| 6 | DELETE | `/api/bug-reports/my/{report_id}` | Delete own report (OPEN only) |

### POST `/api/bug-reports/`

**Multipart Form Data:**

| Field | Type | Required | Notes |
|-------|------|----------|-------|
| `title` | string | Yes | Bug title |
| `description` | string | Yes | Detailed description |
| `category` | IssueCategory | Yes | `BUG`, `UI_ISSUE`, `CRASH`, `PERFORMANCE`, `FEATURE_REQUEST`, `OTHER` |
| `priority` | IssuePriority | No | `LOW`, `MEDIUM`, `HIGH`, `CRITICAL` (default: `MEDIUM`) |
| `device_info` | string | No | Device/OS info |
| `screenshots` | File[] | No | Screenshot file uploads |

**Response (201):** Created bug report object.

### GET `/api/bug-reports/my`

| Query Param | Type | Default |
|-------------|------|---------|
| `status` | IssueStatus | -- |
| `page` | int | 1 |
| `limit` | int | 20 |

**Response (200):**
```json
{
  "data": [...],
  "total": 5,
  "page": 1,
  "limit": 20
}
```

### Admin Endpoints (Bearer + `admin` role)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 7 | GET | `/api/bug-reports/admin/all` | All reports (filtered) |
| 8 | GET | `/api/bug-reports/admin/{report_id}` | Any report detail |
| 9 | PUT | `/api/bug-reports/admin/{report_id}/status` | Update status |
| 10 | PUT | `/api/bug-reports/admin/{report_id}/priority` | Change priority |
| 11 | DELETE | `/api/bug-reports/admin/{report_id}` | Delete any report |
| 12 | GET | `/api/bug-reports/admin/stats/summary` | Bug report statistics |

### GET `/api/bug-reports/admin/all`

| Query Param | Type | Notes |
|-------------|------|-------|
| `status` | IssueStatus | Filter |
| `priority` | IssuePriority | Filter |
| `category` | IssueCategory | Filter |
| `page` | int | Default 1 |
| `limit` | int | Default 20 |

### PUT `/api/bug-reports/admin/{report_id}/status`

**Request:**
```json
{
  "status": "IN_PROGRESS",
  "admin_notes": "Looking into this..."
}
```

---

## Messaging API

**Prefix**: `/api/messaging` | **Provider**: Supabase Auth (OTP) + Supabase Edge Functions (SMS/Email)

### OTP Endpoints (No Auth)

Uses Supabase Auth phone provider for OTP delivery.

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | POST | `/api/messaging/otp/send` | Send OTP to phone via Supabase Auth |
| 2 | POST | `/api/messaging/otp/verify` | Verify OTP (returns access_token on success) |
| 3 | POST | `/api/messaging/otp/resend` | Resend OTP |

### POST `/api/messaging/otp/send`

**Request:**
```json
{
  "mobile": "919876543210",
  "email": "user@example.com"
}
```

Send OTP to phone (default) or email. Phone number should include country code without `+`.

**Response:**
```json
{
  "status": "success",
  "message": "OTP sent to +919876543210",
  "type": "sms"
}
```

### POST `/api/messaging/otp/verify`

**Request:**
```json
{
  "mobile": "919876543210",
  "otp": "123456"
}
```

**Response (success):**
```json
{
  "status": "success",
  "message": "OTP verified",
  "access_token": "eyJ...",
  "user": { "id": "uuid", "phone": "+919876543210" }
}
```

### POST `/api/messaging/otp/resend`

**Request:**
```json
{
  "mobile": "919876543210",
  "retrytype": "sms"
}
```

Values for `retrytype`: `sms`, `whatsapp`

### SMS Endpoints (Bearer + `admin` role)

Uses Supabase Edge Function `send-sms`.

| # | Method | Path | Description |
|---|--------|------|-------------|
| 4 | POST | `/api/messaging/sms/send` | Send SMS to one number |
| 5 | POST | `/api/messaging/sms/bulk` | Send SMS to multiple numbers |

### POST `/api/messaging/sms/send`

**Request:**
```json
{
  "mobile": "919876543210",
  "template_id": "template-or-message-text",
  "variables": { "name": "John" }
}
```

### Email Endpoints (Bearer + `admin` role)

Uses Supabase Edge Function `send-email` with Auth admin invite fallback.

| # | Method | Path | Description |
|---|--------|------|-------------|
| 6 | POST | `/api/messaging/email/send` | Send email to one recipient |
| 7 | POST | `/api/messaging/email/bulk` | Send email to multiple recipients |
| 8 | POST | `/api/messaging/email/notify-all` | Email all users |

---

## Tribes API

**Auth**: Bearer (unless noted Public)

### Tribe CRUD

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | POST | `/api/tribes` | Bearer | Create tribe (creator = OWNER) |
| 2 | GET | `/api/tribes` | Public | List tribes (search, pagination) |
| 3 | GET | `/api/tribes/me` | Bearer | User's tribes |
| 4 | GET | `/api/tribes/{tribe_id}` | Public | Tribe detail |
| 5 | PATCH | `/api/tribes/{tribe_id}` | Bearer | Update tribe (OWNER/ADMIN) |
| 6 | DELETE | `/api/tribes/{tribe_id}` | Bearer | Delete tribe (OWNER only) |
| 7 | POST | `/api/tribes/validate` | Public | Validate tribe name/description |

### POST `/api/tribes`

**Request:**
```json
{
  "name": "Morning Runners",
  "description": "A community for early morning runners",
  "tags": ["fitness", "running"],
  "goals": ["STAY_ACCOUNTABLE", "ENDURANCE"],
  "experience": "INTERMEDIATE",
  "privacy": "PUBLIC",
  "guidelines": ["Be respectful", "No spam"]
}
```

| Field | Type | Required | Notes |
|-------|------|----------|-------|
| `name` | string | Yes | 3-100 characters |
| `description` | string | Yes | Max 2000 characters |
| `tags` | string[] | No | Free-form tags |
| `goals` | GoalType[] | No | From GoalType enum |
| `experience` | ExperienceLevel | No | Default: BEGINNER |
| `privacy` | PrivacyType | No | Default: PUBLIC |
| `guidelines` | string[] | No | Community rules |

**Response (201):** Tribe object.

> **Note (v4.1):** Duplicate tribe names are now rejected with `409 Conflict`. The name uniqueness check matches the `/validate` endpoint behavior.

### GET `/api/tribes`

| Query Param | Type | Default |
|-------------|------|---------|
| `search` | string | -- |
| `page` | int | 1 |
| `limit` | int | 10 |

### GET `/api/tribes/me`

| Query Param | Type | Notes |
|-------------|------|-------|
| `type` | string | `"owned"` or `"joined"` |

### PATCH `/api/tribes/{tribe_id}`

**Request** (send only fields to change):
```json
{
  "description": "Updated description",
  "privacy": "PRIVATE",
  "guidelines": ["Updated rule"]
}
```

### POST `/api/tribes/validate`

**Response (200):**
```json
{ "valid": true }
```
or
```json
{ "valid": false, "errors": ["A tribe with the name 'Morning Runners' already exists"] }
```

### Membership Endpoints

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 8 | POST | `/api/tribes/{tribe_id}/join` | Bearer | Join/request to join |
| 9 | GET | `/api/tribes/{tribe_id}/status` | Bearer | Membership status |
| 10 | GET | `/api/tribes/{tribe_id}/members` | Public | List members |
| 11 | DELETE | `/api/tribes/{tribe_id}/leave` | Bearer | Leave tribe |
| 12 | DELETE | `/api/tribes/{tribe_id}/members/{user_id}` | Bearer | Remove member |
| 13 | PATCH | `/api/tribes/{tribe_id}/members/{user_id}/role` | Bearer | Update role |
| 14 | POST | `/api/tribes/{tribe_id}/invites` | Bearer | Invite users |

> **Note (v4.1):** The invite endpoint now requires OWNER or ADMIN role. Previously any authenticated user could invite to any tribe. Users with INVITED status who call `/join` will have their existing record updated instead of creating a duplicate.

### POST `/api/tribes/{tribe_id}/join`

**Response:** `{ "status": "JOINED" }` (public tribes) or `{ "status": "REQUESTED" }` (private).

**Errors:** `409` already member, `404` tribe not found.

### PATCH `/.../members/{user_id}/role`

**Request:** `{ "role": "ADMIN" }` (values: `ADMIN`, `MEMBER`)

### POST `/api/tribes/{tribe_id}/invites`

**Request:**
```json
{ "userIds": ["uuid-1", "uuid-2"] }
```

**Response:**
```json
{ "status": "success", "invited": ["uuid-1"], "alreadyMembers": ["uuid-2"] }
```

### Permission Matrix (Remove Member)

| Requester | MEMBER | ADMIN | OWNER |
|-----------|:------:|:-----:|:-----:|
| OWNER | Yes | Yes | No |
| ADMIN | Yes | No | No |
| MEMBER | No | No | No |

---

## Notifications API

**Auth**: Bearer (unless noted Public)

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | GET | `/api/notifications` | Bearer | Get notifications |
| 2 | POST | `/api/notifications` | Bearer | Create notification |
| 3 | PATCH | `/api/notifications/{id}/read` | Bearer | Mark as read |
| 4 | DELETE | `/api/notifications/{id}` | Bearer | Delete notification |

### GET `/api/notifications`

| Query Param | Type | Notes |
|-------------|------|-------|
| `filter` | FilterType | `ALL`, `CHALLENGES`, `INVITES`, `REQUESTS` |
| `read` | bool | Filter by read status |

**Response:**
```json
[
  {
    "id": "uuid",
    "user_id": "uuid",
    "actor_id": "uuid-or-null",
    "notification_type": "CHALLENGE_INVITE",
    "title": "New Challenge!",
    "body": "John invited you to 30-Day Fitness",
    "read": false,
    "action_status": "PENDING",
    "created_at": "2026-04-01T10:00:00+00:00"
  }
]
```

**`action_status` field** (nullable):

| Value | Frontend Behavior |
|-------|-------------------|
| `"PENDING"` | Show Accept / Reject buttons |
| `"ACCEPTED"` | Show "Accepted" label, hide buttons |
| `"DECLINED"` | Show "Declined" label, hide buttons |
| `null` | Non-actionable notification (no buttons) |

### POST `/api/notifications`

**Request:**
```json
{
  "user_id": "target-user-uuid",
  "actor_id": "sender-user-uuid",
  "notification_type": "CHALLENGE_INVITE",
  "title": "New Challenge!",
  "body": "John invited you to 30-Day Fitness",
  "action_status": "PENDING"
}
```

> Pass `action_status: "PENDING"` for actionable notifications (challenges, invites, requests). Omit for non-actionable ones.

---

## App Actions

**Auth**: Bearer (unless noted Public)

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | POST | `/api/invites/{invite_id}/respond` | Bearer | Accept/decline invite |
| 2 | POST | `/api/requests/{request_id}/respond` | Bearer | Accept/decline request |
| 3 | POST | `/api/challenges/{challenge_id}/respond` | Bearer | Accept/decline challenge |
| 4 | GET | `/api/challenges/{challenge_id}` | Bearer | Challenge detail |
| 5 | GET | `/api/users/{user_id}` | Public | User profile |
| 6 | POST | `/api/push/register` | Bearer | Register push token |

### POST `/api/invites/{id}/respond`

**Request:** `{ "action": "accept" }` (or `"decline"`)

> Also updates `action_status` on the linked `ap_notifications` row to `ACCEPTED` or `DECLINED`.

### POST `/api/requests/{id}/respond`

**Request:** `{ "action": "accept" }` (or `"decline"`)

> Also updates `action_status` on the linked `ap_notifications` row to `ACCEPTED` or `DECLINED`.

### POST `/api/challenges/{id}/respond`

**Request:** `{ "action": "accept" }` (or `"decline"`)

**Response:**
```json
{
  "id": "uuid",
  "notification_id": "uuid",
  "user_id": "uuid",
  "challenge_id": "uuid",
  "inviter_name": "John",
  "group_name": "30-Day Fitness",
  "status": "ACCEPTED",
  "created_at": "2026-04-01T10:00:00+00:00"
}
```

> Also updates `action_status` on the linked `ap_notifications` row to `ACCEPTED` or `DECLINED`, so the next notification fetch reflects the user's response.

### POST `/api/push/register`

**Request:**
```json
{
  "token": "fcm-device-token",
  "platform": "android"
}
```

Platform values: `ios`, `android`, `web`

---

## MindMirror API

**Auth**: Bearer (where noted) | Most are Public

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | GET | `/api/sessions` | Public | List sessions |
| 2 | GET | `/api/sessions/{session_id}` | Public | Session detail |
| 3 | POST | `/api/sessions/{session_id}/rating` | Bearer | Rate session |
| 4 | GET | `/api/categories` | Public | Session categories |
| 5 | GET | `/api/user/history` | Bearer | User session history |
| 6 | GET | `/api/config/theme` | Public | Player themes |

### GET `/api/sessions`

| Query Param | Type | Notes |
|-------------|------|-------|
| `type` | FilterTag | `SLEEP`, `GUIDED`, `RELAX`, `MEDITATION`, `FOCUS` |
| `query` | string | Title search |

### POST `/api/sessions/{session_id}/rating`

**Request:** `{ "rating": 4.5 }` (1.0-5.0)

**Response:**
```json
{
  "status": "success",
  "session_id": "uuid",
  "new_rating": 4.25,
  "rating_count": 10
}
```

---

## TribeFit / Workouts

**Auth**: Public (unless noted)

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | GET | `/api/v1/workouts/browse` | Public | Browse workouts |
| 2 | GET | `/api/v1/workouts/categories` | Public | Workout categories |
| 3 | GET | `/api/v1/plans/{plan_id}` | Public | Plan detail with days/exercises |
| 4 | POST | `/api/v1/user/favorites/{item_id}` | Bearer | Toggle favorite |
| 5 | GET | `/api/v1/exercises/{exercise_id}` | Public | Exercise detail |

### GET `/api/v1/workouts/browse`

| Query Param | Type | Notes |
|-------------|------|-------|
| `type` | WorkoutTypeTab | `GYM_WORKOUT`, `WITH_WEIGHT`, `WORKOUT`, `FREE_WORKOUT` |
| `intensity` | IntensityLevel | `LOW`, `MEDIUM`, `HIGH` |

**Response:**
```json
{
  "featuredItem": { "id": "uuid", "title": "...", "durationMins": 30 },
  "items": [...]
}
```

### GET `/api/v1/workouts/categories`

**Response:**
```json
{
  "tabs": ["GYM_WORKOUT", "WITH_WEIGHT", "WORKOUT", "FREE_WORKOUT"],
  "tags": ["WORKOUTS", "REHAB", "TOP_RATED"]
}
```

---

## Metadata & Utilities

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | GET | `/` | Public | Health check |
| 2 | GET | `/api-docs` | Public | Interactive docs |
| 3 | GET | `/API.md` | Public | This documentation |
| 4 | GET | `/api/metadata/goals` | Public | Available goals |
| 5 | GET | `/api/metadata/levels` | Public | Experience levels |
| 6 | GET | `/api/users/suggestions` | Public | User profiles for invite flow |

### GET `/api/metadata/goals`

**Response:** `["WEIGHT_LOSS", "STAY_ACCOUNTABLE", "BETTER_SLEEP", "STRESS_RELIEF", "MUSCLE_BUILDING", "ENDURANCE"]`

### GET `/api/metadata/levels`

**Response:** `["BEGINNER", "INTERMEDIATE", "ADVANCED", "EXPERT"]`

---

## Vision Board API

**Prefix**: `/api/v1/board` | **Auth**: Bearer (all endpoints)

The Vision Board is a personal profile card with customizable themes, background images, and carousel memory posts.

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | GET | `/api/v1/board/me` | Bearer | Get own board profile + config + posts |
| 2 | GET | `/api/v1/board/{user_id}/view` | Bearer | View another user's board |
| 3 | PUT | `/api/v1/board/profile` | Bearer | Update board profile (name, year, badges) |
| 4 | PUT | `/api/v1/board/config` | Bearer | Update board config (theme, effects) |
| 5 | POST | `/api/v1/board/config/background` | Bearer | Upload background image (multipart) |
| 6 | GET | `/api/v1/board/posts` | Bearer | List own carousel posts |
| 7 | POST | `/api/v1/board/posts` | Bearer | Create memory post (JSON) |
| 8 | POST | `/api/v1/board/posts/upload` | Bearer | Create post with image upload (multipart) |
| 9 | POST | `/api/v1/board/posts/upload-url` | Bearer | Get signed upload URL |
| 10 | PUT | `/api/v1/board/posts/{post_id}` | Bearer | Update a post |
| 11 | PUT | `/api/v1/board/posts/reorder` | Bearer | Reorder posts |
| 12 | DELETE | `/api/v1/board/posts/{post_id}` | Bearer | Delete a post |

### PUT `/api/v1/board/profile`

**Request:**
```json
{
  "profile_name": "My Health Journey",
  "user_year": "2026",
  "progress_tracker": "75%",
  "achievement_badge": "gold"
}
```

### PUT `/api/v1/board/config`

**Request:**
```json
{
  "theme": "blue",
  "header_bg_image_url": "https://...",
  "card_shape": "rounded",
  "profile_shape": "circle",
  "name_font": "serif",
  "name_effect": "glow",
  "floating_effect": "sparkle",
  "effect_color": "#FFD700",
  "interactive_fx": "confetti",
  "active_badge": "streak_7"
}
```

**Theme options**: `blue`, `purple`, `rose`, `green`, `orange`, `dark`

### POST `/api/v1/board/posts`

**Request:**
```json
{
  "title": "Morning Run",
  "caption": "5K personal best!",
  "image_url": "https://..."
}
```

---

## Nutrition API

**Prefix**: `/api/nutrition` | **Auth**: Bearer (all endpoints)

AI-powered nutrition scanner with food diary tracking, meal logging, and structured food image analysis using Gemini 2.5 Flash.

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | POST | `/api/nutrition/diary` | Bearer | Add food entry to diary |
| 2 | GET | `/api/nutrition/diary?date=` | Bearer | Get diary entries for a date (grouped by meal) |
| 3 | PUT | `/api/nutrition/diary/{entry_id}` | Bearer | Update a diary entry |
| 4 | DELETE | `/api/nutrition/diary/{entry_id}` | Bearer | Delete a diary entry |
| 5 | GET | `/api/nutrition/summary?date=` | Bearer | Daily nutrition summary vs goals |
| 6 | GET | `/api/nutrition/goals` | Bearer | Get user's nutrition goals |
| 7 | PUT | `/api/nutrition/goals` | Bearer | Create/update nutrition goals |
| 8 | GET | `/api/nutrition/food-search?q=` | Bearer | AI-powered food autocomplete (cached) |
| 9 | POST | `/api/nutrition/scan-food` | Bearer | Upload food image → structured JSON nutrition data |
| 10 | POST | `/api/nutrition/parse-voice` | Bearer | Parse spoken meal text → structured JSON nutrition data |
| 11 | POST | `/api/nutrition/chat` | Bearer | Send text message to nutrition AI (creates/continues conversation) |
| 12 | POST | `/api/nutrition/chat/image` | Bearer | Send image message to nutrition AI (multipart/form-data) |
| 13 | GET | `/api/nutrition/chat/history` | Bearer | List user's conversations (paginated) |
| 14 | GET | `/api/nutrition/chat/history/{conversation_id}` | Bearer | Get messages in a conversation |
| 15 | DELETE | `/api/nutrition/chat/history/{conversation_id}` | Bearer | Delete a conversation and its messages |

### POST `/api/nutrition/diary`

**Request:**
```json
{
  "meal_type": "breakfast",
  "date": "2026-04-02",
  "food_item": {
    "name": "Oatmeal",
    "calories": 300,
    "protein": 10,
    "carbs": 50,
    "fat": 6,
    "fiber": 8,
    "icon": "🥣"
  },
  "source": "manual",
  "image_url": null
}
```

**meal_type**: `breakfast` | `lunch` | `dinner` | `snacks`
**source**: `manual` | `ai_scan` | `search` | `voice`

### GET `/api/nutrition/diary?date=2026-04-02`

**Response:**
```json
{
  "date": "2026-04-02",
  "meals": {
    "breakfast": [{"id": "uuid", "name": "Oatmeal", "calories": 300, "protein": 10, "carbs": 50, "fat": 6, "fiber": 8, "icon": "🥣", "source": "manual"}],
    "lunch": [],
    "dinner": [],
    "snacks": []
  }
}
```

### GET `/api/nutrition/summary?date=2026-04-02`

**Response:**
```json
{
  "date": "2026-04-02",
  "total_calories": 800,
  "total_protein": 45,
  "total_carbs": 70,
  "total_fat": 21,
  "total_fiber": 13,
  "goal_calories": 2500,
  "goal_protein": 120,
  "goal_carbs": null,
  "goal_fat": null,
  "goal_fiber": null,
  "meals": { "breakfast": [...], "lunch": [...], "dinner": [...], "snacks": [...] }
}
```

### PUT `/api/nutrition/goals`

**Request:**
```json
{
  "daily_calories": 2200,
  "daily_protein": 120,
  "daily_carbs": 250,
  "daily_fat": 70,
  "daily_fiber": 30
}
```

### GET `/api/nutrition/food-search?q=chicken`

**Response:**
```json
{
  "results": [
    {"name": "grilled chicken breast", "calories": 165, "protein": 31, "carbs": 0, "fat": 3.6, "fiber": 0, "icon": "🍗", "serving_description": "100g"},
    {"name": "chicken tikka", "calories": 220, "protein": 25, "carbs": 8, "fat": 10, "fiber": 1, "icon": "🍗", "serving_description": "150g"}
  ],
  "source": "ai"
}
```

### POST `/api/nutrition/scan-food` (multipart/form-data)

Upload a food image to get structured nutritional breakdown.

**Request:** `image` file (JPEG/PNG/WebP/GIF, max 10MB)

**Response (food image):**
```json
{
  "items": [
    {"name": "Rice", "calories": 205, "protein": 4.2, "carbs": 44.5, "fat": 0.4, "fiber": 0.6, "icon": "🍚"},
    {"name": "Dal", "calories": 170, "protein": 10, "carbs": 25, "fat": 5, "fiber": 8, "icon": "🥣"},
    {"name": "Roti", "calories": 100, "protein": 3, "carbs": 20, "fat": 1, "fiber": 2, "icon": "🫓"}
  ],
  "total": {"calories": 475, "protein": 17.2, "carbs": 89.5, "fat": 6.4, "fiber": 10.6},
  "filename": "thali.png",
  "content_type": "image/png",
  "size_bytes": 12345
}
```

**Response (non-food image):**
```json
{
  "error": "not_food",
  "message": "This does not appear to be a food image. Please upload a photo of food or a meal."
}
```

### POST `/api/nutrition/parse-voice`

Parse spoken meal text into structured nutrition estimates. This endpoint does not save diary entries; clients save returned items with `POST /api/nutrition/diary` using `source: "voice"`.

**Request:**
```json
{
  "text": "I had two idlis and a cup of sambar"
}
```

**Response (food text):**
```json
{
  "items": [
    {"name": "Idli", "calories": 120, "protein": 4, "carbs": 24, "fat": 1, "fiber": 1, "icon": "🍽️", "serving_description": "2 pieces"},
    {"name": "Sambar", "calories": 150, "protein": 7, "carbs": 20, "fat": 4, "fiber": 6, "icon": "🥣", "serving_description": "1 cup"}
  ],
  "total": {"calories": 270, "protein": 11, "carbs": 44, "fat": 5, "fiber": 7}
}
```

**Response (no food detected):**
```json
{
  "error": "not_food",
  "items": [],
  "total": null,
  "message": "I couldn't identify any food items in your message. Please try describing your meal again."
}
```

### POST `/api/nutrition/chat`

Send a text message to the nutrition AI assistant. Creates a new conversation or continues an existing one.

**Request:**
```json
{
  "content": "What are the health benefits of eating spinach?",
  "conversation_id": null
}
```

- `conversation_id`: omit or `null` to start a new conversation, or pass an existing UUID to continue

**Response:**
```json
{
  "conversation_id": "uuid",
  "reply": "Spinach is packed with nutrients...",
  "title": "What are the health benefits of eatin"
}
```

### POST `/api/nutrition/chat/image` (multipart/form-data)

Send an image with optional text to the nutrition AI. Creates or continues a conversation.

**Request:** `image` file (JPEG/PNG/WebP/GIF, max 10MB) + optional `content` (form field) + optional `conversation_id` (form field)

**Response:**
```json
{
  "conversation_id": "uuid",
  "reply": "This appears to be a plate of grilled chicken with vegetables...",
  "title": "Food image analysis"
}
```

### GET `/api/nutrition/chat/history?page=1&limit=20`

Get user's conversation list, most recent first.

**Response:**
```json
{
  "conversations": [
    {
      "id": "uuid",
      "title": "What are the health benefits of eatin",
      "context_type": "nutrition",
      "created_at": "2026-04-02T10:00:00Z",
      "updated_at": "2026-04-02T10:05:00Z"
    }
  ],
  "page": 1,
  "limit": 20
}
```

### GET `/api/nutrition/chat/history/{conversation_id}?page=1&limit=50`

Get all messages in a conversation (oldest first).

**Response:**
```json
{
  "conversation": {
    "id": "uuid",
    "user_id": "uuid",
    "title": "What are the health benefits of eatin",
    "context_type": "nutrition",
    "created_at": "2026-04-02T10:00:00Z"
  },
  "messages": [
    {"id": "uuid", "role": "user", "content": "What are the health benefits of eating spinach?", "image_url": null, "image_analysis": null, "created_at": "..."},
    {"id": "uuid", "role": "assistant", "content": "Spinach is packed with nutrients...", "image_url": null, "image_analysis": null, "created_at": "..."}
  ],
  "page": 1,
  "limit": 50
}
```

### DELETE `/api/nutrition/chat/history/{conversation_id}`

Delete a conversation and all its messages. Only the owner can delete.

**Response:**
```json
{
  "status": "deleted",
  "conversation_id": "uuid"
}
```

---

## Admin API

**Prefix**: `/api/admin` | **Auth**: Bearer + `admin` role (all endpoints)

### Mind Mirror Sessions

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/admin/mm/sessions` | List sessions (paginated) |
| 2 | POST | `/api/admin/mm/sessions` | Create session |
| 3 | PUT | `/api/admin/mm/sessions/{id}` | Update session |
| 4 | DELETE | `/api/admin/mm/sessions/{id}` | Delete session |
| 4a | PUT | `/api/admin/mm/sessions/{id}/clear-media?field=` | Delete media file from storage + clear field |

### POST `/api/admin/mm/sessions`

Creates a Mind Mirror session.

**Request:**
```json
{
  "title": "Deep Sleep Meditation",
  "description": "A calming session...",
  "audio_url": "https://...",
  "video_url": "https://...",
  "video_mute": "MUTE",
  "image_url": "https://...",
  "duration_seconds": 600,
  "author": "Dr. Wellness",
  "filter_tag": "SLEEP",
  "level_type": "BEGINNER"
}
```

**Notes:**
- `video_mute` accepts `"MUTE"` or `"UNMUTE"`.

### PUT `/api/admin/mm/sessions/{id}`

Updates an existing Mind Mirror session. All fields are optional; send only the fields that need to change.

**Request:**
```json
{
  "title": "Deep Sleep Meditation",
  "video_mute": "UNMUTE"
}
```

### Mind Mirror Themes

| # | Method | Path | Description |
|---|--------|------|-------------|
| 5 | GET | `/api/admin/mm/themes` | List themes |
| 6 | POST | `/api/admin/mm/themes` | Create theme |
| 7 | PUT | `/api/admin/mm/themes/{id}` | Update theme |
| 8 | DELETE | `/api/admin/mm/themes/{id}` | Delete theme |

### POST `/api/admin/mm/themes`

**Request:**
```json
{
  "theme_name": "Midnight",
  "bg_color": "#0f172a",
  "accent_color": "#38bdf8",
  "is_dark_mode": true
}
```

### Exercises

| # | Method | Path | Description |
|---|--------|------|-------------|
| 9 | GET | `/api/admin/tf/exercises` | List exercises |
| 10 | POST | `/api/admin/tf/exercises` | Create exercise |
| 11 | PUT | `/api/admin/tf/exercises/{id}` | Update exercise |
| 12 | DELETE | `/api/admin/tf/exercises/{id}` | Delete exercise |

### GET `/api/admin/tf/exercises`

| Query Param | Type | Notes |
|-------------|------|-------|
| `muscle_group` | MuscleGroup | Filter |
| `page` | int | Default 1 |
| `limit` | int | Default 50, max 100 |

### Browse Items

| # | Method | Path | Description |
|---|--------|------|-------------|
| 13 | GET | `/api/admin/tf/browse-items` | List browse items |
| 14 | POST | `/api/admin/tf/browse-items` | Create browse item |
| 15 | PUT | `/api/admin/tf/browse-items/{id}` | Update browse item |
| 16 | DELETE | `/api/admin/tf/browse-items/{id}` | Delete browse item |

### POST `/api/admin/tf/browse-items`

**Request:**
```json
{
  "title": "Full Body Shred",
  "description": "High-intensity workout",
  "duration_mins": 45,
  "intensity_level": "MEDIUM",
  "tag": "WORKOUTS",
  "workout_type": "GYM_WORKOUT",
  "hero_image_url": "https://...",
  "is_featured": false,
  "plan_id": "uuid (optional — links browse item to a workout plan)"
}
```

### Workout Plans

| # | Method | Path | Description |
|---|--------|------|-------------|
| 17 | GET | `/api/admin/tf/plans` | List plans |
| 18 | GET | `/api/admin/tf/plans/{id}` | Plan detail with days/exercises |
| 19 | POST | `/api/admin/tf/plans` | Create plan with days |
| 20 | PUT | `/api/admin/tf/plans/{id}` | Update plan metadata |
| 21 | POST | `/api/admin/tf/plans/{id}/days` | Replace all plan days |
| 22 | DELETE | `/api/admin/tf/plans/{id}` | Delete plan (cascades) |

### POST `/api/admin/tf/plans`

**Request:**
```json
{
  "title": "Summer Transformation",
  "split_type": "PUSH_PULL_LEGS",
  "hero_image_uri": "https://...",
  "days": [
    {
      "day_number": 1,
      "label": "Push Day",
      "muscle_group": "CHEST",
      "is_rest_day": false,
      "exercises": [
        { "exercise_id": "uuid", "sets": 3, "reps": 12, "order": 1 }
      ]
    }
  ]
}
```

### Tribes (Admin)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 23 | GET | `/api/admin/tribes` | List tribes |
| 24 | POST | `/api/admin/tribes` | Create tribe (admin = owner) |
| 25 | PUT | `/api/admin/tribes/{id}` | Update tribe |
| 26 | DELETE | `/api/admin/tribes/{id}` | Delete tribe (cascades) |
| 27 | GET | `/api/admin/tribes/{id}/members` | Tribe members |

### Notifications (Admin)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 28 | GET | `/api/admin/notifications` | List all notifications |
| 29 | POST | `/api/admin/notifications` | Send to specific user |
| 30 | POST | `/api/admin/notifications/broadcast` | Send to ALL users |
| 31 | DELETE | `/api/admin/notifications/{id}` | Delete notification |

### POST `/api/admin/notifications/broadcast`

**Request:**
```json
{
  "notification_type": "PUSH_REMINDER",
  "title": "New Feature!",
  "body": "Check out the new challenges feature"
}
```

### File Upload & Media Management

| # | Method | Path | Description |
|---|--------|------|-------------|
| 32 | POST | `/api/admin/upload` | Upload file to Supabase Storage |
| 33 | DELETE | `/api/admin/media?url=` | Delete file from storage by public URL |

#### POST `/api/admin/upload`

**Multipart Form:**

| Field | Type | Notes |
|-------|------|-------|
| `file` | File | Required. Max 50MB. Images, audio, video. |
| `folder` | string | Storage folder (default: `general`) |

**Response:** `{ "url": "https://...public-url...", "filename": "...", "size": 12345 }`

#### DELETE `/api/admin/media?url=<public_url>`

Deletes a file from Supabase Storage by its full public URL.

**Query Param:** `url` — the full public URL (e.g. `https://xxx.supabase.co/storage/v1/object/public/admin-uploads/sessions/video/file.mp4`)

**Response:**
```json
{ "status": "deleted", "bucket": "admin-uploads", "path": "sessions/video/file.mp4" }
```

#### PUT `/api/admin/mm/sessions/{id}/clear-media?field=`

Deletes the media file from storage AND sets the field to `null` on the session record. Use this to replace audio/video/image on a session.

**Query Param:** `field` — one of `audio_url`, `video_url`, `image_url`

**Response:**
```json
{ "status": "cleared", "field": "video_url", "session_id": "uuid" }
```

**Workflow to replace a video:**
1. `PUT /api/admin/mm/sessions/{id}/clear-media?field=video_url` — removes old file
2. `POST /api/admin/upload` with `folder=sessions/video` — uploads new file, returns `url`
3. `PUT /api/admin/mm/sessions/{id}` with `{"video_url": "<new_url>"}` — updates session

### Dashboard Stats

| # | Method | Path | Description |
|---|--------|------|-------------|
| 34 | GET | `/api/admin/stats` | Content counts for dashboard |

**Response:**
```json
{
  "mind_mirror_sessions": 15,
  "player_themes": 3,
  "exercises": 42,
  "browse_items": 12,
  "workout_plans": 5,
  "total_users": 150,
  "tribes": 8,
  "notifications": 200
}
```

---

## Slash Demon API

**Prefix**: `/api/slash-demon` | **Auth**: Bearer (all endpoints)

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/slash-demon/pathways` | List all mapped pathways |
| 2 | POST | `/api/slash-demon/reset` | Reset the Slash Demon mapping matrix |

### GET `/api/slash-demon/pathways`

| Query Param | Type | Notes |
|-------------|------|-------|
| `l0_id` | str | Optional filter by Level 0 ID |
| `l1_id` | str | Optional filter by Level 1 ID |

**Response (200):**
List of pathway objects containing the full mapping (l0, l1, thought, and reframes).

### POST `/api/slash-demon/reset`

**Request:**
Requires a `metadata` object and `database` array of categories, signals, and thoughts representing the entire mapping matrix.

**Response (200):**
```json
{
  "status": "success",
  "inserted": 287,
  "version": "1.0.0"
}
```

---

## Workout Sessions API

**Prefix**: `/api/workout` | **Auth**: Bearer (all endpoints) | **Tables**: `workout_sessions`, `workout_session_progress`

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | POST | `/api/workout/start` | Start a new workout session for a plan/day |
| 2 | GET | `/api/workout/{session_id}` | Fetch session + exercise list |
| 3 | POST | `/api/workout/progress` | Log per-step progress (reps, sets, weight, duration, calories) |
| 4 | POST | `/api/workout/pause` | Pause an active session |
| 5 | POST | `/api/workout/resume` | Resume a paused session (adds elapsed pause time) |
| 6 | GET | `/api/workout/session/{session_id}` | Restore full state + all progress rows + next step |
| 7 | POST | `/api/workout/complete` | Mark session complete, compute duration & calories |
| 8 | POST | `/api/workout/challenge-update` | Sync session metrics to a linked challenge |

See also: [Dashboard API](#dashboard-api) for the fitness aggregation endpoint.

### POST `/api/workout/start`

**Request:**
```json
{
  "plan_id": "7b3c9d10-9c4a-4e01-bf0a-1a2c3d4e5f60",
  "day_id": "optional-uuid-of-tf_workout_days-row"
}
```

| Field | Type | Required | Notes |
|-------|------|----------|-------|
| `plan_id` | UUID | Yes | FK → `tf_workout_plans.id` |
| `day_id` | UUID | No | FK → `tf_workout_days.id`. If omitted, the first non-rest day of the plan is used. |

**Response (201):**
```json
{
  "session_id": "c0ffee00-...",
  "status": "ACTIVE",
  "started_at": "2026-04-24T12:30:00Z",
  "plan_id": "7b3c9d10-...",
  "day_id": "...",
  "exercises": [
    { "id": "uuid", "name": "Push Up", "reps": 12, "sets": 3, "thumbnail_uri": "https://..." }
  ]
}
```

**Errors:** `422` invalid UUID, `404` plan/day not found, `409` another session is already ACTIVE for this user.

### GET `/api/workout/{session_id}`

Fetch session metadata + ordered exercises. Used to resume display after a cold-open.

**Response (200):**
```json
{
  "id": "c0ffee00-...",
  "status": "ACTIVE",
  "plan_id": "7b3c9d10-...",
  "day_id": "...",
  "started_at": "2026-04-24T12:30:00Z",
  "paused_at": null,
  "total_paused_seconds": 0,
  "exercises": [ { "id": "...", "name": "Push Up", "reps": 12, "sets": 3, "thumbnail_uri": "..." } ]
}
```

**Errors:** `404` session not found, `403` not the session owner.

### POST `/api/workout/progress`

**Request:**
```json
{
  "session_id": "c0ffee00-...",
  "step_index": 2,
  "exercise_id": "optional-uuid",
  "reps_completed": 12,
  "sets_completed": 3,
  "weight_kg": 20,
  "duration_seconds": 90,
  "calories": 8.5
}
```

| Field | Type | Required |
|-------|------|----------|
| `session_id` | UUID | Yes |
| `step_index` | int | Yes |
| `exercise_id` | UUID | No |
| `reps_completed` | int | No |
| `sets_completed` | int | No |
| `weight_kg` | number | No |
| `duration_seconds` | int | No |
| `calories` | number | No |

**Response (201):**
```json
{
  "id": "progress-uuid",
  "session_id": "c0ffee00-...",
  "step_index": 2,
  "recorded_at": "2026-04-24T12:35:00Z"
}
```

**Errors:** `422` invalid UUIDs, `404` session not found, `403` not owner, `409` session is not `ACTIVE`.

### POST `/api/workout/pause`

**Request:** `{ "session_id": "c0ffee00-..." }`

**Response (200):**
```json
{ "session_id": "c0ffee00-...", "status": "PAUSED", "paused_at": "2026-04-24T12:40:00Z" }
```

**Errors:** `409` session not `ACTIVE`.

### POST `/api/workout/resume`

**Request:** `{ "session_id": "c0ffee00-..." }`

**Response (200):**
```json
{
  "session_id": "c0ffee00-...",
  "status": "ACTIVE",
  "resumed_at": "2026-04-24T12:45:00Z",
  "total_paused_seconds": 300
}
```

**Errors:** `409` session not `PAUSED`.

### GET `/api/workout/session/{session_id}` (Restore State)

Returns the full session plus every progress row plus the computed `next_step_index`.

**Response (200):**
```json
{
  "session": { "id": "...", "status": "ACTIVE", "exercises": [...], "total_paused_seconds": 300 },
  "progress": [
    { "id": "...", "step_index": 0, "reps_completed": 12, "recorded_at": "..." },
    { "id": "...", "step_index": 1, "reps_completed": 12, "recorded_at": "..." }
  ],
  "next_step_index": 2
}
```

### POST `/api/workout/complete`

**Request:** `{ "session_id": "c0ffee00-..." }`

**Response (200):**
```json
{
  "session_id": "c0ffee00-...",
  "status": "COMPLETED",
  "completed_at": "2026-04-24T13:15:00Z",
  "duration_seconds": 2400,
  "calories_burned": 180.5,
  "exercises_completed": 8
}
```

`duration_seconds` = `now - started_at - total_paused_seconds`.
`calories_burned` = sum of `calories` column across `workout_session_progress` for this session.

### POST `/api/workout/challenge-update`

Delegates to `/api/challenges-v2/{id}/progress` to sync a completed workout into an ongoing challenge.

**Request:**
```json
{
  "session_id": "c0ffee00-...",
  "challenge_id": "optional-uuid",
  "calories": 180,
  "duration_seconds": 2400,
  "steps": 0
}
```

If `challenge_id` is omitted, the server looks up any ONGOING challenge the user participates in that is linked to the session's plan and updates the first match.

**Response (200):**
```json
{ "challenge_id": "...", "my_progress": 0.65, "status": "ONGOING" }
```

---

## Dashboard API

**Prefix**: `/api/dashboard` | **Auth**: Bearer

This is the fitness-focused dashboard available to **all authenticated users**. For paid-program users, see `/api/users-v2/dashboard-summary` (programs/appointments/certificates) — the two are deliberately separate.

### GET `/api/dashboard`

**Response (200):**
```json
{
  "today": {
    "calories": 480,
    "workouts": 1,
    "minutes": 42
  },
  "streak_days": 5,
  "weekly_minutes": 210,
  "active_challenges_count": 2,
  "recent_sessions": [
    { "id": "...", "status": "COMPLETED", "completed_at": "...", "duration_seconds": 2400, "calories_burned": 180 }
  ]
}
```

| Field | Meaning |
|-------|---------|
| `today.calories` | Sum of `calories_burned` from `workout_sessions` completed today |
| `today.workouts` | Count of completed sessions today |
| `today.minutes` | Sum of `duration_seconds / 60` completed today |
| `streak_days` | Consecutive days with ≥1 completed session (current day optional) |
| `weekly_minutes` | Total workout minutes in the last 7 days |
| `active_challenges_count` | Ongoing challenges where the user is a participant |
| `recent_sessions` | Last 5 completed sessions |

Every sub-query is wrapped in try/except with a `0` fallback — partial data is returned even if one table is unreachable.

---

## User (alias) API

**Prefix**: `/api/user` | **Auth**: Bearer

These endpoints are **path aliases** matching the Jobs-To-Be-Done spec. They share state with `/api/users-v2/*`. Use either prefix — they read and write the same `profiles` row. New Flutter code should prefer `/api/user/*`.

| # | Method | Path | Description |
|---|--------|------|-------------|
| 1 | GET | `/api/user/profile` | Get profile (extended with DOB, age, gender, fitness fields) |
| 2 | PUT | `/api/user/profile` | Update profile (accepts `date_of_birth`, NOT `age`) |
| 3 | PUT | `/api/user/fitness` | Update weight/height/goal |
| 4 | POST | `/api/user/profile/image` | Upload profile image (multipart) |
| 5 | DELETE | `/api/user/profile/image` | Remove profile image |
| 6 | POST | `/api/user/changepassword/request-otp` | Send OTP to registered mobile |
| 7 | POST | `/api/user/changepassword` | Verify OTP + set new password |
| 8 | GET | `/api/user/stats` | Fitness stats (workouts, calories, streak) |

### GET `/api/user/profile`

Returns the same data as `/api/users-v2/profile` **plus** the new fitness and demographic fields.

**Response (200):**
```json
{
  "id": "uuid",
  "name": "John Doe",
  "full_name": "John Doe",
  "email": "user@example.com",
  "mobile_no": "9876543210",
  "avatar_url": "https://.../profile-images/uuid/avatar.jpg",
  "date_of_birth": "1999-08-15",
  "age": 26,
  "gender": "male",
  "weight_kg": 72,
  "height_cm": 175,
  "fitness_goal": "weight_loss",
  "created_at": "2026-01-01T00:00:00Z"
}
```

- `age` is **derived** from `date_of_birth` at read time; it is never stored.
- `name` is a duplicate of `full_name` for PDF/Flutter compatibility.

### PUT `/api/user/profile`

> **Important (v4.2)**: Do **not** send `age`. The server rejects literal `age` with `422` and a hint `"send date_of_birth instead"`. Store only `date_of_birth` and read back `age`.

**Request:**
```json
{
  "name": "John Doe",
  "date_of_birth": "1999-08-15",
  "gender": "male"
}
```

| Field | Type | Required | Validation |
|-------|------|----------|------------|
| `name` | string | No | Max 100 chars. Written to `full_name`. |
| `full_name` | string | No | Alias of `name`. |
| `date_of_birth` | string | No | ISO `YYYY-MM-DD`. |
| `gender` | string | No | Enum `male`, `female`, `other`. |
| `mobile_no` | string | No | Max 15 chars. |
| `avatar_url` | string | No | Prefer `POST /profile/image` for uploads. |
| `age` | — | — | **Rejected with 422.** |

**Response (200):** Updated profile object (same shape as GET).

### PUT `/api/user/fitness`

**Request:**
```json
{
  "weight": 72,
  "height": 175,
  "goal": "weight_loss"
}
```

| Field | Type | Required | Notes |
|-------|------|----------|-------|
| `weight` | number | Yes | Kilograms |
| `height` | number | Yes | Centimeters |
| `goal` | string | Yes | Enum: `weight_loss`, `muscle_gain`, `maintenance`, `endurance` |

**Response (200):**
```json
{
  "weight_kg": 72,
  "height_cm": 175,
  "fitness_goal": "weight_loss",
  "updated_at": "2026-04-24T12:30:00Z"
}
```

### POST `/api/user/profile/image`

**Request:** `multipart/form-data` with a single `image` field.

**Flutter example:**
```dart
final request = http.MultipartRequest('POST', Uri.parse('$baseUrl/api/user/profile/image'))
  ..headers['Authorization'] = 'Bearer $token'
  ..files.add(await http.MultipartFile.fromPath('image', file.path));
final response = await request.send();
```

| Constraint | Value |
|-----------|-------|
| MIME types | `image/jpeg`, `image/png`, `image/webp` |
| Max size | 5 MB |
| Storage bucket | `profile-images/{user_id}/avatar.<ext>` |

**Response (200):**
```json
{
  "avatar_url": "https://...supabase.co/storage/v1/object/public/profile-images/uuid/avatar.jpg",
  "size_bytes": 238492,
  "content_type": "image/jpeg"
}
```

**Errors:** `400` invalid MIME / oversized / empty file.

### DELETE `/api/user/profile/image`

Removes the stored object and clears `profiles.avatar_url`.

**Response (200):** `{ "status": "deleted" }`

### POST `/api/user/changepassword/request-otp`

Step 1 of the OTP-based password change flow. Reads the caller's `mobile_no` from the profile, generates a 6-digit OTP, hashes it into `password_reset_otps`, and sends SMS via msg91.

**Request:** *(no body — uses bearer)*

**Response (200):**
```json
{
  "otp_sent": true,
  "mobile_masked": "98****3210",
  "expires_in": 300
}
```

**Errors:**
- `400` caller has no `mobile_no` on file — hint: use `/api/auth/forgot-password` (email reset) instead.
- `429` throttled: last OTP was issued < 60 s ago, or > 5 in the last hour.

### POST `/api/user/changepassword`

Step 2. Validates the OTP and updates the password.

**Request:**
```json
{
  "otp": "123456",
  "new_password": "NewSecurePass456!"
}
```

**Response (200):** `{ "message": "Password updated" }`

**Errors:**
- `400` no OTP request on file.
- `400 OTP_EXPIRED` past 5 minutes.
- `400 INVALID_OTP` wrong code (attempt counter incremented).
- `400 TOO_MANY_ATTEMPTS` ≥3 wrong attempts — OTP row deleted, caller must request a new OTP.

After success, the OTP row is deleted and the password is updated via Supabase Auth admin API (no current-password required).

### GET `/api/user/stats`

**Response (200):**
```json
{
  "total_workouts": 42,
  "calories_today": 480,
  "weekly_minutes": 210,
  "streak_days": 5,
  "active_challenges": 2
}
```

Distinct from `/api/dashboard` (which also includes today and recent sessions) — `/stats` is the flat numeric snapshot for header cards on the profile screen.

---

## Thoughts API

**Prefix**: `/api/thoughts` | **Auth**: Optional bearer for reads (E1–E9), **admin** bearer for writes (E10–E12) | **Tables**: `thought_categories`, `thought_signals`, `thoughts`

Models a three-level hierarchy used by the Reset Relationship / Ghost Breaking feature:
- **L0 Category** — e.g. `relationships`, `workspace`, `emotions`
- **L1 Signal** — e.g. `frustration`, `burnout`, `loneliness` (under an L0)
- **L2/L3 Thought** — title + card variants: `ground`, `reframe`, `release`, `take_action` plus Take Action card shape/color metadata

Write operations require the `admin` role in `user_roles`. The admin CRUD UI lives in `learn-hub/src/components/admin/ThoughtsManager.tsx`.

| # | Method | Path | Auth | Description |
|---|--------|------|------|-------------|
| 1 | GET | `/api/thoughts/categories` | Optional | List L0 categories |
| 2 | GET | `/api/thoughts/signals` | Optional | List L1 signals (query `l0_id`) |
| 3 | GET | `/api/thoughts/` | Optional | List L2/L3 thoughts (query `l0_id`, `l1_id`) |
| 4 | GET | `/api/thoughts/{thought_id}` | Optional | Full thought detail |
| 5 | GET | `/api/thoughts/search` | Optional | Full-text search (query `query`) |
| 6 | GET | `/api/thoughts/random` | Optional | Random thought (optional `l0_id`, `l1_id`) |
| 7 | GET | `/api/thoughts/map` | Optional | Full nested hierarchy (preload) |
| 8 | POST | `/api/thoughts/bulk` | Optional | Batch fetch by IDs |
| 9 | POST | `/api/thoughts/recommend` | Optional | Suggest thoughts by context |
| 10 | POST | `/api/thoughts/` | **Admin** | Create thought |
| 11 | PUT | `/api/thoughts/{thought_id}` | **Admin** | Update thought |
| 12 | DELETE | `/api/thoughts/{thought_id}` | **Admin** | **Soft-delete** (sets `is_active=false`) |

### GET `/api/thoughts/categories`

**Response (200):**
```json
[
  { "id": "uuid", "slug": "relationships", "name": "Relationships", "description": "...", "icon_url": "https://...", "sort_order": 0 }
]
```

### GET `/api/thoughts/signals?l0_id={uuid}`

**Response (200):**
```json
[
  { "id": "uuid", "l0_id": "uuid", "slug": "frustration", "name": "Frustration", "description": "...", "sort_order": 0 }
]
```

### GET `/api/thoughts/?l0_id={uuid}&l1_id={uuid}`

Both query params optional. Returns active thoughts under the specified filter, ordered by `created_at DESC`.

**Response (200):**
```json
[
  {
    "id": "uuid",
    "l0_id": "uuid",
    "l1_id": "uuid",
    "title": "I'm being judged for how I dress.",
    "ground": "...",
    "reframe": "...",
    "release": "...",
    "take_action": "...",
    "take_action_shape": "workspace_rectangle",
    "take_action_light_color": "#FFFBE3",
    "take_action_dark_color": "#18B96E"
  }
]
```

### GET `/api/thoughts/{thought_id}`

**Response (200):** Single thought object with all three card variants + metadata.

**Errors:** `422` invalid UUID, `404` not found or soft-deleted.

### GET `/api/thoughts/search?query={text}`

Postgres full-text over `title + ground + reframe + release + take_action` via the `search_vector` generated column. Falls back to `ILIKE %query%` when the query is < 3 chars.

**Response (200):** Array of matching thoughts, ordered by relevance rank.

### GET `/api/thoughts/random?l0_id={uuid}&l1_id={uuid}`

Both query params optional. Returns a single random active thought under the filter.

**Response (200):** Single thought object.

### GET `/api/thoughts/map`

Heavy preload endpoint for app launch. Returns the full hierarchy, capped at 50 thoughts per signal.

**Response (200):**
```json
[
  {
    "id": "l0-uuid",
    "slug": "relationships",
    "name": "Relationships",
    "signals": [
      {
        "id": "l1-uuid",
        "slug": "frustration",
        "name": "Frustration",
        "thoughts": [
          { "id": "l2-uuid", "title": "...", "ground": "...", "reframe": "...", "release": "...", "take_action": "...", "take_action_shape": "workspace_rectangle" }
        ]
      }
    ]
  }
]
```

Client should cache the response for ~5 minutes.

### POST `/api/thoughts/bulk`

**Request:**
```json
{ "thought_ids": ["uuid-1", "uuid-2", "uuid-3"] }
```

**Response (200):** Array of matching thought objects. Unknown or soft-deleted IDs are omitted silently.

### POST `/api/thoughts/recommend`

**Request:**
```json
{
  "l0_id": "required-uuid",
  "l1_id": "optional-uuid",
  "context": "I had a fight with my partner this morning"
}
```

v1 implementation: returns up to 10 active thoughts matching `l0_id`/`l1_id`, ordered by `created_at DESC`.
v2 (planned): Gemini-ranked by the `context` string.

**Response (200):** Array of thought objects with an added `score` field (v1: all `1.0`).

### POST `/api/thoughts/` (admin)

**Request:**
```json
{
  "l0_id": "required-uuid",
  "l1_id": "required-uuid",
  "title": "Short thought statement",
  "ground": "Grounding card copy",
  "reframe": "Reframe card copy",
  "release": "Release card copy",
  "take_action": "Concrete action prompt",
  "take_action_shape": "workspace_rectangle",
  "take_action_light_color": "#FFFBE3",
  "take_action_dark_color": "#18B96E"
}
```

**Admin panel thought structure:**
```json
{
  "l0_id": "category uuid",
  "l1_id": "signal uuid",
  "title": "thought text shown on the picker card",
  "ground": "first battle response / grounding card",
  "reframe": "second battle response / reframe card",
  "release": "release card copy",
  "take_action": "third battle response / concrete action prompt",
  "take_action_shape": "workspace_rectangle or relationship_ellipse",
  "take_action_light_color": "light card background hex color",
  "take_action_dark_color": "dark/action accent hex color"
}
```

**Response (201):** Created thought with `created_by` set to the admin user.

**Errors:** `403` caller lacks `admin` role, `422` bad UUIDs, `404` l0/l1 mismatch.

### PUT `/api/thoughts/{thought_id}` (admin)

Partial update — all fields optional. At least one field required.

**Response (200):** Updated thought.

### DELETE `/api/thoughts/{thought_id}` (admin)

**Soft delete** — sets `is_active = false`. The row remains in the table for audit. Reads automatically filter out soft-deleted thoughts.

**Response (200):** `{ "message": "deleted" }`

---

## Full Endpoint Reference

### Main App Endpoints

| # | Method | Path | Auth | Module |
|---|--------|------|:----:|--------|
| 1 | POST | `/api/tribes` | Bearer | Tribes |
| 2 | GET | `/api/tribes` | Public | Tribes |
| 3 | GET | `/api/tribes/me` | Bearer | Tribes |
| 4 | GET | `/api/tribes/{tribe_id}` | Public | Tribes |
| 5 | PATCH | `/api/tribes/{tribe_id}` | Bearer | Tribes |
| 6 | DELETE | `/api/tribes/{tribe_id}` | Bearer | Tribes |
| 7 | POST | `/api/tribes/validate` | Public | Tribes |
| 8 | POST | `/api/tribes/{tribe_id}/join` | Bearer | Membership |
| 9 | GET | `/api/tribes/{tribe_id}/status` | Bearer | Membership |
| 10 | GET | `/api/tribes/{tribe_id}/members` | Public | Membership |
| 11 | DELETE | `/api/tribes/{tribe_id}/leave` | Bearer | Membership |
| 12 | DELETE | `/api/tribes/{tribe_id}/members/{user_id}` | Bearer | Membership |
| 13 | PATCH | `/api/tribes/{tribe_id}/members/{user_id}/role` | Bearer | Membership |
| 14 | POST | `/api/tribes/{tribe_id}/invites` | Bearer | Membership |
| 15 | GET | `/api/notifications` | Bearer | Notifications |
| 16 | POST | `/api/notifications` | Public | Notifications |
| 17 | PATCH | `/api/notifications/{id}/read` | Bearer | Notifications |
| 18 | DELETE | `/api/notifications/{id}` | Bearer | Notifications |
| 19 | POST | `/api/invites/{id}/respond` | Bearer | Actions |
| 20 | POST | `/api/requests/{id}/respond` | Bearer | Actions |
| 21 | POST | `/api/challenges/{id}/respond` | Bearer | Actions |
| 22 | GET | `/api/challenges/{id}` | Bearer | Actions |
| 23 | GET | `/api/users/{user_id}` | Public | Users |
| 24 | POST | `/api/push/register` | Bearer | Push |
| 25 | GET | `/api/sessions` | Public | MindMirror |
| 26 | GET | `/api/sessions/{session_id}` | Public | MindMirror |
| 27 | POST | `/api/sessions/{session_id}/rating` | Bearer | MindMirror |
| 28 | GET | `/api/categories` | Public | MindMirror |
| 29 | GET | `/api/user/history` | Bearer | MindMirror |
| 30 | GET | `/api/config/theme` | Public | Config |
| 31 | GET | `/api/metadata/goals` | Public | Metadata |
| 32 | GET | `/api/metadata/levels` | Public | Metadata |
| 33 | GET | `/api/users/suggestions` | Public | Metadata |
| 34 | GET | `/api/v1/workouts/browse` | Public | TribeFit |
| 35 | GET | `/api/v1/workouts/categories` | Public | TribeFit |
| 36 | GET | `/api/v1/plans/{plan_id}` | Public | TribeFit |
| 37 | POST | `/api/v1/user/favorites/{item_id}` | Bearer | TribeFit |
| 38 | GET | `/api/v1/exercises/{exercise_id}` | Public | TribeFit |

### Router Endpoints (Bearer auth)

| # | Method | Path | Auth | Module |
|---|--------|------|:----:|--------|
| 39 | POST | `/api/auth/signup` | Public | Auth |
| 40 | POST | `/api/auth/login` | Public | Auth |
| 41 | POST | `/api/auth/refresh` | Public | Auth |
| 42 | POST | `/api/auth/forgot-password` | Public | Auth |
| 43 | POST | `/api/auth/logout` | Bearer | Auth |
| 44 | GET | `/api/auth/session` | Bearer | Auth |
| 45 | PUT | `/api/auth/update-password` | Bearer | Auth |
| 46 | GET | `/api/auth/roles` | Bearer | Auth |
| 47 | GET | `/api/auth/validate-access/{resource}/{id}` | Bearer | Auth |
| 48 | GET | `/api/users-v2/profile` | Bearer | Users |
| 49 | PUT | `/api/users-v2/profile` | Bearer | Users |
| 50 | GET | `/api/users-v2/roles` | Bearer | Users |
| 51 | GET | `/api/users-v2/vitals` | Bearer | Users |
| 52 | POST | `/api/users-v2/vitals` | Bearer | Users |
| 53 | GET | `/api/users-v2/documents` | Bearer | Users |
| 54 | POST | `/api/users-v2/documents` | Bearer | Users |
| 55 | DELETE | `/api/users-v2/documents/{id}` | Bearer | Users |
| 56 | GET | `/api/users-v2/notifications` | Bearer | Users |
| 57 | PUT | `/api/users-v2/notifications/{id}/read` | Bearer | Users |
| 58 | PUT | `/api/users-v2/notifications/read-all` | Bearer | Users |
| 59 | GET | `/api/users-v2/activity` | Bearer | Users |
| 60 | GET | `/api/users-v2/certificates` | Bearer | Users |
| 61 | GET | `/api/users-v2/reminder-preferences` | Bearer | Users |
| 62 | PUT | `/api/users-v2/reminder-preferences` | Bearer | Users |
| 63 | GET | `/api/users-v2/dashboard-summary` | Bearer | Users |
| 64 | GET | `/api/health/vitals` | Bearer | Health |
| 65 | POST | `/api/health/vitals` | Bearer | Health |
| 66 | DELETE | `/api/health/vitals/{id}` | Bearer | Health |
| 67 | GET | `/api/health/documents` | Bearer | Health |
| 68 | POST | `/api/health/documents` | Bearer | Health |
| 69 | DELETE | `/api/health/documents/{id}` | Bearer | Health |
| 70 | GET | `/api/health/vital-sharing` | Bearer | Health |
| 71 | PUT | `/api/health/vital-sharing` | Bearer | Health |
| 72 | GET | `/api/health/document-sharing` | Bearer | Health |
| 73 | POST | `/api/health/document-sharing` | Bearer | Health |
| 74 | PUT | `/api/health/document-sharing/{id}/revoke` | Bearer | Health |
| 75 | GET | `/api/health/comments` | Bearer | Health |
| 76 | POST | `/api/health/comments` | Bearer | Health |
| 77 | GET | `/api/health/sharing-audit` | Bearer | Health |
| 78 | GET | `/api/health/prescriptions/{id}` | Bearer | Health |
| 79 | GET | `/api/health/food-recommendations` | Bearer | Health |
| 80 | GET | `/api/health/insights` | Bearer | Health |
| 81 | GET | `/api/health/disease-profile` | Bearer | Health (AI) |
| 82 | POST | `/api/health/disease-profile/generate` | Bearer | Health (AI) |
| 83 | POST | `/api/health/reanalyze` | Bearer | Health (AI) |
| 84 | POST | `/api/health/parse-lab-report` | Bearer | Health (AI) |
| 85 | POST | `/api/health/chat` | Bearer | Health (SSE) |
| 86 | GET | `/api/experts/categories` | Public | Experts |
| 87 | GET | `/api/experts/list` | Public | Experts |
| 88 | GET | `/api/experts/detail/{id}` | Public | Experts |
| 89 | GET | `/api/experts/availability/{id}` | Public | Experts |
| 90 | POST | `/api/experts/book` | Bearer | Experts |
| 91 | GET | `/api/experts/appointments` | Bearer | Experts |
| 92 | PUT | `/api/experts/appointments/{id}/cancel` | Bearer | Experts |
| 93 | GET | `/api/experts/remarks/{id}` | Bearer | Experts |
| 94 | GET | `/api/experts/my-experts` | Bearer | Experts |
| 95 | GET | `/api/experts/expert/profile` | Bearer (Expert) | Experts |
| 96 | PUT | `/api/experts/expert/profile` | Bearer (Expert) | Experts |
| 97 | GET | `/api/experts/expert/availability` | Bearer (Expert) | Experts |
| 98 | POST | `/api/experts/expert/availability` | Bearer (Expert) | Experts |
| 99 | DELETE | `/api/experts/expert/availability/{id}` | Bearer (Expert) | Experts |
| 100 | GET | `/api/experts/expert/appointments` | Bearer (Expert) | Experts |
| 101 | PUT | `/api/experts/expert/appointments/{id}` | Bearer (Expert) | Experts |
| 102 | POST | `/api/experts/expert/remarks` | Bearer (Expert) | Experts |
| 103 | GET | `/api/experts/expert/clients` | Bearer (Expert) | Experts |
| 104 | GET | `/api/experts/expert/data-permissions` | Bearer (Expert) | Experts |
| 105 | GET | `/api/experts/expert/shared-vitals/{id}` | Bearer (Expert) | Experts |
| 106 | GET | `/api/experts/expert/shared-documents/{id}` | Bearer (Expert) | Experts |
| 107 | GET | `/api/programs/list` | Public | Programs |
| 108 | GET | `/api/programs/detail/{id}` | Public | Programs |
| 109 | GET | `/api/programs/enrollments` | Bearer | Programs |
| 110 | GET | `/api/programs/enrollment/{id}` | Bearer | Programs |
| 111 | GET | `/api/programs/sessions/{id}` | Bearer | Programs |
| 112 | GET | `/api/programs/my-sessions/{id}` | Bearer | Programs |
| 113 | GET | `/api/programs/experts/{id}` | Bearer | Programs |
| 114 | POST | `/api/programs/request-expert` | Bearer | Programs |
| 115 | POST | `/api/programs/request-completion` | Bearer | Programs |
| 116 | GET | `/api/programs/progress-summary/{id}` | Bearer | Programs |
| 117 | GET | `/api/masterclass/list` | Public | Masterclass |
| 118 | GET | `/api/masterclass/detail/{id}` | Public | Masterclass |
| 119 | GET | `/api/masterclass/access` | Bearer | Masterclass |
| 120 | GET | `/api/masterclass/module/{id}` | Bearer | Masterclass |
| 121 | GET | `/api/masterclass/progress/{id}` | Bearer | Masterclass |
| 122 | POST | `/api/masterclass/progress` | Bearer | Masterclass |
| 123 | DELETE | `/api/masterclass/progress/module/{id}` | Bearer | Masterclass |
| 124 | GET | `/api/masterclass/certificates` | Bearer | Masterclass |
| 125 | GET | `/api/masterclass/progress-summary/{id}` | Bearer | Masterclass |
| 126 | GET | `/api/platform/settings` | Public | Platform |
| 127 | GET | `/api/platform/reviews` | Public | Platform |
| 128 | GET | `/api/platform/campaigns/active` | Public | Platform |
| 129 | GET | `/api/platform/campaign/{slug}` | Public | Platform |
| 130 | POST | `/api/snapshots/` | Bearer | Snapshots |
| 131 | GET | `/api/snapshots/` | Bearer | Snapshots |
| 132 | GET | `/api/snapshots/{id}` | Bearer | Snapshots |
| 133 | DELETE | `/api/snapshots/{id}` | Bearer | Snapshots |
| 134 | GET | `/api/snapshots/feed/personal` | Bearer | Snapshots |
| 135 | GET | `/api/snapshots/feed/tribe/{id}` | Bearer | Snapshots |
| 136 | GET | `/api/snapshots/feed/community` | Bearer | Snapshots |
| 137 | POST | `/api/snapshots/upload-url` | Bearer | Snapshots |
| 138 | GET | `/api/challenges-v2/buddy` | Bearer | Challenges |
| 139 | POST | `/api/challenges-v2/buddy/request` | Bearer | Challenges |
| 140 | GET | `/api/challenges-v2/buddy/requests` | Bearer | Challenges |
| 141 | PUT | `/api/challenges-v2/buddy/requests/{id}/respond` | Bearer | Challenges |
| 142 | DELETE | `/api/challenges-v2/buddy/remove` | Bearer | Challenges |
| 143 | GET | `/api/challenges-v2/buddy/friends` | Bearer | Challenges |
| 144 | GET | `/api/challenges-v2/templates` | Bearer | Challenges |
| 145 | GET | `/api/challenges-v2/templates/{id}` | Bearer | Challenges |
| 146 | POST | `/api/challenges-v2/send` | Bearer | Challenges |
| 147 | GET | `/api/challenges-v2/ongoing` | Bearer | Challenges |
| 148 | GET | `/api/challenges-v2/history` | Bearer | Challenges |
| 149 | GET | `/api/challenges-v2/{id}` | Bearer | Challenges |
| 150 | PUT | `/api/challenges-v2/{id}/progress` | Bearer | Challenges |
| 151 | PUT | `/api/challenges-v2/{id}/finish` | Bearer | Challenges |
| 152 | PUT | `/api/challenges-v2/{id}/abort` | Bearer | Challenges |
| 153 | GET | `/api/challenges-v2/{id}/result` | Bearer | Challenges |
| 154 | POST | `/api/bug-reports/` | Bearer | Bug Reports |
| 155 | POST | `/api/bug-reports/upload-screenshot` | Bearer | Bug Reports |
| 156 | GET | `/api/bug-reports/my` | Bearer | Bug Reports |
| 157 | GET | `/api/bug-reports/my/{id}` | Bearer | Bug Reports |
| 158 | PUT | `/api/bug-reports/my/{id}` | Bearer | Bug Reports |
| 159 | DELETE | `/api/bug-reports/my/{id}` | Bearer | Bug Reports |
| 160 | GET | `/api/bug-reports/admin/all` | Bearer (Admin) | Bug Reports |
| 161 | GET | `/api/bug-reports/admin/{id}` | Bearer (Admin) | Bug Reports |
| 162 | PUT | `/api/bug-reports/admin/{id}/status` | Bearer (Admin) | Bug Reports |
| 163 | PUT | `/api/bug-reports/admin/{id}/priority` | Bearer (Admin) | Bug Reports |
| 164 | DELETE | `/api/bug-reports/admin/{id}` | Bearer (Admin) | Bug Reports |
| 165 | GET | `/api/bug-reports/admin/stats/summary` | Bearer (Admin) | Bug Reports |
| 166 | POST | `/api/messaging/otp/send` | Public | Messaging |
| 167 | POST | `/api/messaging/otp/verify` | Public | Messaging |
| 168 | POST | `/api/messaging/otp/resend` | Public | Messaging |
| 169 | POST | `/api/messaging/sms/send` | Bearer (Admin) | Messaging |
| 170 | POST | `/api/messaging/sms/bulk` | Bearer (Admin) | Messaging |
| 171 | POST | `/api/messaging/email/send` | Bearer (Admin) | Messaging |
| 172 | POST | `/api/messaging/email/bulk` | Bearer (Admin) | Messaging |
| 173 | POST | `/api/messaging/email/notify-all` | Bearer (Admin) | Messaging |
| 174 | GET | `/api/admin/mm/sessions` | Bearer (Admin) | Admin |
| 175 | POST | `/api/admin/mm/sessions` | Bearer (Admin) | Admin |
| 176 | PUT | `/api/admin/mm/sessions/{id}` | Bearer (Admin) | Admin |
| 177 | DELETE | `/api/admin/mm/sessions/{id}` | Bearer (Admin) | Admin |
| 178 | GET | `/api/admin/mm/themes` | Bearer (Admin) | Admin |
| 179 | POST | `/api/admin/mm/themes` | Bearer (Admin) | Admin |
| 180 | PUT | `/api/admin/mm/themes/{id}` | Bearer (Admin) | Admin |
| 181 | DELETE | `/api/admin/mm/themes/{id}` | Bearer (Admin) | Admin |
| 182 | GET | `/api/admin/tf/exercises` | Bearer (Admin) | Admin |
| 183 | POST | `/api/admin/tf/exercises` | Bearer (Admin) | Admin |
| 184 | PUT | `/api/admin/tf/exercises/{id}` | Bearer (Admin) | Admin |
| 185 | DELETE | `/api/admin/tf/exercises/{id}` | Bearer (Admin) | Admin |
| 186 | GET | `/api/admin/tf/browse-items` | Bearer (Admin) | Admin |
| 187 | POST | `/api/admin/tf/browse-items` | Bearer (Admin) | Admin |
| 188 | PUT | `/api/admin/tf/browse-items/{id}` | Bearer (Admin) | Admin |
| 189 | DELETE | `/api/admin/tf/browse-items/{id}` | Bearer (Admin) | Admin |
| 190 | GET | `/api/admin/tf/plans` | Bearer (Admin) | Admin |
| 191 | GET | `/api/admin/tf/plans/{id}` | Bearer (Admin) | Admin |
| 192 | POST | `/api/admin/tf/plans` | Bearer (Admin) | Admin |
| 193 | PUT | `/api/admin/tf/plans/{id}` | Bearer (Admin) | Admin |
| 194 | POST | `/api/admin/tf/plans/{id}/days` | Bearer (Admin) | Admin |
| 195 | DELETE | `/api/admin/tf/plans/{id}` | Bearer (Admin) | Admin |
| 196 | GET | `/api/admin/tribes` | Bearer (Admin) | Admin |
| 197 | POST | `/api/admin/tribes` | Bearer (Admin) | Admin |
| 198 | PUT | `/api/admin/tribes/{id}` | Bearer (Admin) | Admin |
| 199 | DELETE | `/api/admin/tribes/{id}` | Bearer (Admin) | Admin |
| 200 | GET | `/api/admin/tribes/{id}/members` | Bearer (Admin) | Admin |
| 201 | GET | `/api/admin/notifications` | Bearer (Admin) | Admin |
| 202 | POST | `/api/admin/notifications` | Bearer (Admin) | Admin |
| 203 | POST | `/api/admin/notifications/broadcast` | Bearer (Admin) | Admin |
| 204 | DELETE | `/api/admin/notifications/{id}` | Bearer (Admin) | Admin |
| 205 | POST | `/api/admin/upload` | Bearer (Admin) | Admin |
| 206 | GET | `/api/admin/stats` | Bearer (Admin) | Admin |
| 207 | GET | `/api/v1/board/me` | Bearer | Vision Board |
| 208 | GET | `/api/v1/board/{user_id}/view` | Bearer | Vision Board |
| 209 | PUT | `/api/v1/board/profile` | Bearer | Vision Board |
| 210 | PUT | `/api/v1/board/config` | Bearer | Vision Board |
| 211 | POST | `/api/v1/board/config/background` | Bearer | Vision Board |
| 212 | GET | `/api/v1/board/posts` | Bearer | Vision Board |
| 213 | POST | `/api/v1/board/posts` | Bearer | Vision Board |
| 214 | POST | `/api/v1/board/posts/upload` | Bearer | Vision Board |
| 215 | POST | `/api/v1/board/posts/upload-url` | Bearer | Vision Board |
| 216 | PUT | `/api/v1/board/posts/{id}` | Bearer | Vision Board |
| 217 | PUT | `/api/v1/board/posts/reorder` | Bearer | Vision Board |
| 218 | DELETE | `/api/v1/board/posts/{id}` | Bearer | Vision Board |
| 219 | POST | `/api/nutrition/diary` | Bearer | Nutrition |
| 220 | GET | `/api/nutrition/diary?date=` | Bearer | Nutrition |
| 221 | PUT | `/api/nutrition/diary/{entry_id}` | Bearer | Nutrition |
| 222 | DELETE | `/api/nutrition/diary/{entry_id}` | Bearer | Nutrition |
| 223 | GET | `/api/nutrition/summary?date=` | Bearer | Nutrition |
| 224 | GET | `/api/nutrition/goals` | Bearer | Nutrition |
| 225 | PUT | `/api/nutrition/goals` | Bearer | Nutrition |
| 226 | GET | `/api/nutrition/food-search?q=` | Bearer | Nutrition |
| 227 | POST | `/api/nutrition/scan-food` | Bearer | Nutrition |
| 227a | POST | `/api/nutrition/parse-voice` | Bearer | Nutrition |
| 228 | POST | `/api/nutrition/chat` | Bearer | Nutrition (AI) |
| 229 | POST | `/api/nutrition/chat/image` | Bearer | Nutrition (AI) |
| 230 | GET | `/api/nutrition/chat/history` | Bearer | Nutrition |
| 231 | GET | `/api/nutrition/chat/history/{id}` | Bearer | Nutrition |
| 232 | DELETE | `/api/nutrition/chat/history/{id}` | Bearer | Nutrition |
| 233 | POST | `/api/auth/resend-otp` | Public | Auth (v4.2) |
| 234 | POST | `/api/workout/start` | Bearer | Workout Sessions |
| 235 | GET | `/api/workout/{session_id}` | Bearer | Workout Sessions |
| 236 | POST | `/api/workout/progress` | Bearer | Workout Sessions |
| 237 | POST | `/api/workout/pause` | Bearer | Workout Sessions |
| 238 | POST | `/api/workout/resume` | Bearer | Workout Sessions |
| 239 | GET | `/api/workout/session/{session_id}` | Bearer | Workout Sessions |
| 240 | POST | `/api/workout/complete` | Bearer | Workout Sessions |
| 241 | POST | `/api/workout/challenge-update` | Bearer | Workout Sessions |
| 242 | GET | `/api/dashboard` | Bearer | Dashboard |
| 243 | GET | `/api/user/profile` | Bearer | User (alias) |
| 244 | PUT | `/api/user/profile` | Bearer | User (alias) |
| 245 | PUT | `/api/user/fitness` | Bearer | User (alias) |
| 246 | POST | `/api/user/profile/image` | Bearer | User (alias) |
| 247 | DELETE | `/api/user/profile/image` | Bearer | User (alias) |
| 248 | POST | `/api/user/changepassword/request-otp` | Bearer | User (alias) |
| 249 | POST | `/api/user/changepassword` | Bearer | User (alias) |
| 250 | GET | `/api/user/stats` | Bearer | User (alias) |
| 251 | GET | `/api/thoughts/categories` | Optional | Thoughts |
| 252 | GET | `/api/thoughts/signals` | Optional | Thoughts |
| 253 | GET | `/api/thoughts/` | Optional | Thoughts |
| 254 | GET | `/api/thoughts/{thought_id}` | Optional | Thoughts |
| 255 | GET | `/api/thoughts/search` | Optional | Thoughts |
| 256 | GET | `/api/thoughts/random` | Optional | Thoughts |
| 257 | GET | `/api/thoughts/map` | Optional | Thoughts |
| 258 | POST | `/api/thoughts/bulk` | Optional | Thoughts |
| 259 | POST | `/api/thoughts/recommend` | Optional | Thoughts |
| 260 | POST | `/api/thoughts/` | Admin | Thoughts |
| 261 | PUT | `/api/thoughts/{thought_id}` | Admin | Thoughts |
| 262 | DELETE | `/api/thoughts/{thought_id}` | Admin | Thoughts |
