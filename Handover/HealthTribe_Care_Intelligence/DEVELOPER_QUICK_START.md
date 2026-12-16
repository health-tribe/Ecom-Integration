# Developer Quick Start — V1.2

## Prerequisites
- Flutter `3.44.6` / Dart `3.12.2` (minimum SDK constraint `>=3.9.2 <4.0.0`)
- For Android native builds: Android SDK (`minSdk 26+`)
- For iOS native builds: Xcode + iOS platform SDK + CocoaPods `1.17.0`

## Run Package Checks Locally
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence
flutter pub get
dart format --output=none --set-exit-if-changed lib test integration_test example/lib example/test example/integration_test
flutter analyze
flutter test --reporter expanded
```

## Run Isolated Example & Host Co-Existence Tests
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/example
flutter pub get
flutter analyze
flutter test
../tools/measure_native_sizes.sh .
```

## Run Benchmarks & Dataset Audits
```bash
cd /Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence
./tools/run_benchmarks.sh
./tools/measure_native_sizes.sh
python3 tools/audit_dataset_uniqueness.py
```
