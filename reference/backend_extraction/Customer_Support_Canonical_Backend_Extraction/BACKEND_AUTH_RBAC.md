# Health Tribe — Authentication, Identity & RBAC (`BACKEND_AUTH_RBAC.md`)

## 1. Customer Authentication & Identity Resolution
- **Primary FastAPI Dependencies** (`backend/core/auth_deps.py`):
  - `get_authenticated_account_user(authorization, x_user_id) -> str` (`auth_deps.py:41-65`):
    - Rejects `X-User-ID` header spoofing (`# X-User-ID is untrusted caller input`).
    - Requires `Authorization: Bearer <token>`.
    - Checks `is_local_token(token)` -> `validate_local_token(token)` (`services/local_auth.py:115-134`, HS256, `iss="healthtribe-local"`, 24h access TTL).
    - Checks `is_cognito_token(token)` -> `validate_cognito_access_token(token)` (`services/cognito_auth.py:87-133`, RS256 via Cognito JWKS, `token_use=="access"`, `client_id` match, maps `sub` via `public.auth_identities` where `provider='cognito'`).
    - Calls `_resolve_application_user_id(verified_id)` -> `canonical_identity.resolve_many_to_canonical_strict([value])[value]` (`core/canonical_identity.py:486-520`), querying `public.user_identity_links` (`WHERE auth_user_id = ANY(%s::uuid[]) AND is_active = true`). Fails closed with `503` if mapping missing/inactive.
  - `get_current_user(authorization, x_user_id) -> str` (`auth_deps.py:129-134`):
    - Calls `get_authenticated_account_user`, then `_enforce_account_access(verified)` (`auth_deps.py:68-126`) which checks `public.account_lifecycle` (and `account_deletion_requests`). Non-active accounts receive `403` (`ACCOUNT_DELETION_PENDING` or `ACCOUNT_ACCESS_RESTRICTED`).
  - `get_current_user_optional(...) -> Optional[str]` (`auth_deps.py:137-160`).

## 2. Canonical Identifier Types & Relationships
- `user_id` / `canonical_user_id`: `UUID` (stringified UUIDv4 in Python), primary key of `public.profiles(id)` and `auth.users(id)`.
- `customer_id`: No separate `customer_id`; `canonical_user_id` (`profiles.id`) IS the customer identifier across `commerce_orders.user_id`, `user_coin_wallets.user_id`, etc.
- `profile_id`: Same as `canonical_user_id` (`public.profiles.id`).
- `cognito_subject`: `sub` UUID from Cognito JWT, mapped in `public.auth_identities(provider='cognito', provider_user_id=sub, user_id=...)`.
- `user_identity_links`: Maps historical alias `auth_user_id` -> `canonical_user_id` (`core/canonical_identity.py`). `get_linked_user_ids(user_id)` returns all active alias UUIDs.
- **Session Revocation / Epoch**: No JWT `jti`/session-epoch revocation table for local/Cognito access tokens. Account deletion/suspension is enforced dynamically via `_enforce_account_access` on every `get_current_user` call.

## 3. Admin Authentication & Authorization
- **Admin Role Table**: `public.user_roles(id, user_id, role)`
- **Known Role Values**:
  - `user`, `expert`, `admin` (`routers/learnhub_admin.py:2387-2391`)
  - `moderator` (`routers/moderation.py:314-315`)
- **Admin Dependencies**:
  - `require_admin_role(user_id: str = Depends(get_current_user)) -> str` (`routers/admin.py:48-60`): checks `user_roles` for `role = 'admin'`.
  - `_require_moderator(user_id: str = Depends(get_current_user)) -> str` (`routers/moderation.py:308-321`): checks `user_roles` for `role::text IN ('admin', 'moderator')`.
  - `require_sensitive_reveal_permission(admin_id: str = Depends(require_admin_role)) -> str` (`routers/commerce_seller_review.py:38-61`): default-deny env-var allowlist `SELLER_SENSITIVE_REVEAL_ADMIN_IDS`.
  - `require_active_seller_member(user_id: str = Depends(get_current_user)) -> dict` (`routers/commerce_company.py:34-38`): resolves seller membership via `services/commerce_company.py::get_company_context(user_id)` (`public.commerce_seller_members`).

## 4. Mapping Proposed Customer Support Roles
| Proposed Support Role | Canonical Backend Equivalent | Gap / Status |
|---|---|---|
| `CUSTOMER_CARE` | None | **MISSING** — only binary `admin` or `moderator` exists |
| `SUPPORT_SUPERVISOR` | None | **MISSING** |
| `OPERATIONS_ADMIN` | `admin` (`require_admin_role`) | Coarse-grained; grants full admin access |
| `FINANCE_ADMIN` | `admin` (`require_admin_role`) | **MISSING** separate finance scope/maker-checker |
| `TECHNICAL_ADMIN` | `admin` (`require_admin_role`) | **MISSING** separate technical scope |
| `COMPLIANCE_OFFICER` | `admin` + `SELLER_SENSITIVE_REVEAL_ADMIN_IDS` | Partial (only for seller PII reveal) |
| `SUPER_ADMIN` | `admin` (`require_admin_role`) | No distinction between admin and super-admin |
| `PARTNER_ADMIN` | `require_active_seller_member` | Partial (seller portal only, no support RBAC) |
| `PARTNER_AGENT` | None | **MISSING** |
| `INTERNAL_SERVICE` | None | **MISSING** (no M2M / service-to-service auth) |
