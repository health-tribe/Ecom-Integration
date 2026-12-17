# ROLLBACK & RECOVERY GUIDE

**Applies to:**
1. `/Users/nirmalapanchole/health-tribe-admin-host` (`learn-hub` -> branch `integrate/customer-support-admin-host`)
2. `/Users/nirmalapanchole/health-tribe-integrations` (`integrate/healthtribe-unified-e2e` / `main`)

*(No canonical backend migrations, AWS resources, or remote GitHub branches were modified, so zero cloud or DB rollback is required.)*

---

## 1. Rollback Actual Web Admin Host (`~/health-tribe-admin-host`)

To restore `learn-hub` back to the exact upstream `local_testing` commit (`3b9c131657c2fef2a3551d7cdbd9218131a3eaa9`):

```bash
cd /Users/nirmalapanchole/health-tribe-admin-host
git status
git checkout local_testing
# Optional if you want to remove the vendored package directory & lockfile sync:
rm -rf packages/customer-support-web-admin
git branch -D integrate/customer-support-admin-host   # only if discarding the integration branch completely
npm ci
```

To selectively revert only the `/support-admin/*` commit while staying on `integrate/customer-support-admin-host`:

```bash
cd /Users/nirmalapanchole/health-tribe-admin-host
git revert --no-commit HEAD
git status
```

Portable patches (`patches/actual_admin_host_integration.patch` and `patches/actual_admin_host_pkg_lock.patch`) can also be reversed individually with `git apply -R`.

---

## 2. Rollback Mac Integration Workspace (`~/health-tribe-integrations`)

Two rollback targets exist:
- **Step back to combined checkpoint `41979a3400d6240617e51aa57baec8e1b9285d67`:** preserves the initial 17-entrypoint wiring while reverting the Section 3–7 final consolidation edits.
- **Step back to baseline `fb6fbc5d93ed362bdc1921b00b625351bf94bda2`:** reverts all combined Phase 1–2 host integration commits.

```bash
cd /Users/nirmalapanchole/health-tribe-integrations

# Option A: Inspect diff back to combined checkpoint or baseline
git diff fb6fbc5d93ed362bdc1921b00b625351bf94bda2..HEAD --stat

# Option B: Create a clean revert commit back to checkpoint or baseline without losing history
git revert --no-commit 41979a3400d6240617e51aa57baec8e1b9285d67..HEAD   # revert only final consolidation
# OR
git revert --no-commit fb6fbc5d93ed362bdc1921b00b625351bf94bda2..HEAD   # revert all combined host changes
```

### Interactive QA Safety Recovery
Pre-edit interactive QA snapshots and baseline checksums are preserved inside:
`backups/pre_combined_host_admin_20261217/`
Verify interactive QA files remain untouched at any time with:
```bash
shasum -a 256 -c backups/pre_combined_host_admin_20261217/interactive_qa_sha256.txt
```
