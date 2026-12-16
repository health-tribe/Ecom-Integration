# Developer Quick Start (`DEVELOPER_QUICK_START.md`)

## 1. Extract & Verify Source Archive
```bash
unzip -q HealthTribe_Engagement_V0.4.2_Developer_Source.zip -d /tmp/ht_eng_src
unzip -q HealthTribe_Engagement_V0.4.2_Technical_Resources.zip -d /tmp/ht_eng_docs
```

## 2. Integrate Into a Compatible Health Tribe Repository (`148e1ac` or descendant)
```bash
cd /path/to/Health-Tribe-App
git checkout -b feat/engagement-v042-repro

# Step 1: Copy frozen V0.4.2 package (93/93 checksums preserved; never add example/ to root pubspec.yaml)
mkdir -p packages
cp -R /tmp/ht_eng_src/packages/healthtribe_engagement packages/

# Step 2: Check and apply engagement-only patch (excludes concurrent Customer Support edits)
git apply --check /tmp/ht_eng_src/patches/engagement_integration_final.patch
git apply /tmp/ht_eng_src/patches/engagement_integration_final.patch
```
*If `lib/core/services/notification_action_coordinator.dart` has concurrent Customer Support edits causing a patch conflict, run:*
```bash
git apply --exclude=lib/core/services/notification_action_coordinator.dart /tmp/ht_eng_src/patches/engagement_integration_final.patch
```
*and manually merge the 3 Engagement hunks from `/tmp/ht_eng_src/reference_touchpoints/lib/core/services/notification_action_coordinator.dart`.*

## 3. Install Packages & Run All Automated Checks
```bash
flutter pub get
(cd packages/healthtribe_engagement && dart pub get)
(cd packages/healthtribe_engagement/flutter_bridge && flutter pub get)
bash /tmp/ht_eng_src/scripts/run_engagement_verification.sh "$(pwd)"
```

## 4. Keep Production Flag Disabled Until Environment Verification Completes
- Verify `lib/core/services/engagement/engagement_coordinator.dart` keeps `_masterEnabled = false` and `_liveBackendVerified = false`.
- Use `EngagementCoordinator.instance.configureForLocalTesting(...)` strictly for designated QA accounts after `http://192.168.1.15:8000` is online, then call `restoreProductionDefaults()` immediately afterward.
