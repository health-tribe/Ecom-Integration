# Health Tribe — Rollback Guide

## 1. Rollback Before Merging into Consolidated Branch

Because all work was isolated in worktree `/Users/nirmalapanchole/health-tribe-discover-product-wt` (`feat/discover-product-journey`), removing the feature without affecting `main` requires zero destructive changes to `main`:

```bash
cd /Users/nirmalapanchole/health-tribe-integrations
git worktree remove /Users/nirmalapanchole/health-tribe-discover-product-wt
git branch -D feat/discover-product-journey
```

Verify the consolidated workspace remains intact against the pre-implementation baseline:
- Archive backup: `backups/pre_discover_product_journey_20261216T183043Z/Health-Tribe-App-integration_20261216T183043Z.tar.gz`
- Uncommitted consolidated diff backup: `backups/pre_discover_product_journey_20261216T183043Z/git_diff_baseline.patch`

---

## 2. Rollback After Applying Patch or Merging Commit `8c9a70c`

### Option A: Revert Merge Commit on Consolidated Branch
```bash
git revert -m 1 <merge-commit-sha>
flutter pub get
flutter test --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://127.0.0.1:8000 test/commerce_flow_test.dart
```

### Option B: Reverse Patch Cleanly
```bash
git apply -R patches/feat_discover_product_journey_from_2e8cf6f.patch
flutter pub get
```

---

## 3. Feature-Level Emergency Disable (Without Reverting Models)

If `DiscoverPage` entry must be hidden temporarily while preserving backend/commerce classes:
- Remove or gate the `Products` entry chip (`ValueKey('filter_chip_products_entry')`) in `lib/features/discover/presentation/screens/discover_page.dart`, and omit `PRODUCT` rows from backend `GET /api/discovery/filters`.
