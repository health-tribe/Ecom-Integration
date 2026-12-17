# Rollback Guide

## 1. Branch & Commit Anchors

- **Pre-consolidation backup artifacts**: `backups/pre_unified_e2e_20261217T042900Z/`
- **Baseline `main` commit before merge**: `5e07423`
- **Hardened Discover Product branch commit**: `27e2a80` (worktree `/Users/nirmalapanchole/health-tribe-discover-product-wt`)
- **Unified integration branch**: `integrate/healthtribe-unified-e2e`

## 2. Roll Back Application Branch to Baseline

To return to the pre-consolidation consolidated baseline without affecting `main`:

```bash
cd /Users/nirmalapanchole/health-tribe-integrations
git checkout main
```

Or revert individual subsystems on `integrate/healthtribe-unified-e2e`:

```bash
git revert -m 1 <merge_commit_sha>
```

## 3. Restore Local QA Backend Data Snapshot

```bash
cp backups/pre_unified_e2e_20261217T042900Z/qa_commerce_state.json.bak \
   Health-Tribe-App-device-qa/qa_server/qa_commerce_state.json
cp backups/pre_unified_e2e_20261217T042900Z/qa_device_uat.db.bak \
   Health-Tribe-App-device-qa/qa_server/qa_device_uat.db
```

## 4. Roll Back PostgreSQL 17 Schema (Disposable QA DB Only)

```bash
psql -d healthtribe_qa_e2e -v ON_ERROR_STOP=1 -f migrations/0001_drop_support_schema_down.sql
```
