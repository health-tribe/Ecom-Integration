# Health Tribe — Rollback Guide

## 1. Rollback Before Merging into Consolidated Branch

All Discover Product implementation and hardening commits (`8c9a70c`, `27e2a80`) live strictly inside the isolated Git worktree `/Users/nirmalapanchole/health-tribe-discover-product-wt` (`feat/discover-product-journey`), leaving `/Users/nirmalapanchole/health-tribe-integrations` (`main` @ `2e8cf6f`) untouched.

To discard the feature branch cleanly before merge:
```bash
cd /Users/nirmalapanchole/health-tribe-integrations
git worktree remove --force /Users/nirmalapanchole/health-tribe-discover-product-wt
git branch -D feat/discover-product-journey
```

Archived backups:
- Pre-implementation snapshot: `backups/pre_discover_product_journey_20261216T183043Z/`
- Pre-hardening + previous handover snapshot: `backups/pre_hardening_20261217T034648Z/`

---

## 2. Rollback After Applying Patch or Merging Commit `27e2a80`

### Option A: Revert Merge Commit on Consolidated Branch
```bash
git revert -m 1 <merge-commit-sha>
flutter pub get
flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8765 test/commerce_flow_test.dart
```

### Option B: Reverse Patch Cleanly
```bash
git apply -R patches/feat_discover_product_journey_from_2e8cf6f.patch
flutter pub get
```

---

## 3. Production Remote Kill-Switch (No App Binary Rollback Required)

Because Discover Product visibility is backend-controlled in production:
1. Omit `content_type: "PRODUCT"` from `GET /api/discovery/filters`, AND
2. Set `discover_products_enabled: false` in `GET /api/config/features`.

This immediately hides the `Products` tab in `DiscoverPage` across live clients without modifying app code or disrupting other tabs.
