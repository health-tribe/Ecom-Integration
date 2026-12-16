# Dependency Inventory

- **Flutter:** `3.47.6` | **Dart:** `3.13.5` | **Constraint:** `^3.9.2`

## State Management
| Package | Constraint | Notes |
|---|---|---|
| `flutter_riverpod` | `any` | Hybrid Riverpod + ChangeNotifier bridge in lib/core/providers/app_providers.dart |

## Http Networking
| Package | Constraint | Notes |
|---|---|---|
| `dio` | `^5.7.0` | Primary client via DioClient & ApiClient |
| `http` | `any` | Legacy static ApiService & multipart uploads |
| `http_parser` | `any` |  |

## Local Persistence
| Package | Constraint | Notes |
|---|---|---|
| `sqflite` | `^2.4.2` | AppDatabase v4 (health_tribe.db): local_cache, sync_queue, challenge_meal_completions, garden_sessions |
| `hive` | `^2.2.3` |  |
| `hive_flutter` | `^1.1.0` | api_http_cache, health_cache, running_v1, discover_official_challenges_v1, commerce_address_v1 |
| `shared_preferences` | `any` | Flags, reminder prefs, onboarding/step/run challenge local prefs |
| `flutter_secure_storage` | `any` | SecureStore / TokenVault (ht.auth_bundle, ht.onboarding_snapshot_v1.*) |

## Auth Security
| Package | Constraint | Notes |
|---|---|---|
| `local_auth` | `^2.3.0` |  |
| `local_auth_darwin` | `^1.6.1` |  |
| `sign_in_with_apple` | `^6.1.4` |  |
| `jwt_decoder` | `^2.0.1` |  |
| `crypto` | `^3.0.3` |  |
| `smart_auth` | `any` |  |

## Notifications
| Package | Constraint | Notes |
|---|---|---|
| `onesignal_flutter` | `any` | Push notifications via PushNotificationService |
| `flutter_local_notifications` | `^22.3.3` | MealReminderService & ChallengeReminderService |
| `timezone` | `^0.11.2` | TZDateTime scheduling & challenge day mapping |

## Firebase
| Package | Constraint | Notes |
|---|---|---|
| `firebase_core` | `^3.12.1` |  |
| `firebase_analytics` | `^11.4.3` | FirebaseAnalyticsObserver screen tracking only |
| `firebase_crashlytics` | `^4.3.4` |  |

## Health Fitness
| Package | Constraint | Notes |
|---|---|---|
| `health` | `^13.3.1` | Apple HealthKit & Android Health Connect |
| `pedometer` | `^4.2.0` |  |
| `geolocator` | `^14.0.2` |  |
| `geocoding` | `^5.0.0` |  |

## Deep Links Sharing Widgets
| Package | Constraint | Notes |
|---|---|---|
| `app_links` | `>=6.3.0 <7.0.0` |  |
| `share_plus` | `^12.0.2` |  |
| `url_launcher` | `^6.3.2` |  |
| `home_widget` | `^0.10.0` |  |

## Utilities
| Package | Constraint | Notes |
|---|---|---|
| `intl` | `any` |  |
| `uuid` | `^4.5.3` |  |
| `permission_handler` | `any` |  |
| `webview_flutter` | `any` | RazorpayCheckoutPage |
| `upgrader` | `^13.7.0` |  |

Original `pubspec.yaml` and `pubspec.lock` are exported at `source/flutter/pubspec.yaml` and `source/flutter/pubspec.lock` (verified free of private credentials).
