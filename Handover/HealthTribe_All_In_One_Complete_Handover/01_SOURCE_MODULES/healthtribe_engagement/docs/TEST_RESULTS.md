# Validation & Test Results — V0.4.2

- **Dart SDK:** `3.12.2` (stable) on `macos_arm64`
- **Flutter SDK:** `3.44.6` (stable)

## Executed Suites (85/85 Passed)

| Package | Command | Passed |
|---|---|---:|
| Core (`healthtribe_engagement`) | `dart test` | `80/80` |
| — `test/engagement_test.dart` | `dart test test/engagement_test.dart` | `23/23` |
| — `test/contract_upgrade_test.dart` | `dart test test/contract_upgrade_test.dart` | `23/23` |
| — `test/notification_hardening_test.dart` | `dart test test/notification_hardening_test.dart` | `12/12` |
| — `test/commerce_recovery_test.dart` | `dart test test/commerce_recovery_test.dart` | `6/6` |
| — `test/comeback_fatigue_analytics_test.dart` | `dart test test/comeback_fatigue_analytics_test.dart` | `6/6` |
| — `test/review_corrections_v041_test.dart` | `dart test test/review_corrections_v041_test.dart` | `7/7` |
| — `test/final_review_v042_test.dart` | `dart test test/final_review_v042_test.dart` | `3/3` |
| Flutter Bridge (`healthtribe_engagement_flutter`) | `cd flutter_bridge && flutter test` | `4/4` |
| Example Harness (`engagement_test_app`) | `cd example && flutter test` | `1/1` |

## Static Analysis & Formatter

- `dart format .` → `0` remaining formatting diffs across 42 Dart files.
- `dart analyze` → `No issues found!`
- `cd flutter_bridge && flutter analyze` → `No issues found!`
- `cd example && flutter analyze` → `No issues found!`

## Unexecuted Tests (Outstanding Integration Requirements)

- Physical Android/iOS native notification delivery & cold-start OS tap intent dispatch (`flutter devices` listed only `macOS` and `Chrome`; no Android SDK/AVD or iOS Simulator available).
- Live authenticated backend contract verification against the 8 `HealthTribeReadApi` endpoints.
