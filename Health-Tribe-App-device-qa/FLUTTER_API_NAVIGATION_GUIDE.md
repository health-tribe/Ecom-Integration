# Flutter API Integration & Navigation Flow Guide

> **Version:** 2.0.0  
> **Last Updated:** 2026-03-07  
> **Base URL:** `https://btifxnmmoydbmgldxphu.supabase.co/functions/v1`  
> **Headers (all requests):** `apikey: <ANON_KEY>`, `Content-Type: application/json`  
> **Auth header:** `Authorization: Bearer <access_token>`

---

## Table of Contents

1. [Navigation Architecture](#1-navigation-architecture)
2. [Authentication Architecture (Detailed)](#2-authentication-architecture-detailed)
3. [Auth Flow & Parameters](#3-auth-flow--parameters)
4. [Secure Key Storage Implementation](#4-secure-key-storage-implementation)
5. [Module 1: Programs](#5-module-1-programs)
6. [Module 2: Experts](#6-module-2-experts)
7. [Module 3: Health Dashboard](#7-module-3-health-dashboard)
8. [Module 4: Master Hub (Masterclasses)](#8-module-4-master-hub)
9. [Shared Services: Profile & Notifications](#9-shared-services-profile--notifications)
10. [Platform & Settings](#10-platform--settings)
11. [Payment Flow](#11-payment-flow)
12. [Complete API Checklist](#12-complete-api-checklist)
13. [Implementation Flow Diagrams](#13-implementation-flow-diagrams)

---

## 1. Navigation Architecture

### Bottom Navigation Bar (5 tabs)

```
┌─────────────────────────────────────────────────────┐
│  Home  │  Programs  │  Master Hub  │  Health  │  Profile  │
└─────────────────────────────────────────────────────┘
```

### Full Screen Map

```
App Launch
├── SplashScreen
│   └── Check stored token → api-auth/session
│       ├── Valid → MainShell (BottomNav)
│       └── Invalid → AuthScreen (Login/Signup)
│
├── AuthScreen
│   ├── LoginTab
│   │   └── POST api-auth/login → MainShell
│   ├── SignupTab
│   │   └── POST api-auth/signup → Email Verification / MainShell
│   ├── ForgotPasswordScreen
│   │   └── POST api-auth/forgot-password
│   └── ResetPasswordScreen
│       └── PUT api-auth/update-password
│
├── MainShell (BottomNav)
│   ├── Tab 0: HomeScreen
│   │   ├── GET api-users/dashboard-summary
│   │   ├── GET api-platform/reviews
│   │   └── Cards → navigate to Programs / Experts / Health / Master Hub
│   │
│   ├── Tab 1: ProgramsListScreen (public + logged-in)
│   │   ├── GET api-programs/list
│   │   ├── GET api-programs/enrollments (if logged in)
│   │   └── → ProgramDetailScreen
│   │       ├── GET api-programs/detail/:id
│   │       ├── GET api-programs/enrollment/:programId (if logged in)
│   │       ├── GET api-programs/progress-summary/:programId (if logged in)
│   │       ├── → ProgramSessionsScreen
│   │       │   ├── GET api-programs/sessions/:programId
│   │       │   ├── GET api-programs/my-sessions/:programId
│   │       │   └── POST api-programs/request-completion
│   │       ├── → ProgramExpertsScreen
│   │       │   ├── GET api-programs/experts/:programId
│   │       │   └── POST api-programs/request-expert
│   │       ├── → ConsultationSheet (bottom sheet)
│   │       │   └── POST api-programs/consultation-request
│   │       └── → PaymentFlow
│   │           ├── POST create-razorpay-order
│   │           └── POST verify-razorpay-payment
│   │
│   ├── Tab 2: MasterHubScreen (public list + access-gated content)
│   │   ├── GET api-masterclass/list
│   │   ├── GET api-masterclass/access (if logged in)
│   │   └── → MasterclassDetailScreen
│   │       ├── GET api-masterclass/detail/:id
│   │       ├── GET api-masterclass/progress/:masterclassId
│   │       ├── GET api-masterclass/progress-summary/:masterclassId
│   │       └── → ModulePlayerScreen
│   │           ├── GET api-masterclass/module/:moduleId
│   │           ├── POST api-masterclass/progress
│   │           └── DELETE api-masterclass/progress/module/:moduleId
│   │       └── → CertificateScreen
│   │           └── GET api-masterclass/certificates
│   │
│   ├── Tab 3: HealthDashboardScreen (logged in only)
│   │   ├── VitalsTab
│   │   │   ├── GET api-health/vitals
│   │   │   ├── POST api-health/vitals
│   │   │   └── DELETE api-health/vitals/:id
│   │   ├── DocumentsTab
│   │   │   ├── GET api-health/documents
│   │   │   ├── POST api-health/documents
│   │   │   ├── DELETE api-health/documents/:id
│   │   │   └── POST api-health/upload-url (signed URL for file upload)
│   │   ├── SharingTab
│   │   │   ├── GET api-health/vital-sharing
│   │   │   ├── PUT api-health/vital-sharing
│   │   │   ├── GET api-health/document-sharing
│   │   │   ├── POST api-health/document-sharing
│   │   │   ├── PUT api-health/document-sharing/:id/revoke
│   │   │   └── GET api-health/sharing-audit
│   │   ├── CommentsTab
│   │   │   ├── GET api-health/comments
│   │   │   └── POST api-health/comments
│   │   └── PrescriptionsTab
│   │       └── GET api-health/prescriptions/:appointmentId
│   │
│   └── Tab 4: ProfileScreen
│       ├── GET api-users/profile
│       ├── PUT api-users/profile
│       ├── GET api-users/roles
│       ├── GET api-users/certificates
│       ├── GET api-users/reminder-preferences
│       ├── PUT api-users/reminder-preferences
│       ├── → NotificationsScreen
│       │   ├── GET api-users/notifications
│       │   ├── PUT api-users/notifications/:id/read
│       │   └── PUT api-users/notifications/read-all
│       └── POST api-auth/logout
│
├── ExpertsScreen (accessed from Home or Programs, logged-in only)
│   ├── GET api-experts/categories
│   ├── GET api-experts/list
│   ├── → ExpertDetailScreen
│   │   ├── GET api-experts/detail/:expertId
│   │   ├── GET api-experts/availability/:expertId
│   │   └── → BookingSheet
│   │       └── POST api-experts/book
│   ├── → AppointmentsScreen
│   │   ├── GET api-experts/appointments
│   │   ├── PUT api-experts/appointments/:id/cancel
│   │   └── → AppointmentRemarksScreen
│   │       └── GET api-experts/remarks/:appointmentId
│   └── → MyExpertsScreen
│       └── GET api-experts/my-experts
│
└── Legal/Static Screens
    ├── PrivacyPolicyScreen
    ├── TermsScreen
    ├── ContactScreen
    └── ShippingPolicyScreen
```

### Auth Guard Logic

```dart
// In GoRouter or Navigator guard:
// 1. Check token exists in SecureStorage
// 2. Validate with GET api-auth/session
// 3. If valid → allow navigation
// 4. If 401 → try POST api-auth/refresh
// 5. If refresh fails → redirect to AuthScreen

// Screens requiring auth:
// - HealthDashboardScreen
// - ExpertsScreen (all sub-screens)
// - ProfileScreen
// - NotificationsScreen
// - AppointmentsScreen
// - BookingSheet
// - Program enrollment/session actions

// Screens accessible without auth:
// - ProgramsListScreen (browse only)
// - ProgramDetailScreen (browse only, no enrollment actions)
// - MasterHubScreen (list only, content gated)
// - MasterclassDetailScreen (module list only, content gated)
// - AuthScreen, SplashScreen, Legal pages
```

---

## 2. Authentication Architecture (Detailed)

This section provides a comprehensive implementation guide for the authentication mechanism between the Flutter mobile app and the backend API layer.

### 2.1 Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────┐
│                        FLUTTER APP                                  │
│                                                                     │
│  ┌──────────────┐    ┌──────────────┐    ┌──────────────────────┐  │
│  │  AuthProvider │    │ SecureStorage│    │   ApiService         │  │
│  │  (Riverpod/  │◄──►│ (encrypted)  │◄──►│  (HTTP + interceptor)│  │
│  │   Bloc)      │    │              │    │                      │  │
│  └──────┬───────┘    └──────────────┘    └──────────┬───────────┘  │
│         │                                           │               │
└─────────┼───────────────────────────────────────────┼───────────────┘
          │                                           │
          │  Login/Signup/Refresh                      │  All API calls
          │  (no auth header)                          │  (Bearer token)
          ▼                                           ▼
┌─────────────────────────────────────────────────────────────────────┐
│                    API GATEWAY (Edge Functions)                      │
│                                                                     │
│  ┌──────────────┐  ┌────────────┐  ┌────────────┐  ┌───────────┐  │
│  │  api-auth    │  │ api-users  │  │ api-health │  │ api-*     │  │
│  │              │  │            │  │            │  │           │  │
│  │ • login      │  │ • profile  │  │ • vitals   │  │ • all     │  │
│  │ • signup     │  │ • notifs   │  │ • docs     │  │   modules │  │
│  │ • refresh    │  │ • activity │  │ • sharing  │  │           │  │
│  │ • session    │  │            │  │            │  │           │  │
│  └──────┬───────┘  └─────┬──────┘  └─────┬──────┘  └─────┬─────┘  │
│         │                │               │               │         │
│         ▼                ▼               ▼               ▼         │
│  ┌─────────────────────────────────────────────────────────────┐   │
│  │              JWT Validation Layer                            │   │
│  │  1. Extract Authorization header                            │   │
│  │  2. Create Supabase client with user's JWT                  │   │
│  │  3. Call auth.getUser() to validate                         │   │
│  │  4. Extract user_id for scoped queries                      │   │
│  │  5. RLS policies enforce row-level access                   │   │
│  └─────────────────────────────────────────────────────────────┘   │
│                              │                                      │
│                              ▼                                      │
│  ┌─────────────────────────────────────────────────────────────┐   │
│  │              Supabase (Database + Auth + Storage)           │   │
│  │  • auth.users — identity management                        │   │
│  │  • profiles — user metadata (auto-created via trigger)     │   │
│  │  • user_roles — RBAC (admin/user/expert)                   │   │
│  │  • RLS policies — per-row data isolation                   │   │
│  │  • Storage buckets — media (public), documents (private)   │   │
│  └─────────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────────┘
```

### 2.2 Authentication Mechanism — Step by Step

#### Phase 1: Initial App Launch

```
┌──────────┐     ┌──────────────┐     ┌─────────────┐     ┌──────────┐
│  App     │     │ SecureStorage│     │  api-auth   │     │ Supabase │
│  Start   │     │              │     │  /session   │     │          │
└────┬─────┘     └──────┬───────┘     └──────┬──────┘     └────┬─────┘
     │                  │                     │                 │
     │  Read tokens     │                     │                 │
     ├─────────────────►│                     │                 │
     │                  │                     │                 │
     │  access_token +  │                     │                 │
     │  refresh_token   │                     │                 │
     │◄─────────────────┤                     │                 │
     │                  │                     │                 │
     │  GET /session (Bearer: access_token)   │                 │
     ├────────────────────────────────────────►│                 │
     │                  │                     │  getUser(jwt)   │
     │                  │                     ├────────────────►│
     │                  │                     │  user object    │
     │                  │                     │◄────────────────┤
     │                  │                     │                 │
     │  { user, profile, roles }              │                 │
     │◄────────────────────────────────────────┤                 │
     │                  │                     │                 │
     │  Initialize AuthProvider state         │                 │
     │  Navigate → MainShell                  │                 │
     ▼                  │                     │                 │
```

#### Phase 2: Login Flow

```
┌──────────┐     ┌──────────────┐     ┌─────────────┐     ┌──────────┐
│  Login   │     │ SecureStorage│     │  api-auth   │     │ Supabase │
│  Screen  │     │              │     │  /login     │     │  Auth    │
└────┬─────┘     └──────┬───────┘     └──────┬──────┘     └────┬─────┘
     │                  │                     │                 │
     │  POST /login {email, password}         │                 │
     ├────────────────────────────────────────►│                 │
     │                  │                     │ signInWithPwd   │
     │                  │                     ├────────────────►│
     │                  │                     │ session + user  │
     │                  │                     │◄────────────────┤
     │                  │                     │                 │
     │                  │                     │ fetch user_roles│
     │                  │                     │ (service key)   │
     │                  │                     ├────────────────►│
     │                  │                     │ roles[]         │
     │                  │                     │◄────────────────┤
     │                  │                     │                 │
     │  { user, session: {access_token,       │                 │
     │    refresh_token}, roles }              │                 │
     │◄────────────────────────────────────────┤                 │
     │                  │                     │                 │
     │  Store tokens    │                     │                 │
     ├─────────────────►│                     │                 │
     │  (encrypted)     │                     │                 │
     │                  │                     │                 │
     │  Update AuthProvider → MainShell       │                 │
     ▼                  │                     │                 │
```

#### Phase 3: Authenticated API Call (Any Module)

```
┌──────────┐     ┌──────────────┐     ┌─────────────┐     ┌──────────┐
│  Any     │     │  ApiService  │     │  api-*      │     │ Supabase │
│  Screen  │     │  + Interceptor│    │  (any module)│    │          │
└────┬─────┘     └──────┬───────┘     └──────┬──────┘     └────┬─────┘
     │                  │                     │                 │
     │  call API        │                     │                 │
     ├─────────────────►│                     │                 │
     │                  │                     │                 │
     │                  │  Add headers:       │                 │
     │                  │  apikey: ANON_KEY   │                 │
     │                  │  Authorization:     │                 │
     │                  │    Bearer <token>   │                 │
     │                  ├────────────────────►│                 │
     │                  │                     │  validate JWT   │
     │                  │                     ├────────────────►│
     │                  │                     │  user_id        │
     │                  │                     │◄────────────────┤
     │                  │                     │                 │
     │                  │                     │  query with     │
     │                  │                     │  user_id scope  │
     │                  │                     │  + RLS policies │
     │                  │                     ├────────────────►│
     │                  │                     │  data           │
     │                  │                     │◄────────────────┤
     │                  │  response           │                 │
     │                  │◄────────────────────┤                 │
     │  data            │                     │                 │
     │◄─────────────────┤                     │                 │
     ▼                  │                     │                 │
```

#### Phase 4: Automatic Token Refresh (401 Interceptor)

```
┌──────────┐     ┌──────────────┐     ┌─────────────┐     ┌──────────┐
│  Any     │     │  ApiService  │     │  api-*      │     │ api-auth │
│  Screen  │     │  Interceptor │     │  (any)      │     │ /refresh │
└────┬─────┘     └──────┬───────┘     └──────┬──────┘     └────┬─────┘
     │                  │                     │                 │
     │  call API        │                     │                 │
     ├─────────────────►│                     │                 │
     │                  ├────────────────────►│                 │
     │                  │  401 Unauthorized   │                 │
     │                  │◄────────────────────┤                 │
     │                  │                     │                 │
     │                  │  POST /refresh      │                 │
     │                  │  {refresh_token}    │                 │
     │                  ├─────────────────────────────────────►│
     │                  │                     │                 │
     │                  │  ┌─ If refresh succeeds:             │
     │                  │  │  new access_token + refresh_token │
     │                  │◄─┤──────────────────────────────────┤
     │                  │  │                  │                 │
     │                  │  │  Update SecureStorage             │
     │                  │  │  Retry original request           │
     │                  │  │  with new token                   │
     │                  │  ├────────────────►│                 │
     │                  │  │  200 OK + data  │                 │
     │                  │◄─┤────────────────┤                 │
     │  data            │  │                  │                 │
     │◄─────────────────┤  │                  │                 │
     │                  │  │                  │                 │
     │                  │  └─ If refresh fails:                │
     │                  │     Clear tokens                     │
     │                  │     Navigate → AuthScreen            │
     ▼                  │                     │                 │
```

### 2.3 Server-Side Auth Validation (Edge Function Pattern)

Every protected edge function endpoint follows this exact pattern:

```typescript
// Inside each edge function handler:
async function getAuthedClient(req: Request) {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return { client: null, userId: null };

  // Create a Supabase client scoped to this user's JWT
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    { global: { headers: { Authorization: authHeader } } }
  );

  // Validate the JWT and extract the user
  const { data: { user }, error } = await supabase.auth.getUser();
  if (error || !user) return { client: null, userId: null };
  
  return { client: supabase, userId: user.id };
}
```

**Key Security Properties:**
1. The `ANON_KEY` is safe to embed in the Flutter app — it only allows access via RLS policies
2. The `SERVICE_ROLE_KEY` is **never** exposed to the client — only used server-side in edge functions
3. Each API call creates a Supabase client **scoped to the user's JWT**, so RLS policies automatically enforce per-user data isolation
4. Role checks use the `has_role()` database function (SECURITY DEFINER) to prevent recursive RLS issues

### 2.4 Role-Based Access Control (RBAC)

```
┌───────────────────────────────────────────────────────────────┐
│                     RBAC Architecture                         │
├───────────────────────────────────────────────────────────────┤
│                                                               │
│  auth.users (managed by Supabase)                            │
│     │                                                         │
│     │ ON INSERT trigger: handle_new_user()                   │
│     │   → Creates profiles row                               │
│     │   → Creates user_roles row (role = 'user')             │
│     ▼                                                         │
│  ┌─────────────────┐     ┌─────────────────────────┐         │
│  │    profiles      │     │      user_roles         │         │
│  │─────────────────│     │─────────────────────────│         │
│  │ id (= auth.uid) │     │ user_id (= auth.uid)   │         │
│  │ email            │     │ role: app_role enum     │         │
│  │ full_name        │     │   'admin'               │         │
│  │ mobile_no        │     │   'user'                │         │
│  │ avatar_url       │     │   'expert'              │         │
│  └─────────────────┘     └─────────────────────────┘         │
│                                                               │
│  has_role(_user_id, _role) → boolean                         │
│  (SECURITY DEFINER — bypasses RLS, prevents recursion)       │
│                                                               │
│  Role Assignment:                                             │
│  • 'user' — auto-assigned on signup                          │
│  • 'expert' — assigned by admin via create-expert-account    │
│  • 'admin' — manually assigned in database                   │
│                                                               │
│  Flutter App Role Check:                                      │
│  • Login response includes roles[]                           │
│  • GET /session response includes roles[]                    │
│  • Store in AuthProvider for navigation guards               │
│                                                               │
│  Navigation Guards by Role:                                   │
│  • user → Home, Programs, MasterHub, Health, Profile         │
│  • expert → above + ExpertDashboard                          │
│  • admin → above + AdminDashboard                            │
└───────────────────────────────────────────────────────────────┘
```

### 2.5 Headers Reference — What Goes in Every Request

| Header | Value | When Required |
|--------|-------|---------------|
| `apikey` | `eyJhbGci...C4Fc` (Anon Key) | **EVERY** request |
| `Content-Type` | `application/json` | POST/PUT requests |
| `Authorization` | `Bearer <access_token>` | Protected endpoints (✅ Required) |
| `x-client-info` | `flutter-app/1.0.0` | Optional, for analytics |

### 2.6 Error Handling Matrix

| HTTP Status | Meaning | Flutter Action |
|-------------|---------|----------------|
| `200` | Success | Parse response, update state |
| `201` | Created (signup) | Store tokens if session present |
| `400` | Validation error | Show `error` message to user |
| `401` | Token expired/invalid | Trigger refresh flow (Phase 4) |
| `403` | Forbidden (wrong role) | Show access denied, navigate back |
| `404` | Not found | Show appropriate empty state |
| `500` | Server error | Show generic error, log for debugging |

---

## 3. Auth Flow & Parameters

### 2.1 Login

| Property | Value |
|----------|-------|
| **Screen** | `AuthScreen` → Login Tab |
| **API** | `POST api-auth/login` |
| **Auth** | ❌ Public |

**Parameters:**

| Parameter | Type | Required | Validation | Description |
|-----------|------|----------|------------|-------------|
| `email` | `String` | ✅ | Valid email format | User email |
| `password` | `String` | ✅ | Min 6 chars | User password |

**Response Fields:**

| Field | Type | Description |
|-------|------|-------------|
| `user.id` | `String (UUID)` | User ID |
| `user.email` | `String` | User email |
| `session.access_token` | `String (JWT)` | Store in SecureStorage |
| `session.refresh_token` | `String` | Store in SecureStorage |
| `roles` | `List<String>` | `["user"]`, `["user","expert"]`, `["admin"]` |

**Navigation After Login:**
- `roles` contains `"admin"` → AdminDashboard (if implemented)
- `roles` contains `"expert"` → ExpertDashboard (if implemented)
- Default → MainShell (HomeScreen tab)

---

### 2.2 Signup

| Property | Value |
|----------|-------|
| **Screen** | `AuthScreen` → Signup Tab |
| **API** | `POST api-auth/signup` |
| **Auth** | ❌ Public |

**Parameters:**

| Parameter | Type | Required | Validation | Description |
|-----------|------|----------|------------|-------------|
| `email` | `String` | ✅ | Valid email | User email |
| `password` | `String` | ✅ | Min 6 chars | User password |
| `full_name` | `String` | ❌ | Max 100 chars | Display name |
| `mobile_no` | `String` | ❌ | Max 15 chars, digits + country code | Phone number |

**Response Fields:**

| Field | Type | Description |
|-------|------|-------------|
| `user.id` | `String (UUID)` | New user ID |
| `user.email` | `String` | User email |
| `session` | `Object \| null` | `null` if email confirmation required |
| `message` | `String` | `"Signed up successfully"` or `"Confirmation email sent"` |

**Navigation:**
- `session` is not null → MainShell
- `session` is null → Show "Check your email" dialog, stay on AuthScreen

---

### 2.3 Token Refresh

| Property | Value |
|----------|-------|
| **Trigger** | Any API returns 401 |
| **API** | `POST api-auth/refresh` |
| **Auth** | ❌ Public |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `refresh_token` | `String` | ✅ | Stored refresh token |

**Response:** New `access_token` + `refresh_token` → update SecureStorage

---

### 2.4 Forgot Password

| Property | Value |
|----------|-------|
| **Screen** | `ForgotPasswordScreen` |
| **API** | `POST api-auth/forgot-password` |
| **Auth** | ❌ Public |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `email` | `String` | ✅ | Registered email |
| `redirect_to` | `String` | ❌ | Deep link URL for password reset |

---

### 2.5 Update Password

| Property | Value |
|----------|-------|
| **Screen** | `ResetPasswordScreen` or `ProfileScreen` |
| **API** | `PUT api-auth/update-password` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Validation | Description |
|-----------|------|----------|------------|-------------|
| `password` | `String` | ✅ | Min 6 chars | New password |

---

### 2.6 Session Validation

| Property | Value |
|----------|-------|
| **Trigger** | App launch (SplashScreen) |
| **API** | `GET api-auth/session` |
| **Auth** | ✅ Required |

**Response Fields:**

| Field | Type | Description |
|-------|------|-------------|
| `user.id` | `String (UUID)` | Current user ID |
| `profile` | `Object` | Full profile (name, email, avatar, etc.) |
| `roles` | `List<String>` | User roles for navigation/guards |

---

### 2.7 Logout

| Property | Value |
|----------|-------|
| **Screen** | `ProfileScreen` |
| **API** | `POST api-auth/logout` |
| **Auth** | ✅ Required |

**Post-Action:** Clear SecureStorage → Navigate to AuthScreen

---

## 4. Secure Key Storage Implementation

This section describes how to securely store API credentials and auth tokens in the Flutter app so all modules can access the backend seamlessly.

### 4.1 Storage Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                  Flutter Secure Storage Layer                     │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  ┌──────────────────────────────────────────────────────────┐   │
│  │              SecureStorageService (Singleton)             │   │
│  │──────────────────────────────────────────────────────────│   │
│  │                                                          │   │
│  │  Platform Encryption:                                    │   │
│  │  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐  │   │
│  │  │   iOS        │  │   Android    │  │   Web        │  │   │
│  │  │  Keychain    │  │  EncryptedSP │  │ (dev only)   │  │   │
│  │  │  (kSecClass  │  │  (AES-256    │  │  IndexedDB   │  │   │
│  │  │   Generic)   │  │   CBC + RSA  │  │              │  │   │
│  │  └──────────────┘  │   wrapped)   │  └──────────────┘  │   │
│  │                    └──────────────┘                      │   │
│  │                                                          │   │
│  │  Stored Keys:                                            │   │
│  │  ┌──────────────────────────────────────────────────┐   │   │
│  │  │ KEY                    │ VALUE         │ MUTABLE │   │   │
│  │  │────────────────────────│───────────────│─────────│   │   │
│  │  │ api_base_url           │ <BASE_URL>    │   No    │   │   │
│  │  │ api_anon_key           │ <ANON_KEY>    │   No    │   │   │
│  │  │ auth_access_token      │ JWT string    │   Yes   │   │   │
│  │  │ auth_refresh_token     │ opaque string │   Yes   │   │   │
│  │  │ auth_user_id           │ UUID          │   Yes   │   │   │
│  │  │ auth_user_roles        │ JSON string   │   Yes   │   │   │
│  │  │ auth_user_email        │ email         │   Yes   │   │   │
│  │  │ razorpay_key_id        │ publishable   │   No    │   │   │
│  │  └──────────────────────────────────────────────────┘   │   │
│  └──────────────────────────────────────────────────────────┘   │
│                                                                  │
│  Access Pattern:                                                 │
│  ┌──────────────┐    ┌──────────────┐    ┌──────────────────┐  │
│  │ AuthProvider  │───►│ SecureStorage│◄───│ ApiService       │  │
│  │ (state mgmt) │    │  Service     │    │ (HTTP client)    │  │
│  └──────────────┘    └──────────────┘    └──────────────────┘  │
│         ▲                    ▲                    ▲              │
│         │                    │                    │              │
│  ┌──────┴──────┐  ┌─────────┴──────┐  ┌─────────┴──────────┐ │
│  │ GoRouter    │  │ Payment        │  │ All Module          │ │
│  │ Guards      │  │ Service        │  │ Repositories        │ │
│  └─────────────┘  └────────────────┘  └─────────────────────┘ │
└─────────────────────────────────────────────────────────────────┘
```

### 4.2 Dart Implementation — SecureStorageService

```dart
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureStorageService {
  static final SecureStorageService _instance = SecureStorageService._();
  factory SecureStorageService() => _instance;
  SecureStorageService._();

  final _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  // ─── Static Config Keys (set once at app init) ───
  static const _keyBaseUrl = 'api_base_url';
  static const _keyAnonKey = 'api_anon_key';
  static const _keyRazorpayId = 'razorpay_key_id';

  // ─── Auth Token Keys (updated on login/refresh) ───
  static const _keyAccessToken = 'auth_access_token';
  static const _keyRefreshToken = 'auth_refresh_token';
  static const _keyUserId = 'auth_user_id';
  static const _keyUserRoles = 'auth_user_roles';
  static const _keyUserEmail = 'auth_user_email';

  // ─── Initialize (call once at app startup) ───
  Future<void> initialize() async {
    // These are safe to embed — they are publishable keys
    await _storage.write(
      key: _keyBaseUrl,
      value: 'https://btifxnmmoydbmgldxphu.supabase.co/functions/v1',
    );
    await _storage.write(
      key: _keyAnonKey,
      value: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...',  // your ANON key
    );
    // Razorpay publishable key (not secret)
    await _storage.write(key: _keyRazorpayId, value: '<RAZORPAY_KEY_ID>');
  }

  // ─── Config Getters ───
  Future<String> get baseUrl async =>
      await _storage.read(key: _keyBaseUrl) ?? '';
  Future<String> get anonKey async =>
      await _storage.read(key: _keyAnonKey) ?? '';
  Future<String> get razorpayKeyId async =>
      await _storage.read(key: _keyRazorpayId) ?? '';

  // ─── Auth Token Management ───
  Future<void> saveAuthSession({
    required String accessToken,
    required String refreshToken,
    required String userId,
    String? email,
    List<String>? roles,
  }) async {
    await Future.wait([
      _storage.write(key: _keyAccessToken, value: accessToken),
      _storage.write(key: _keyRefreshToken, value: refreshToken),
      _storage.write(key: _keyUserId, value: userId),
      if (email != null) _storage.write(key: _keyUserEmail, value: email),
      if (roles != null)
        _storage.write(key: _keyUserRoles, value: jsonEncode(roles)),
    ]);
  }

  Future<void> updateTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    await Future.wait([
      _storage.write(key: _keyAccessToken, value: accessToken),
      _storage.write(key: _keyRefreshToken, value: refreshToken),
    ]);
  }

  Future<String?> get accessToken async =>
      await _storage.read(key: _keyAccessToken);
  Future<String?> get refreshToken async =>
      await _storage.read(key: _keyRefreshToken);
  Future<String?> get userId async =>
      await _storage.read(key: _keyUserId);
  Future<String?> get userEmail async =>
      await _storage.read(key: _keyUserEmail);
  Future<List<String>> get userRoles async {
    final raw = await _storage.read(key: _keyUserRoles);
    if (raw == null) return [];
    return List<String>.from(jsonDecode(raw));
  }

  Future<bool> get isLoggedIn async =>
      (await accessToken) != null;

  // ─── Logout ───
  Future<void> clearAuth() async {
    await Future.wait([
      _storage.delete(key: _keyAccessToken),
      _storage.delete(key: _keyRefreshToken),
      _storage.delete(key: _keyUserId),
      _storage.delete(key: _keyUserRoles),
      _storage.delete(key: _keyUserEmail),
    ]);
  }

  // ─── Full Reset (uninstall-like) ───
  Future<void> clearAll() async {
    await _storage.deleteAll();
  }
}
```

### 4.3 Dart Implementation — ApiService with Auto-Refresh

```dart
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

class ApiService {
  static final ApiService _instance = ApiService._();
  factory ApiService() => _instance;
  ApiService._();

  final _storage = SecureStorageService();
  bool _isRefreshing = false;

  /// Build headers for every request
  Future<Map<String, String>> _headers({bool auth = true}) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'apikey': await _storage.anonKey,
    };
    if (auth) {
      final token = await _storage.accessToken;
      if (token != null) {
        headers['Authorization'] = 'Bearer $token';
      }
    }
    return headers;
  }

  /// Core request method with automatic 401 retry
  Future<ApiResponse> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    bool auth = true,
  }) async {
    final baseUrl = await _storage.baseUrl;
    var uri = Uri.parse('$baseUrl/$path');
    if (queryParams != null) {
      uri = uri.replace(queryParameters: queryParams);
    }

    var response = await _rawRequest(method, uri, body: body, auth: auth);

    // Auto-refresh on 401
    if (response.statusCode == 401 && auth && !_isRefreshing) {
      final refreshed = await _refreshToken();
      if (refreshed) {
        // Retry with new token
        response = await _rawRequest(method, uri, body: body, auth: auth);
      } else {
        // Refresh failed — force logout
        await _storage.clearAuth();
        // Notify AuthProvider to navigate to login
        _authExpiredController.add(true);
      }
    }

    return ApiResponse(
      statusCode: response.statusCode,
      data: jsonDecode(response.body),
    );
  }

  Future<http.Response> _rawRequest(
    String method,
    Uri uri, {
    Map<String, dynamic>? body,
    bool auth = true,
  }) async {
    final headers = await _headers(auth: auth);
    final encodedBody = body != null ? jsonEncode(body) : null;

    switch (method) {
      case 'GET':
        return http.get(uri, headers: headers);
      case 'POST':
        return http.post(uri, headers: headers, body: encodedBody);
      case 'PUT':
        return http.put(uri, headers: headers, body: encodedBody);
      case 'DELETE':
        return http.delete(uri, headers: headers);
      default:
        throw UnsupportedError('Method $method not supported');
    }
  }

  Future<bool> _refreshToken() async {
    if (_isRefreshing) return false;
    _isRefreshing = true;
    try {
      final refreshToken = await _storage.refreshToken;
      if (refreshToken == null) return false;

      final baseUrl = await _storage.baseUrl;
      final anonKey = await _storage.anonKey;
      final response = await http.post(
        Uri.parse('$baseUrl/api-auth/refresh'),
        headers: {'Content-Type': 'application/json', 'apikey': anonKey},
        body: jsonEncode({'refresh_token': refreshToken}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        await _storage.updateTokens(
          accessToken: data['session']['access_token'],
          refreshToken: data['session']['refresh_token'],
        );
        return true;
      }
      return false;
    } finally {
      _isRefreshing = false;
    }
  }

  // Stream to notify UI about auth expiry
  final _authExpiredController = StreamController<bool>.broadcast();
  Stream<bool> get onAuthExpired => _authExpiredController.stream;

  // ─── Convenience methods for all modules ───
  Future<ApiResponse> get(String path, {Map<String, String>? query, bool auth = true}) =>
      request('GET', path, queryParams: query, auth: auth);

  Future<ApiResponse> post(String path, {Map<String, dynamic>? body, bool auth = true}) =>
      request('POST', path, body: body, auth: auth);

  Future<ApiResponse> put(String path, {Map<String, dynamic>? body, bool auth = true}) =>
      request('PUT', path, body: body, auth: auth);

  Future<ApiResponse> delete(String path, {bool auth = true}) =>
      request('DELETE', path, auth: auth);
}

class ApiResponse {
  final int statusCode;
  final dynamic data;
  bool get isSuccess => statusCode >= 200 && statusCode < 300;
  String? get error => !isSuccess ? data['error']?.toString() : null;
  ApiResponse({required this.statusCode, required this.data});
}
```

### 4.4 How Modules Access the Backend

Every module repository uses the single `ApiService` instance. The token injection is automatic:

```dart
// Example: HealthRepository — no manual token handling needed
class HealthRepository {
  final _api = ApiService();

  Future<List<Vital>> getVitals({String? metricType, int limit = 30}) async {
    final response = await _api.get(
      'api-health/vitals',
      query: {
        if (metricType != null) 'metric_type': metricType,
        'limit': limit.toString(),
      },
    );
    if (!response.isSuccess) throw ApiException(response.error!);
    return (response.data as List).map((e) => Vital.fromJson(e)).toList();
  }

  Future<void> addVital(VitalInput input) async {
    final response = await _api.post('api-health/vitals', body: input.toJson());
    if (!response.isSuccess) throw ApiException(response.error!);
  }
}

// Example: ProgramsRepository
class ProgramsRepository {
  final _api = ApiService();

  Future<List<Program>> listPrograms() async {
    final response = await _api.get('api-programs/list', auth: false); // public
    if (!response.isSuccess) throw ApiException(response.error!);
    return (response.data as List).map((e) => Program.fromJson(e)).toList();
  }

  Future<EnrollmentStatus> getEnrollment(String programId) async {
    final response = await _api.get('api-programs/enrollment/$programId');
    if (!response.isSuccess) throw ApiException(response.error!);
    return EnrollmentStatus.fromJson(response.data);
  }
}
```

### 4.5 Security Rules Summary

| Rule | Implementation |
|------|---------------|
| **ANON_KEY** is publishable | Embedded in app config, stored in SecureStorage |
| **SERVICE_ROLE_KEY** is secret | **NEVER** in client code — only in edge functions server-side |
| **Access tokens** expire in ~1 hour | Auto-refreshed via 401 interceptor |
| **Refresh tokens** are long-lived | Stored encrypted, cleared on logout |
| **RLS policies** enforce data isolation | Every query runs under user's JWT scope |
| **Roles** checked server-side | `has_role()` SECURITY DEFINER function |
| **File uploads** use signed URLs | Client gets pre-signed URL → uploads directly to storage |
| **Razorpay secret** is server-only | Only `RAZORPAY_KEY_ID` (publishable) in client |

---

## 5. Module 1: Programs

### 3.1 Programs List

| Property | Value |
|----------|-------|
| **Screen** | `ProgramsListScreen` (Tab 1) |
| **API** | `GET api-programs/list` |
| **Auth** | ❌ Public |
| **Navigation** | Tap card → `ProgramDetailScreen(programId)` |

**Response Fields per Program:**

| Field | Type | Nullable | Description |
|-------|------|----------|-------------|
| `id` | `String (UUID)` | ❌ | Program ID — pass to detail screen |
| `title` | `String` | ❌ | Display title |
| `subtitle` | `String` | ✅ | Sub-heading |
| `description` | `String` | ✅ | Full description |
| `price` | `num` | ✅ | Base price (₹) |
| `gst_percent` | `num` | ✅ | GST percentage |
| `image_url` | `String` | ✅ | Hero image URL — load with `CachedNetworkImage` |
| `badge_text` | `String` | ✅ | Badge overlay (e.g. "New", "Popular") |
| `is_published` | `bool` | ✅ | Should always be `true` in this response |
| `highlights` | `List<dynamic>` | ✅ | Feature highlights |
| `features` | `List<dynamic>` | ✅ | Feature list |
| `pain_points` | `List<dynamic>` | ✅ | Problem statements |
| `why_it_works` | `List<dynamic>` | ✅ | Value propositions |
| `faqs` | `List<dynamic>` | ✅ | FAQ items `[{question, answer}]` |

**Additional API (if logged in):**

| API | Purpose |
|-----|---------|
| `GET api-programs/enrollments` | Check which programs user is enrolled in |

**Enrollment Response Fields:**

| Field | Type | Description |
|-------|------|-------------|
| `program_id` | `String (UUID)` | Program reference |
| `is_paid` | `bool` | `true` = actively enrolled |
| `payment_method` | `String` | `"razorpay"` / `"manual"` |
| `enrolled_at` | `String (ISO)` | Enrollment date |
| `access_until` | `String (ISO)` | ✅ Nullable, expiry date |

---

### 3.2 Program Detail

| Property | Value |
|----------|-------|
| **Screen** | `ProgramDetailScreen` |
| **API** | `GET api-programs/detail/:id` |
| **Auth** | ❌ Public |
| **Param** | `:id` = `programId` from list |

**Response Fields (in addition to list fields):**

| Field | Type | Description |
|-------|------|-------------|
| `phases` | `List<Phase>` | Program phases (timeline) |
| `milestones` | `List<Milestone>` | Milestones within phases |
| `pricing` | `List<PricingTier>` | Pricing options |
| `experts` | `List<ExpertMapping>` | Mapped experts |

**Phase Object:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Phase ID |
| `title` | `String` | Phase name |
| `description` | `String` | Phase description |
| `order_index` | `int` | Sort order |
| `week_number` | `int` | Start week |
| `week_end` | `int` | End week |
| `schedule_days` | `List` | Days of week |
| `schedule_dates` | `List` | Specific dates |

**Milestone Object:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Milestone ID |
| `title` | `String` | Milestone title |
| `description` | `String` | Milestone detail |
| `phase_id` | `String (UUID)` | Parent phase |
| `order_index` | `int` | Sort order |
| `session_type` | `String` | `"one_on_one"` / `"group"` / `"self_paced"` |

**PricingTier Object:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Tier ID |
| `label` | `String` | e.g. "3 Months", "6 Months" |
| `price` | `num` | Amount in ₹ |
| `duration_months` | `int` | Duration |
| `is_popular` | `bool` | Highlight flag |
| `order_index` | `int` | Sort order |

**ExpertMapping Object:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Expert ID |
| `full_name` | `String` | Expert name |
| `avatar_url` | `String` | Avatar image URL |
| `specializations` | `List<String>` | Specialization tags |
| `mappings` | `List<{phase_id, milestone_id}>` | Where this expert is mapped |

---

### 3.3 Program Sessions (Enrolled Users)

| Property | Value |
|----------|-------|
| **Screen** | `ProgramSessionsScreen` |
| **API** | `GET api-programs/sessions/:programId` |
| **Auth** | ✅ Required |

**Response Fields per Session:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Session ID |
| `title` | `String` | Session title |
| `session_type` | `String` | `"one_on_one"` / `"group"` / `"self_paced"` |
| `scheduled_at` | `String (ISO)` | Schedule datetime |
| `expert_id` | `String (UUID)` | Assigned expert |
| `expert_name` | `String` | Expert display name |
| `phase_id` | `String (UUID)` | Parent phase |
| `milestone_id` | `String (UUID)` | Parent milestone |
| `is_open_to_all` | `bool` | Open enrollment |
| `max_participants` | `int` | Capacity |

**User Participation API:**

| API | Auth | Purpose |
|-----|------|---------|
| `GET api-programs/my-sessions/:programId` | ✅ | Participation status per session |

**Participation Response:**

| Field | Type | Description |
|-------|------|-------------|
| `session_id` | `String (UUID)` | Reference to session |
| `status` | `String` | `"enrolled"` / `"completed"` |
| `completed_at` | `String (ISO)` | Completion timestamp |
| `completion_requested` | `bool` | User requested completion mark |

---

### 3.4 Request Session Completion

| Property | Value |
|----------|-------|
| **Trigger** | Tap "Mark Complete" on session card |
| **API** | `POST api-programs/request-completion` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `session_id` | `String (UUID)` | ✅ | Session to mark |

---

### 3.5 Request Expert Assignment

| Property | Value |
|----------|-------|
| **Trigger** | Tap "Request Expert" button |
| **API** | `POST api-programs/request-expert` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `program_id` | `String (UUID)` | ✅ | Program reference |
| `milestone_id` | `String (UUID)` | ❌ | Specific milestone |

---

### 3.6 Consultation Request (Public)

| Property | Value |
|----------|-------|
| **Trigger** | "Book Consultation" bottom sheet |
| **API** | `POST api-programs/consultation-request` |
| **Auth** | ❌ Public |

**Parameters:**

| Parameter | Type | Required | Validation | Description |
|-----------|------|----------|------------|-------------|
| `full_name` | `String` | ✅ | Max 100 chars | Name |
| `email` | `String` | ✅ | Valid email | Email |
| `phone` | `String` | ❌ | Max 15 chars | Phone |
| `message` | `String` | ❌ | Max 500 chars | User message |
| `program_id` | `String (UUID)` | ❌ | Valid program ID | Associated program |

---

### 3.7 Program Progress Summary

| Property | Value |
|----------|-------|
| **Screen** | `ProgramDetailScreen` progress bar |
| **API** | `GET api-programs/progress-summary/:programId` |
| **Auth** | ✅ Required |

**Response:**

| Field | Type | Description |
|-------|------|-------------|
| `total` | `int` | Total sessions |
| `completed` | `int` | Completed sessions |
| `percentage` | `int` | Completion % (0-100) |

---

### 3.8 Pricing Tiers (Public)

| Property | Value |
|----------|-------|
| **Screen** | `ProgramDetailScreen` pricing section |
| **API** | `GET api-programs/pricing/:programId` |
| **Auth** | ❌ Public |

**Response:** Array of `PricingTier` objects (see 3.2)

---

## 4. Module 2: Experts

### 4.1 Expert Categories

| Property | Value |
|----------|-------|
| **Screen** | `ExpertsScreen` top filter chips |
| **API** | `GET api-experts/categories` |
| **Auth** | ❌ Public |

**Response Fields per Category:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Category ID — use for filtering |
| `name` | `String` | Category label (e.g. "Doctor", "Nutritionist") |
| `icon` | `String` | Icon identifier |

---

### 4.2 Expert List

| Property | Value |
|----------|-------|
| **Screen** | `ExpertsScreen` list/grid |
| **API** | `GET api-experts/list` |
| **Auth** | ❌ Public |
| **Navigation** | Tap card → `ExpertDetailScreen(expertId)` |

**Query Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `category_id` | `String (UUID)` | ❌ | Filter by category (`"all"` = no filter) |
| `search` | `String` | ❌ | Search by name, specialization |

**Response Fields per Expert:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Expert ID |
| `full_name` | `String` | Display name |
| `avatar_url` | `String` | Profile image URL |
| `bio` | `String` | Bio text |
| `specializations` | `List<String>` | Specialization tags |
| `certifications` | `List<String>` | Certification badges |
| `category_id` | `String (UUID)` | Category reference |
| `category_name` | `String` | Category display name |
| `category_icon` | `String` | Category icon |

---

### 4.3 Expert Detail

| Property | Value |
|----------|-------|
| **Screen** | `ExpertDetailScreen` |
| **API** | `GET api-experts/detail/:expertId` |
| **Auth** | ❌ Public |

**Response:** Same as list fields + enriched availability data

---

### 4.4 Expert Availability

| Property | Value |
|----------|-------|
| **Screen** | `ExpertDetailScreen` → Calendar |
| **API** | `GET api-experts/availability/:expertId` |
| **Auth** | ❌ Public |

**Response Fields per Slot:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Slot ID |
| `day_of_week` | `int` | 0=Sun, 6=Sat (for recurring) |
| `start_time` | `String` | `"09:00"` |
| `end_time` | `String` | `"10:00"` |
| `is_recurring` | `bool` | Weekly recurring |
| `specific_date` | `String` | Specific date (for one-off) |
| `is_blocked` | `bool` | Blocked/unavailable |

---

### 4.5 Book Appointment

| Property | Value |
|----------|-------|
| **Trigger** | Booking bottom sheet → "Confirm" |
| **API** | `POST api-experts/book` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Validation | Description |
|-----------|------|----------|------------|-------------|
| `expert_id` | `String (UUID)` | ✅ | Valid active expert | Expert to book |
| `scheduled_at` | `String (ISO 8601)` | ✅ | Future datetime | Appointment time |
| `duration_minutes` | `int` | ❌ | `15 \| 30 \| 45 \| 60`, default `30` | Duration |
| `notes` | `String` | ❌ | Max 500 chars | User notes |

---

### 4.6 User Appointments

| Property | Value |
|----------|-------|
| **Screen** | `AppointmentsScreen` |
| **API** | `GET api-experts/appointments` |
| **Auth** | ✅ Required |

**Query Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `status` | `String` | ❌ | `"pending"` / `"confirmed"` / `"completed"` / `"cancelled"` |

**Response Fields per Appointment:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Appointment ID |
| `expert_id` | `String (UUID)` | Expert reference |
| `scheduled_at` | `String (ISO)` | Scheduled datetime |
| `duration_minutes` | `int` | Duration |
| `status` | `String` | Current status |
| `meeting_link` | `String` | Video call link (if set) |
| `notes` | `String` | User notes |
| `cancel_reason` | `String` | Reason if cancelled |
| `expert_name` | `String` | Enriched expert name |
| `expert_avatar` | `String` | Enriched expert avatar URL |

---

### 4.7 Cancel Appointment

| Property | Value |
|----------|-------|
| **Trigger** | Swipe / tap "Cancel" on appointment card |
| **API** | `PUT api-experts/appointments/:id/cancel` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `cancel_reason` | `String` | ❌ | Reason for cancellation |

---

### 4.8 Appointment Remarks / Prescriptions

| Property | Value |
|----------|-------|
| **Screen** | `AppointmentRemarksScreen` |
| **API** | `GET api-experts/remarks/:appointmentId` |
| **Auth** | ✅ Required |

**Response Fields:**

| Field | Type | Description |
|-------|------|-------------|
| `remarks` | `String` | Expert's text remarks |
| `sections` | `Object` | Structured sections `{observations: {content, shared}, recommendations: {content, shared}}` |
| `prescriptions` | `List<{name, dosage, shared}>` | Medication list |
| `shared_with_user` | `bool` | Whether user can see this |

---

### 4.9 My Experts (Assigned)

| Property | Value |
|----------|-------|
| **Screen** | `MyExpertsScreen` |
| **API** | `GET api-experts/my-experts` |
| **Auth** | ✅ Required |

**Logic:** Returns experts from paid program enrollments + appointment history (deduplicated)

---

## 5. Module 3: Health Dashboard

> **Auth:** ✅ ALL routes require authentication

### 5.1 Vitals — List

| Property | Value |
|----------|-------|
| **Screen** | `HealthDashboardScreen` → Vitals Tab |
| **API** | `GET api-health/vitals` |
| **Auth** | ✅ Required |

**Query Parameters:**

| Parameter | Type | Required | Default | Description |
|-----------|------|----------|---------|-------------|
| `metric_type` | `String` | ❌ | — | Filter: `weight`, `blood_pressure`, `blood_sugar`, `heart_rate`, `sleep`, `steps`, `spo2` |
| `limit` | `int` | ❌ | `30` | Max records |

**Response Fields per Vital:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Vital record ID |
| `metric_type` | `String` | Type of vital |
| `value` | `num` | Recorded value |
| `unit` | `String` | e.g. `"kg"`, `"mg/dL"`, `"bpm"` |
| `source` | `String` | `"manual"` / `"device"` |
| `recorded_at` | `String (ISO)` | When recorded |

---

### 5.2 Vitals — Add

| Property | Value |
|----------|-------|
| **Trigger** | "Add Vital" FAB → bottom sheet |
| **API** | `POST api-health/vitals` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Validation | Description |
|-----------|------|----------|------------|-------------|
| `metric_type` | `String` | ✅ | One of: `weight`, `blood_pressure`, `blood_sugar`, `heart_rate`, `sleep`, `steps`, `spo2`, `temperature`, `bmi` | Vital type |
| `value` | `num` | ✅ | > 0 | Numeric value |
| `unit` | `String` | ✅ | Non-empty | Measurement unit |
| `source` | `String` | ❌ | Default: `"manual"` | Data source |
| `recorded_at` | `String (ISO)` | ❌ | Default: now | Recording time |

---

### 5.3 Vitals — Delete

| Property | Value |
|----------|-------|
| **API** | `DELETE api-health/vitals/:id` |
| **Auth** | ✅ Required |

---

### 5.4 Documents — List

| Property | Value |
|----------|-------|
| **Screen** | `HealthDashboardScreen` → Documents Tab |
| **API** | `GET api-health/documents` |
| **Auth** | ✅ Required |

**Response Fields per Document:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Document ID |
| `title` | `String` | Document title |
| `file_url` | `String` | Download/view URL |
| `file_type` | `String` | `"pdf"`, `"image"`, `"lab_report"` |
| `is_parsed` | `bool` | Whether AI-parsed |
| `is_encrypted` | `bool` | Encryption status |
| `uploaded_at` | `String (ISO)` | Upload date |

---

### 5.5 Documents — Upload Flow

**Step 1: Get signed upload URL**

| Property | Value |
|----------|-------|
| **API** | `POST api-health/upload-url` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `filename` | `String` | ✅ | File name with extension |
| `bucket` | `String` | ❌ | `"documents"` (default) or `"media"` |

**Response:**

| Field | Type | Description |
|-------|------|-------------|
| `signed_url` | `String` | Pre-signed URL for PUT upload |
| `path` | `String` | Storage path |
| `public_url` | `String` | Public URL after upload (if `media` bucket) |

**Step 2: Upload file to signed URL**
```dart
await http.put(Uri.parse(signedUrl), body: fileBytes, headers: {'Content-Type': mimeType});
```

**Step 3: Save document metadata**

| Property | Value |
|----------|-------|
| **API** | `POST api-health/documents` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `title` | `String` | ❌ | Default: `"Untitled"` |
| `file_url` | `String` | ✅ | URL from Step 1/2 |
| `file_type` | `String` | ❌ | Default: `"pdf"` |

---

### 5.6 Documents — Delete

| Property | Value |
|----------|-------|
| **API** | `DELETE api-health/documents/:id` |
| **Auth** | ✅ Required |

---

### 5.7 Vital Sharing

| Property | Value |
|----------|-------|
| **Screen** | `HealthDashboardScreen` → Sharing Tab |
| **API (List)** | `GET api-health/vital-sharing` |
| **API (Update)** | `PUT api-health/vital-sharing` |
| **Auth** | ✅ Required |

**Update Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `expert_id` | `String (UUID)` | ✅ | Expert to share with |
| `metric_type` | `String` | ✅ | Which vital to share |
| `is_shared` | `bool` | ✅ | `true` = share, `false` = revoke |

**Response (List):**

| Field | Type | Description |
|-------|------|-------------|
| `expert_id` | `String (UUID)` | Expert reference |
| `metric_type` | `String` | Shared vital type |
| `is_shared` | `bool` | Current sharing status |

---

### 5.8 Document Sharing

| Property | Value |
|----------|-------|
| **API (List)** | `GET api-health/document-sharing` |
| **API (Share)** | `POST api-health/document-sharing` |
| **API (Revoke)** | `PUT api-health/document-sharing/:id/revoke` |
| **Auth** | ✅ Required |

**Share Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `document_id` | `String (UUID)` | ✅ | Document to share |
| `expert_id` | `String (UUID)` | ✅ | Expert recipient |

---

### 5.9 Health Comments

| Property | Value |
|----------|-------|
| **Screen** | `HealthDashboardScreen` → Comments Tab |
| **API (List)** | `GET api-health/comments` |
| **API (Add)** | `POST api-health/comments` |
| **Auth** | ✅ Required |

**List Query Params:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `expert_id` | `String (UUID)` | ❌ | Filter by expert |

**Add Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `content` | `String` | ✅ | Comment text |
| `expert_id` | `String (UUID)` | ❌ | Tag specific expert |

**Response includes enriched fields:** `author_name`, `author_avatar`

---

### 5.10 Sharing Audit Log

| Property | Value |
|----------|-------|
| **Screen** | `HealthDashboardScreen` → Sharing History |
| **API** | `GET api-health/sharing-audit` |
| **Auth** | ✅ Required |

**Query Params:** `limit` (default: 50)

**Response Fields:**

| Field | Type | Description |
|-------|------|-------------|
| `action` | `String` | `"vital_shared"`, `"vital_revoked"`, `"document_shared"`, `"document_revoked"` |
| `detail` | `String` | Human-readable description |
| `expert_id` | `String (UUID)` | Expert involved |
| `created_at` | `String (ISO)` | Timestamp |

---

### 5.11 Prescriptions

| Property | Value |
|----------|-------|
| **Screen** | `PrescriptionViewScreen` |
| **API** | `GET api-health/prescriptions/:appointmentId` |
| **Auth** | ✅ Required |

**Response:** Array of appointment remarks (see Section 4.8)

### 5.12 Disease Profile — Fetch Saved

| Property | Value |
|----------|-------|
| **Screen** | `HealthDashboardScreen` → Profile Tab |
| **API** | `GET api-health/disease-profile` |
| **Auth** | ✅ Required |

**Query Parameters:**

| Parameter | Type | Required | Default | Description |
|-----------|------|----------|---------|-------------|
| `time_range` | `String` | ❌ | `30d` | `24h`, `7d`, or `30d` |

**Response:** Single profile object or `null`. Fields: `id`, `summary`, `diagnosed_conditions`, `nutrition_deficiencies`, `risk_factors`, `reports_analyzed`, `time_range`, `created_at`.

**Flutter Implementation:**

```dart
Future<DiseaseProfile?> fetchDiseaseProfile({String timeRange = '30d'}) async {
  final response = await apiService.get('api-health/disease-profile?time_range=$timeRange');
  if (response.data == null) return null;
  return DiseaseProfile.fromJson(response.data);
}
```

---

### 5.13 Disease Profile — Generate

| Property | Value |
|----------|-------|
| **Trigger** | "Generate Profile" button or auto on first visit |
| **API** | `POST api-health/disease-profile/generate` |
| **Auth** | ✅ Required |

**Body:**

| Parameter | Type | Required | Default | Description |
|-----------|------|----------|---------|-------------|
| `time_range` | `String` | ❌ | `30d` | `24h`, `7d`, or `30d` |
| `force` | `bool` | ❌ | `false` | Skip cache |

**Response:** `{ success, cached, summary, diagnosed_conditions, nutrition_deficiencies, risk_factors, reports_analyzed, profile_id }`

> **Note:** After generating, re-fetch via GET to use the database as single source of truth.

---

### 5.14 Food Recommendations

| Property | Value |
|----------|-------|
| **Screen** | `HealthDashboardScreen` → Reports or Profile Tab |
| **API** | `GET api-health/food-recommendations` |
| **Auth** | ✅ Required |

**Query Parameters:**

| Parameter | Type | Required | Default | Description |
|-----------|------|----------|---------|-------------|
| `insight_id` | `String` | ❌ | — | Filter by insight |

**Response Fields:** `id`, `food_name`, `category`, `reason`, `severity`, `emoji`, `image_url`, `insight_id`.

---

### 5.15 Health Insights — List

| Property | Value |
|----------|-------|
| **Screen** | `HealthDashboardScreen` → Reports Tab |
| **API** | `GET api-health/insights` |
| **Auth** | ✅ Required |

**Query Parameters:**

| Parameter | Type | Required | Default | Description |
|-----------|------|----------|---------|-------------|
| `limit` | `int` | ❌ | `20` | Max records |

**Response Fields:** `id`, `summary`, `label`, `report_date`, `other_findings`, `document_id`, `created_at`.

### 5.8 Reanalyze Health (AI Consolidated Analysis)

| Property | Value |
|----------|-------|
| **Trigger** | "Reanalyze" button on Health Dashboard |
| **API** | `POST api-health/reanalyze` |
| **Auth** | ✅ Required |

**Request:** Empty body `{}`

```dart
Future<ReanalysisResult> reanalyzeHealth() async {
  final response = await apiService.post('api-health/reanalyze', data: {});
  return ReanalysisResult.fromJson(response.data);
}

class ReanalysisResult {
  final bool success;
  final String consolidatedSummary;
  final List<String> keyConcerns;
  final List<String> improvements;
  final List<Finding> otherFindings;
  final FoodRecommendations foodRecommendations;
  final String? insightId;
  // ... fromJson constructor
}
```

**UI Flow:**
1. Show loading indicator with "Analyzing your health data..."
2. On success → refresh insights list, food recommendations, and disease profile
3. On 429 → show "Please wait a moment and try again"
4. On 400 → show "Upload lab reports first to run analysis"

---

### 5.9 Parse Lab Report (AI Document Parsing)

| Property | Value |
|----------|-------|
| **Trigger** | After document upload completes |
| **API** | `POST api-health/parse-lab-report` |
| **Auth** | ✅ Required |

```dart
Future<ParseResult> parseLabReport(List<String> documentIds) async {
  final response = await apiService.post('api-health/parse-lab-report', data: {
    'document_ids': documentIds,
  });
  return ParseResult.fromJson(response.data);
}

class ParseResult {
  final bool success;
  final List<HealthInsight> insights;
  final int vitalsExtracted;
  // ... fromJson constructor
}
```

**UI Flow:**
1. User uploads document → `POST api-health/upload-url` → upload file → `POST api-health/documents`
2. Auto-trigger `POST api-health/parse-lab-report` with the new document ID
3. Show parsing progress animation
4. On success → navigate to insight detail or refresh insights list

---

### 5.10 AI Health Chat (Cody — SSE Stream)

| Property | Value |
|----------|-------|
| **Screen** | `HealthChatScreen` (FAB on Health Dashboard) |
| **API** | `POST api-health/chat` (SSE stream) |
| **Auth** | ✅ Required |

```dart
import 'dart:convert';

class HealthChatService {
  final Dio _dio;

  Stream<String> sendMessage(List<Map<String, String>> messages) async* {
    final response = await _dio.post(
      'api-health/chat',
      data: {'messages': messages},
      options: Options(responseType: ResponseType.stream),
    );

    final stream = response.data.stream as Stream<List<int>>;
    String buffer = '';

    await for (final chunk in stream.transform(utf8.decoder)) {
      buffer += chunk;
      final lines = buffer.split('\n');
      buffer = lines.removeLast(); // Keep incomplete line in buffer

      for (final line in lines) {
        if (line.startsWith('data: ') && line.trim() != 'data: [DONE]') {
          try {
            final json = jsonDecode(line.substring(6));
            final content = json['choices']?[0]?['delta']?['content'] ?? '';
            if (content.isNotEmpty) yield content;
          } catch (_) {}
        }
      }
    }
  }
}
```

**UI Implementation:**
```dart
class HealthChatScreen extends StatefulWidget {
  // Full-screen chat with:
  // - Message list (user bubbles right, AI bubbles left with markdown rendering)
  // - Text input with send button
  // - Voice-to-text button (optional)
  // - Camera/upload button for document capture
  // - Typing indicator while streaming
}
```

**Conversation History Management:**
```dart
// Maintain conversation in-memory, persist to chat_history table
List<Map<String, String>> _messages = [];

void _sendMessage(String text) {
  _messages.add({'role': 'user', 'content': text});
  
  String aiResponse = '';
  chatService.sendMessage(_messages).listen(
    (token) {
      aiResponse += token;
      // Update UI with streaming token
    },
    onDone: () {
      _messages.add({'role': 'assistant', 'content': aiResponse});
      // Persist to backend if needed
    },
  );
}
```

**Safety:** AI responses include health disclaimers. Never present AI output as medical diagnosis.

---

## 6. Module 4: Master Hub

### 6.1 Masterclass List (Public)

| Property | Value |
|----------|-------|
| **Screen** | `MasterHubScreen` (Tab 2) |
| **API** | `GET api-masterclass/list` |
| **Auth** | ❌ Public |
| **Navigation** | Tap → `MasterclassDetailScreen(masterclassId)` |

**Response Fields per Masterclass:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Masterclass ID |
| `title` | `String` | Title |
| `description` | `String` | Description |
| `thumbnail_url` | `String` | Thumbnail image URL |
| `is_published` | `bool` | Always `true` in this response |

---

### 6.2 User Access Check

| Property | Value |
|----------|-------|
| **Trigger** | On `MasterHubScreen` load (if logged in) |
| **API** | `GET api-masterclass/access` |
| **Auth** | ✅ Required |

**Response:** Array of masterclass objects the user has access to

**UI Logic:**
- Has access → Show "Continue" / progress ring on card
- No access → Show lock icon, tap shows "Access Required" dialog

---

### 6.3 Masterclass Detail

| Property | Value |
|----------|-------|
| **Screen** | `MasterclassDetailScreen` |
| **API** | `GET api-masterclass/detail/:id` |
| **Auth** | ❌ Public (titles only) |

**Response Fields:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Masterclass ID |
| `title` | `String` | Title |
| `description` | `String` | Full description |
| `thumbnail_url` | `String` | Image URL |
| `modules` | `List<Module>` | Ordered module list (titles only, no content) |

**Module Object (in detail):**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Module ID — pass to player |
| `title` | `String` | Module title |
| `order_index` | `int` | Sort order |
| `is_bonus` | `bool` | Bonus module flag |
| `content` | `null` | Not included in detail (content gated) |

---

### 6.4 Module Player

| Property | Value |
|----------|-------|
| **Screen** | `ModulePlayerScreen` |
| **API** | `GET api-masterclass/module/:moduleId` |
| **Auth** | ✅ Required + access check |

**Response:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Module ID |
| `title` | `String` | Module title |
| `content` | `JSON` | Content blocks array |
| `is_bonus` | `bool` | Bonus flag |
| `order_index` | `int` | Position |

**Content Block Structure (in `content` JSON):**

Each block has a `type` field. Render accordingly:

| Type | Fields | Widget |
|------|--------|--------|
| `text` | `content` (HTML/markdown) | `HtmlWidget` or `MarkdownBody` |
| `video` | `url`, `caption` | `Chewie` video player |
| `image` | `url`, `caption`, `alt` | `CachedNetworkImage` |
| `audio` | `url`, `title` | Audio player widget |
| `quiz` | `question`, `options`, `correct_index` | Custom quiz widget |
| `pdf` | `url`, `title` | PDF viewer / download button |

---

### 6.5 Mark Module Complete

| Property | Value |
|----------|-------|
| **Trigger** | "Mark Complete" button in player |
| **API** | `POST api-masterclass/progress` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `masterclass_id` | `String (UUID)` | ✅ | Parent masterclass |
| `module_id` | `String (UUID)` | ✅ | Module to mark |

---

### 6.6 Unmark Module

| Property | Value |
|----------|-------|
| **API** | `DELETE api-masterclass/progress/module/:moduleId` |
| **Auth** | ✅ Required |

---

### 6.7 Progress Tracking

| Property | Value |
|----------|-------|
| **API (Records)** | `GET api-masterclass/progress/:masterclassId` |
| **API (Summary)** | `GET api-masterclass/progress-summary/:masterclassId` |
| **Auth** | ✅ Required |

**Summary Response:**

| Field | Type | Description |
|-------|------|-------------|
| `total` | `int` | Total modules |
| `completed` | `int` | Completed modules |
| `percentage` | `int` | 0-100 |

---

### 6.8 Certificates

| Property | Value |
|----------|-------|
| **Screen** | `CertificateScreen` |
| **API** | `GET api-masterclass/certificates` |
| **Auth** | ✅ Required |

**Response Fields per Certificate:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Certificate ID |
| `certificate_number` | `String` | Unique certificate number |
| `masterclass_id` | `String (UUID)` | Masterclass reference |
| `issued_at` | `String (ISO)` | Issue date |
| `masterclass_title` | `String` | Enriched masterclass title |
| `masterclass_thumbnail` | `String` | Enriched thumbnail URL |

---

## 7. Shared Services: Profile & Notifications

### 7.1 Profile

| API | Method | Auth | Parameters |
|-----|--------|------|------------|
| `api-users/profile` | `GET` | ✅ | — |
| `api-users/profile` | `PUT` | ✅ | `full_name`, `mobile_no`, `avatar_url` (all optional) |
| `api-users/roles` | `GET` | ✅ | — |

---

### 7.2 Notifications

| API | Method | Auth | Parameters |
|-----|--------|------|------------|
| `api-users/notifications` | `GET` | ✅ | `?unread=true` (optional) |
| `api-users/notifications/:id/read` | `PUT` | ✅ | — |
| `api-users/notifications/read-all` | `PUT` | ✅ | — |

**Notification Response Fields:**

| Field | Type | Description |
|-------|------|-------------|
| `id` | `String (UUID)` | Notification ID |
| `type` | `String` | `"booking"`, `"payment"`, `"milestone"`, `"sharing"` |
| `title` | `String` | Notification title |
| `body` | `String` | Notification body |
| `read` | `bool` | Read status |
| `created_at` | `String (ISO)` | Timestamp |

---

### 7.3 Dashboard Summary

| Property | Value |
|----------|-------|
| **Screen** | `HomeScreen` |
| **API** | `GET api-users/dashboard-summary` |
| **Auth** | ✅ Required |

**Response:**

| Field | Type | Description |
|-------|------|-------------|
| `enrolled_programs` | `List` | Active enrollments with program titles |
| `upcoming_appointments` | `List` | Next appointments with expert names |
| `unread_notifications` | `int` | Unread count (for badge) |
| `total_certificates` | `int` | Certificate count |
| `masterclass_access_count` | `int` | Accessible masterclasses |

---

### 7.4 Reminder Preferences

| API | Method | Auth | Description |
|-----|--------|------|------------|
| `api-users/reminder-preferences` | `GET` | ✅ | Get current preferences |
| `api-users/reminder-preferences` | `PUT` | ✅ | Update preferences |

**Parameters (PUT):**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `daily_reminder_enabled` | `bool` | ❌ | Enable daily reminder |
| `daily_reminder_time` | `String` | ❌ | Time (e.g. `"09:00"`) |
| `inactivity_nudge_enabled` | `bool` | ❌ | Enable inactivity alert |
| `inactivity_nudge_days` | `int` | ❌ | Days before nudge |
| `milestone_reminder_enabled` | `bool` | ❌ | Milestone reminders |
| `deadline_reminder_enabled` | `bool` | ❌ | Deadline reminders |
| `timezone` | `String` | ❌ | e.g. `"Asia/Kolkata"` |

---

### 7.5 Activity Log

| API | Method | Auth | Parameters |
|-----|--------|------|------------|
| `api-users/activity` | `GET` | ✅ | `?limit=50` |

---

### 7.6 Certificates (via Users API)

| API | Method | Auth | Description |
|-----|--------|------|------------|
| `api-users/certificates` | `GET` | ✅ | All certificates with masterclass info |

---

## 8. Platform & Settings

### 8.1 Platform Settings (Public)

| API | Method | Auth | Description |
|-----|--------|------|------------|
| `api-platform/settings` | `GET` | ❌ | Platform config values |

**Query Params:** `?keys=platform_name,landing_hero_title,support_email`

---

### 8.2 Reviews (Public)

| API | Method | Auth | Description |
|-----|--------|------|------------|
| `api-platform/reviews` | `GET` | ❌ | Approved user reviews |

**Query Params:** `?limit=20`

---

### 8.3 Campaigns (Public)

| API | Method | Auth | Description |
|-----|--------|------|------------|
| `api-platform/campaigns/active` | `GET` | ❌ | Active campaigns |
| `api-platform/campaign/:slug` | `GET` | ❌ | Campaign detail by slug |

---

### 8.4 Access Validation

| API | Method | Auth | Description |
|-----|--------|------|------------|
| `api-auth/validate-access/:resource/:resourceId` | `GET` | ✅ | Check access to masterclass/program/expert |

**URL Params:**

| Parameter | Values | Description |
|-----------|--------|-------------|
| `resource` | `masterclass`, `program`, `expert` | Resource type |
| `resourceId` | UUID | Resource ID |

---

## 9. Payment Flow

### 9.1 Create Razorpay Order

| Property | Value |
|----------|-------|
| **Trigger** | User selects pricing tier → "Pay Now" |
| **API** | `POST create-razorpay-order` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `program_id` | `String (UUID)` | ✅ | Program to enroll |
| `pricing_tier_id` | `String (UUID)` | ✅ | Selected tier |
| `discount_code` | `String` | ❌ | Discount code to apply |

**Response:**

| Field | Type | Description |
|-------|------|-------------|
| `order_id` | `String` | Razorpay order ID |
| `amount` | `int` | Amount in paise |
| `currency` | `String` | `"INR"` |
| `key_id` | `String` | Razorpay publishable key |

### 9.2 Verify Payment

| Property | Value |
|----------|-------|
| **Trigger** | After Razorpay SDK success callback |
| **API** | `POST verify-razorpay-payment` |
| **Auth** | ✅ Required |

**Parameters:**

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `razorpay_order_id` | `String` | ✅ | From Razorpay |
| `razorpay_payment_id` | `String` | ✅ | From Razorpay |
| `razorpay_signature` | `String` | ✅ | From Razorpay |
| `program_id` | `String (UUID)` | ✅ | Program reference |
| `discount_code_id` | `String (UUID)` | ❌ | Applied discount |

**Post-Payment Navigation:** Refresh enrollment → `ProgramDetailScreen` with enrolled state

---

## 10. Complete API Checklist

### Auth APIs (7)

| # | Method | Endpoint | Auth | Screen |
|---|--------|----------|------|--------|
| 1 | POST | `api-auth/signup` | ❌ | AuthScreen |
| 2 | POST | `api-auth/login` | ❌ | AuthScreen |
| 3 | POST | `api-auth/refresh` | ❌ | ApiService (auto) |
| 4 | POST | `api-auth/forgot-password` | ❌ | ForgotPasswordScreen |
| 5 | POST | `api-auth/logout` | ✅ | ProfileScreen |
| 6 | GET | `api-auth/session` | ✅ | SplashScreen |
| 7 | PUT | `api-auth/update-password` | ✅ | ResetPasswordScreen |
| 8 | GET | `api-auth/roles` | ✅ | AuthProvider |
| 9 | GET | `api-auth/validate-access/:r/:id` | ✅ | Access gates |

### User APIs (11)

| # | Method | Endpoint | Screen |
|---|--------|----------|--------|
| 1 | GET | `api-users/profile` | ProfileScreen |
| 2 | PUT | `api-users/profile` | ProfileScreen |
| 3 | GET | `api-users/roles` | AuthProvider |
| 4 | GET | `api-users/vitals` | HealthDashboard |
| 5 | POST | `api-users/vitals` | HealthDashboard |
| 6 | GET | `api-users/documents` | HealthDashboard |
| 7 | POST | `api-users/documents` | HealthDashboard |
| 8 | DELETE | `api-users/documents/:id` | HealthDashboard |
| 9 | GET | `api-users/notifications` | NotificationsScreen |
| 10 | PUT | `api-users/notifications/:id/read` | NotificationsScreen |
| 11 | PUT | `api-users/notifications/read-all` | NotificationsScreen |
| 12 | GET | `api-users/activity` | ProfileScreen |
| 13 | GET | `api-users/certificates` | ProfileScreen |
| 14 | GET | `api-users/reminder-preferences` | SettingsScreen |
| 15 | PUT | `api-users/reminder-preferences` | SettingsScreen |
| 16 | GET | `api-users/dashboard-summary` | HomeScreen |

### Health APIs (12)

| # | Method | Endpoint | Screen |
|---|--------|----------|--------|
| 1 | GET | `api-health/vitals` | VitalsTab |
| 2 | POST | `api-health/vitals` | AddVitalSheet |
| 3 | DELETE | `api-health/vitals/:id` | VitalsTab |
| 4 | GET | `api-health/documents` | DocumentsTab |
| 5 | POST | `api-health/documents` | UploadSheet |
| 6 | DELETE | `api-health/documents/:id` | DocumentsTab |
| 7 | POST | `api-health/upload-url` | UploadSheet |
| 8 | GET | `api-health/vital-sharing` | SharingTab |
| 9 | PUT | `api-health/vital-sharing` | SharingTab |
| 10 | GET | `api-health/document-sharing` | SharingTab |
| 11 | POST | `api-health/document-sharing` | SharingTab |
| 12 | PUT | `api-health/document-sharing/:id/revoke` | SharingTab |
| 13 | GET | `api-health/sharing-audit` | SharingHistoryTab |
| 14 | GET | `api-health/comments` | CommentsTab |
| 15 | POST | `api-health/comments` | CommentsTab |
| 16 | GET | `api-health/prescriptions/:id` | PrescriptionView |

### Expert APIs (12)

| # | Method | Endpoint | Auth | Screen |
|---|--------|----------|------|--------|
| 1 | GET | `api-experts/categories` | ❌ | ExpertsScreen |
| 2 | GET | `api-experts/list` | ❌ | ExpertsScreen |
| 3 | GET | `api-experts/detail/:id` | ❌ | ExpertDetailScreen |
| 4 | GET | `api-experts/availability/:id` | ❌ | BookingCalendar |
| 5 | POST | `api-experts/book` | ✅ | BookingSheet |
| 6 | GET | `api-experts/appointments` | ✅ | AppointmentsScreen |
| 7 | PUT | `api-experts/appointments/:id/cancel` | ✅ | AppointmentsScreen |
| 8 | GET | `api-experts/remarks/:id` | ✅ | RemarksScreen |
| 9 | GET | `api-experts/my-experts` | ✅ | MyExpertsScreen |

### Program APIs (11)

| # | Method | Endpoint | Auth | Screen |
|---|--------|----------|------|--------|
| 1 | GET | `api-programs/list` | ❌ | ProgramsListScreen |
| 2 | GET | `api-programs/detail/:id` | ❌ | ProgramDetailScreen |
| 3 | GET | `api-programs/pricing/:id` | ❌ | PricingSection |
| 4 | POST | `api-programs/consultation-request` | ❌ | ConsultationSheet |
| 5 | GET | `api-programs/enrollments` | ✅ | ProgramsListScreen |
| 6 | GET | `api-programs/enrollment/:id` | ✅ | ProgramDetailScreen |
| 7 | GET | `api-programs/sessions/:id` | ✅ | SessionsScreen |
| 8 | GET | `api-programs/my-sessions/:id` | ✅ | SessionsScreen |
| 9 | POST | `api-programs/request-expert` | ✅ | ProgramDetailScreen |
| 10 | POST | `api-programs/request-completion` | ✅ | SessionsScreen |
| 11 | GET | `api-programs/progress-summary/:id` | ✅ | ProgramDetailScreen |

### Masterclass APIs (8)

| # | Method | Endpoint | Auth | Screen |
|---|--------|----------|------|--------|
| 1 | GET | `api-masterclass/list` | ❌ | MasterHubScreen |
| 2 | GET | `api-masterclass/detail/:id` | ❌ | MasterclassDetailScreen |
| 3 | GET | `api-masterclass/access` | ✅ | MasterHubScreen |
| 4 | GET | `api-masterclass/module/:id` | ✅ | ModulePlayerScreen |
| 5 | GET | `api-masterclass/progress/:id` | ✅ | MasterclassDetailScreen |
| 6 | POST | `api-masterclass/progress` | ✅ | ModulePlayerScreen |
| 7 | DELETE | `api-masterclass/progress/module/:id` | ✅ | ModulePlayerScreen |
| 8 | GET | `api-masterclass/certificates` | ✅ | CertificateScreen |
| 9 | GET | `api-masterclass/progress-summary/:id` | ✅ | MasterclassDetailScreen |

### Platform APIs (4)

| # | Method | Endpoint | Auth | Screen |
|---|--------|----------|------|--------|
| 1 | GET | `api-platform/settings` | ❌ | App init |
| 2 | GET | `api-platform/reviews` | ❌ | HomeScreen |
| 3 | GET | `api-platform/campaigns/active` | ❌ | HomeScreen |
| 4 | GET | `api-platform/campaign/:slug` | ❌ | CampaignScreen |

### Payment APIs (2)

| # | Method | Endpoint | Auth | Screen |
|---|--------|----------|------|--------|
| 1 | POST | `create-razorpay-order` | ✅ | PaymentFlow |
| 2 | POST | `verify-razorpay-payment` | ✅ | PaymentFlow |

---

**Total: ~70 endpoints across 7 API modules + 2 payment functions**

---

## 13. Implementation Flow Diagrams

### 13.1 Complete App Lifecycle — End-to-End Flow

```
┌─────────────────────────────────────────────────────────────────────────┐
│                     COMPLETE APP LIFECYCLE                               │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                         │
│  ┌─── APP INSTALL & FIRST LAUNCH ────────────────────────────────────┐ │
│  │                                                                    │ │
│  │  1. main() → SecureStorageService.initialize()                    │ │
│  │     • Write api_base_url, api_anon_key, razorpay_key_id           │ │
│  │     • These persist across app restarts                           │ │
│  │                                                                    │ │
│  │  2. runApp() → AuthProvider wraps MaterialApp                     │ │
│  │     • AuthProvider listens to ApiService.onAuthExpired            │ │
│  │     • GoRouter configured with auth redirect                      │ │
│  │                                                                    │ │
│  │  3. SplashScreen displays while checking auth                     │ │
│  │     • Read access_token from SecureStorage                        │ │
│  │     • If found → GET api-auth/session                             │ │
│  │       ├─ 200 → store profile + roles → MainShell                  │ │
│  │       ├─ 401 → try refresh                                        │ │
│  │       │   ├─ refresh 200 → retry session → MainShell              │ │
│  │       │   └─ refresh fail → clear tokens → AuthScreen             │ │
│  │       └─ network error → show retry / offline mode                │ │
│  │     • If not found → AuthScreen                                   │ │
│  └────────────────────────────────────────────────────────────────────┘ │
│                                                                         │
│  ┌─── USER SESSION ──────────────────────────────────────────────────┐ │
│  │                                                                    │ │
│  │  Login / Signup                                                   │ │
│  │  ┌────────────────────────────────────────────────────────────┐   │ │
│  │  │ POST api-auth/login  OR  POST api-auth/signup              │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ Response: { user, session, roles }                         │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ SecureStorageService.saveAuthSession(                      │   │ │
│  │  │   accessToken, refreshToken, userId, email, roles          │   │ │
│  │  │ )                                                          │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ AuthProvider.state = AuthState.authenticated(user, roles)  │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ GoRouter redirects → MainShell                             │   │ │
│  │  └────────────────────────────────────────────────────────────┘   │ │
│  │                                                                    │ │
│  │  Active Session — All API Calls                                   │ │
│  │  ┌────────────────────────────────────────────────────────────┐   │ │
│  │  │ Screen → Repository → ApiService.get/post/put/delete       │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ ApiService auto-attaches:                                  │   │ │
│  │  │   headers.apikey = SecureStorage.anonKey                   │   │ │
│  │  │   headers.Authorization = Bearer SecureStorage.accessToken │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ Edge Function receives request:                            │   │ │
│  │  │   1. Extracts Authorization header                         │   │ │
│  │  │   2. Creates Supabase client with user's JWT               │   │ │
│  │  │   3. Calls auth.getUser() → validates, gets user_id        │   │ │
│  │  │   4. Runs queries scoped to user_id + RLS enforcement      │   │ │
│  │  │   5. Returns scoped data                                   │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ ApiService returns parsed response to Repository           │   │ │
│  │  │ Repository maps to domain models → Screen updates UI      │   │ │
│  │  └────────────────────────────────────────────────────────────┘   │ │
│  │                                                                    │ │
│  │  Token Refresh (automatic, invisible to user)                     │ │
│  │  ┌────────────────────────────────────────────────────────────┐   │ │
│  │  │ Any API → 401 response                                    │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ ApiService interceptor catches 401                         │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ POST api-auth/refresh { refresh_token }                    │   │ │
│  │  │    ↓                                                       │   │ │
│  │  │ ├─ Success: update tokens in SecureStorage, retry request  │   │ │
│  │  │ └─ Failure: clear tokens, emit onAuthExpired → AuthScreen  │   │ │
│  │  └────────────────────────────────────────────────────────────┘   │ │
│  └────────────────────────────────────────────────────────────────────┘ │
│                                                                         │
│  ┌─── LOGOUT ────────────────────────────────────────────────────────┐ │
│  │                                                                    │ │
│  │  1. POST api-auth/logout (server-side session invalidation)       │ │
│  │  2. SecureStorageService.clearAuth()                               │ │
│  │  3. AuthProvider.state = AuthState.unauthenticated()              │ │
│  │  4. GoRouter redirects → AuthScreen                               │ │
│  └────────────────────────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────────────────────────┘
```

### 13.2 Key Storage Access Pattern — All Modules

```
┌────────────────────────────────────────────────────────────────────────┐
│              HOW EVERY MODULE ACCESSES THE BACKEND                      │
├────────────────────────────────────────────────────────────────────────┤
│                                                                        │
│  Flutter App                         Backend (Edge Functions)          │
│  ──────────                          ─────────────────────────         │
│                                                                        │
│  ┌─────────────┐                                                       │
│  │ Programs    │──┐                                                    │
│  │ Repository  │  │                                                    │
│  ├─────────────┤  │                                                    │
│  │ Experts     │  │                                                    │
│  │ Repository  │  │   ┌──────────────┐    ┌─────────────────────┐     │
│  ├─────────────┤  ├──►│  ApiService   │───►│  Edge Function       │     │
│  │ Health      │  │   │              │    │                     │     │
│  │ Repository  │  │   │ Auto-injects:│    │ Validates JWT:      │     │
│  ├─────────────┤  │   │ • apikey     │    │ • getUser(jwt)      │     │
│  │ Masterclass │  │   │ • Bearer tok │    │ • extracts user_id  │     │
│  │ Repository  │──┘   │              │    │ • scoped queries    │     │
│  ├─────────────┤      │ Auto-handles:│    │                     │     │
│  │ Users       │──────│ • 401 refresh│    │ Uses 2 clients:     │     │
│  │ Repository  │      │ • retries    │    │ • anon (user scope) │     │
│  ├─────────────┤      │ • logout     │    │ • service (admin    │     │
│  │ Payment     │──────│              │    │   ops like roles)   │     │
│  │ Service     │      └──────────────┘    └─────────────────────┘     │
│  └─────────────┘            │                       │                  │
│                              │                       │                  │
│                      ┌───────▼──────┐        ┌───────▼──────┐          │
│                      │SecureStorage │        │  Supabase DB  │          │
│                      │─────────────│        │──────────────│          │
│                      │access_token │        │ profiles     │          │
│                      │refresh_token│        │ user_roles   │          │
│                      │anon_key     │        │ RLS policies │          │
│                      │base_url     │        │ triggers     │          │
│                      └─────────────┘        └──────────────┘          │
└────────────────────────────────────────────────────────────────────────┘
```

### 13.3 File Upload Flow (Health Documents)

```
┌──────────┐     ┌──────────┐     ┌────────────┐     ┌──────────────┐
│  Flutter │     │ api-health│     │  Supabase  │     │   Supabase   │
│  App     │     │  edge fn  │     │  Storage   │     │   Database   │
└────┬─────┘     └────┬──────┘     └─────┬──────┘     └──────┬───────┘
     │                │                   │                   │
     │ 1. POST api-health/upload-url     │                   │
     │    {filename: "report.pdf",       │                   │
     │     bucket: "documents"}          │                   │
     ├───────────────►│                   │                   │
     │                │                   │                   │
     │                │ createSignedUrl() │                   │
     │                ├──────────────────►│                   │
     │                │ signed_url        │                   │
     │                │◄──────────────────┤                   │
     │                │                   │                   │
     │ {signed_url, path, public_url}    │                   │
     │◄───────────────┤                   │                   │
     │                │                   │                   │
     │ 2. PUT signed_url                 │                   │
     │    body: file bytes               │                   │
     │    Content-Type: application/pdf  │                   │
     ├───────────────────────────────────►│                   │
     │ 200 OK                            │                   │
     │◄───────────────────────────────────┤                   │
     │                │                   │                   │
     │ 3. POST api-health/documents      │                   │
     │    {title, file_url, file_type}   │                   │
     ├───────────────►│                   │                   │
     │                │ INSERT user_documents                │
     │                ├──────────────────────────────────────►│
     │                │ row created                          │
     │                │◄──────────────────────────────────────┤
     │ {id, title, file_url, ...}        │                   │
     │◄───────────────┤                   │                   │
     ▼                │                   │                   │
```

### 13.4 Payment Flow (Razorpay Integration)

```
┌──────────┐  ┌──────────────┐  ┌───────────────┐  ┌──────────┐  ┌──────────┐
│  Flutter │  │ create-      │  │ Razorpay      │  │ verify-  │  │ Supabase │
│  App     │  │ razorpay-    │  │ SDK / API     │  │ razorpay-│  │ Database │
│          │  │ order        │  │               │  │ payment  │  │          │
└────┬─────┘  └──────┬───────┘  └──────┬────────┘  └────┬─────┘  └────┬─────┘
     │               │                 │                 │              │
     │ 1. POST create-razorpay-order   │                 │              │
     │ {program_id, pricing_tier_id,   │                 │              │
     │  discount_code?}                │                 │              │
     ├──────────────►│                 │                 │              │
     │               │ Create order    │                 │              │
     │               │ (RAZORPAY_KEY_  │                 │              │
     │               │  SECRET used    │                 │              │
     │               │  server-side)   │                 │              │
     │               ├────────────────►│                 │              │
     │               │ order_id        │                 │              │
     │               │◄────────────────┤                 │              │
     │ {order_id,    │                 │                 │              │
     │  amount, key_id}                │                 │              │
     │◄──────────────┤                 │                 │              │
     │               │                 │                 │              │
     │ 2. Open Razorpay checkout      │                 │              │
     │    (uses key_id from response)  │                 │              │
     ├────────────────────────────────►│                 │              │
     │               │                 │  Payment UI     │              │
     │               │                 │  (user pays)    │              │
     │ payment_id, signature           │                 │              │
     │◄────────────────────────────────┤                 │              │
     │               │                 │                 │              │
     │ 3. POST verify-razorpay-payment │                 │              │
     │ {razorpay_order_id,             │                 │              │
     │  razorpay_payment_id,           │                 │              │
     │  razorpay_signature,            │                 │              │
     │  program_id}                    │                 │              │
     ├─────────────────────────────────────────────────►│              │
     │               │                 │                 │ Verify sig  │
     │               │                 │                 │ (HMAC with  │
     │               │                 │                 │  SECRET)    │
     │               │                 │                 │              │
     │               │                 │                 │ UPDATE      │
     │               │                 │                 │ enrollment  │
     │               │                 │                 │ is_paid=true│
     │               │                 │                 ├─────────────►
     │               │                 │                 │              │
     │ {success: true, enrollment_id}  │                 │              │
     │◄─────────────────────────────────────────────────┤              │
     │               │                 │                 │              │
     │ Navigate → ProgramDetail (enrolled state)        │              │
     ▼               │                 │                 │              │
```

### 13.5 GoRouter Configuration Pattern

```dart
// Recommended GoRouter setup with auth guards
final goRouter = GoRouter(
  initialLocation: '/splash',
  redirect: (context, state) {
    final auth = ref.read(authProvider);
    final isLoggedIn = auth.isAuthenticated;
    final isAuthRoute = state.matchedLocation == '/auth';
    final isSplash = state.matchedLocation == '/splash';
    final isPublic = ['/programs', '/experts', '/privacy', '/terms', '/contact']
        .any((p) => state.matchedLocation.startsWith(p));

    if (isSplash) return null; // Let splash handle its own logic
    if (!isLoggedIn && !isAuthRoute && !isPublic) return '/auth';
    if (isLoggedIn && isAuthRoute) return '/';
    return null;
  },
  routes: [
    GoRoute(path: '/splash', builder: (_, __) => const SplashScreen()),
    GoRoute(path: '/auth', builder: (_, __) => const AuthScreen()),
    ShellRoute(
      builder: (_, __, child) => MainShell(child: child),
      routes: [
        GoRoute(path: '/', builder: (_, __) => const HomeScreen()),
        GoRoute(path: '/programs', builder: (_, __) => const ProgramsListScreen()),
        GoRoute(path: '/programs/:id', builder: (_, state) =>
            ProgramDetailScreen(id: state.pathParameters['id']!)),
        GoRoute(path: '/master-hub', builder: (_, __) => const MasterHubScreen()),
        GoRoute(path: '/health', builder: (_, __) => const HealthDashboardScreen()),
        GoRoute(path: '/profile', builder: (_, __) => const ProfileScreen()),
        GoRoute(path: '/experts', builder: (_, __) => const ExpertsScreen()),
        GoRoute(path: '/experts/:id', builder: (_, state) =>
            ExpertDetailScreen(id: state.pathParameters['id']!)),
        GoRoute(path: '/appointments', builder: (_, __) => const AppointmentsScreen()),
        GoRoute(path: '/notifications', builder: (_, __) => const NotificationsScreen()),
      ],
    ),
    // Legal (public, no shell)
    GoRoute(path: '/privacy', builder: (_, __) => const PrivacyPolicyScreen()),
    GoRoute(path: '/terms', builder: (_, __) => const TermsScreen()),
    GoRoute(path: '/contact', builder: (_, __) => const ContactScreen()),
  ],
);
```

### 13.6 Recommended Flutter Package Dependencies

```yaml
dependencies:
  # HTTP & API
  http: ^1.2.0
  
  # Secure Storage
  flutter_secure_storage: ^9.2.0
  
  # State Management (pick one)
  flutter_riverpod: ^2.5.0    # Recommended
  # OR flutter_bloc: ^8.1.0
  
  # Navigation
  go_router: ^14.0.0
  
  # UI
  cached_network_image: ^3.3.0
  shimmer: ^3.0.0
  
  # Media
  chewie: ^1.8.0              # Video player
  video_player: ^2.9.0
  lottie: ^3.1.0              # Lottie animations
  flutter_svg: ^2.0.0         # SVG rendering
  
  # Payments
  razorpay_flutter: ^1.3.0
  
  # Utilities
  intl: ^0.19.0               # Date formatting
  url_launcher: ^6.2.0
  share_plus: ^9.0.0
  
  # PDF
  flutter_pdfview: ^1.3.0     # View PDFs
  printing: ^5.12.0           # Generate/print PDFs
```

---

**End of Document — Version 2.0.0**
