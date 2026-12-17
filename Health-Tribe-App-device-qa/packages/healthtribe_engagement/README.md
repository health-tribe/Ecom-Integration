# Health Tribe engagement — frozen standalone 0.4.2 package

Pure Dart headless engagement decision core, optional headless Flutter notification/timezone bridge, synthetic discovery fixtures, exported contract registries, and a developer-only Flutter testing harness (`example/` — never integrate into production). Feature disabled by default (`EngagementConfig.enabled == false`). No production UI components; preserves original Flutter and Figma designs completely (any future visible UI change requires explicit approval from Nirmala). No connection to the main repository, AWS, PostgreSQL, or backend.

## Verification commands

From `healthtribe_engagement/`:

```sh
dart pub get
dart format .
dart analyze
dart test --reporter expanded
dart run bin/demo.dart
dart run bin/benchmark.dart
```

From `flutter_bridge/`:

```sh
flutter pub get
flutter analyze
flutter test
```

From `example/`:

```sh
flutter pub get
flutter analyze
flutter test
```

## Documentation (V0.4)

- [Validation Report](docs/VALIDATION_REPORT.md)
- [Performance Report](docs/PERFORMANCE_REPORT.md)
- [Integration Readiness](docs/INTEGRATION_READINESS.md)
- [Native Notification Test Plan](docs/NATIVE_NOTIFICATION_TEST_PLAN.md)
- [Updated Known Limitations](docs/UPDATED_KNOWN_LIMITATIONS.md)
- [Context](docs/CONTEXT.md)
