# Portable Integration Patches & Rollback Guide

**Baseline Commit:** `fb6fbc5d93ed362bdc1921b00b625351bf94bda2` (`integrate/healthtribe-unified-e2e`)  
**Safe State Checkpoint:** `backups/pre_combined_host_admin_20261217/`

---

## 1. Portable Patches Generated

| Patch File | Scope | Size | Target Package / Directory |
|---|---|---|---|
| `patches/flutter_host_customer_care_integration.patch` | All 17 Flutter contextual entry points, attribution models/repo forwarding, LAN `HostCareSignedUploader` fix, host integration tests | Verified reversible (`git apply --check -R`) | `Health-Tribe-App-integration/` |
| `patches/web_admin_host_integration.patch` | `SupportAdminHostAdapter.refreshAccessToken`, `SupportAdminClient` single `401` retry before `onUnauthorized`, unit test coverage | Verified reversible (`git apply --check -R`) | `web_admin_customer_support/` |
| `patches/qa_server_reference_attribution.patch` | Local QA reference wiring for `WALLET`, pending/failed `PAYMENT`, and QA `CHALLENGE` IDs (`local QA only`) | Verified reversible (`git apply --check -R`) | `Health-Tribe-App-device-qa/qa_server/commerce_qa.py` |

Also note existing production backend/wallet patches in `canonical_integration_kit/patches/`:
- `wallet_service_default_1000_silver_per_gold.patch`
- `flutter_ucge_default_1000_silver_per_gold.patch`

---

## 2. Applying Portable Patches to Another Clean Checkout

From repository root (`fb6fbc5d93ed362bdc1921b00b625351bf94bda2`):

```bash
git apply --check patches/flutter_host_customer_care_integration.patch
git apply patches/flutter_host_customer_care_integration.patch

git apply --check patches/web_admin_host_integration.patch
git apply patches/web_admin_host_integration.patch

# Optional — local QA server only, never canonical backend:
git apply --check patches/qa_server_reference_attribution.patch
git apply patches/qa_server_reference_attribution.patch
```

For mounting `@healthtribe/customer-support-web-admin` into the separate canonical Web Admin portal repo, follow Sections 3–4 of `WEB_ADMIN_HOST_INTEGRATION_REPORT.md` (which also lists the exact dependencies: `react ^18.3.1`, `react-dom ^18.3.1`, `lucide-react ^0.468.0`).

---

## 3. Safe Rollback Instructions

To cleanly revert any individual patch without touching unrelated work or interactive QA databases:

```bash
# Revert Flutter host entry-point & uploader changes
git apply --reverse patches/flutter_host_customer_care_integration.patch

# Revert Web Admin host adapter refresh changes
git apply --reverse patches/web_admin_host_integration.patch

# Revert local QA reference attribution changes
git apply --reverse patches/qa_server_reference_attribution.patch
```

If restoring interactive QA state files is ever needed, unmodified pre-session backups and SHA-256 manifests live at:
`backups/pre_combined_host_admin_20261217/`
(`qa_commerce_state.json.bak`, `qa_health_state.json.bak`, `qa_device_uat.db.bak`, `qa_forme_demo.json.bak`, `interactive_qa_sha256.txt`).
