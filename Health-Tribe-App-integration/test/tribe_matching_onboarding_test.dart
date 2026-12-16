import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/goals_onboarding_page.dart';
import 'package:health_tribe_app/features/auth/screens/usernamepage.dart';
import 'package:health_tribe_app/splash_screen.dart';

class _MockAuthController extends AuthController {
  final AuthState _initialState;
  _MockAuthController(this._initialState);

  @override
  AuthState build() => _initialState;
}

void main() {
  group('TribeMatch Model & Archetypes', () {
    test('correctly parses backend JSON payload from /onboarding/complete', () {
      final json = {
        'archetype_key': 'yoga_harmonizer',
        'tribe_id': '64a6423b-8db2-40e4-a1d7-864f9fd5df73',
        'tribe_name': 'Yoga Harmonizer',
        'match_percentage': 29.41,
        'match_rank': 1,
        'recommended': true,
      };

      final match = TribeMatch.fromJson(json);

      expect(match.archetypeKey, 'yoga_harmonizer');
      expect(match.tribeId, '64a6423b-8db2-40e4-a1d7-864f9fd5df73');
      expect(match.tribeName, 'Yoga Harmonizer');
      expect(match.matchPercentage, 29.41);
      expect(match.matchRank, 1);
      expect(match.recommended, isTrue);
      expect(match.svgAsset, contains('yogaharmonizer'));
    });

    test('handles numeric int/double flexibility in match_percentage', () {
      final jsonInt = {
        'archetype_key': 'recomp_rebel',
        'tribe_id': '06695c3c-7664-4b94-a706-59a8fcb50c07',
        'tribe_name': 'Recomp Rebel',
        'match_percentage': 20,
        'match_rank': 3,
        'recommended': false,
      };

      final match = TribeMatch.fromJson(jsonInt);
      expect(match.matchPercentage, 20.0);
      expect(match.recommended, isFalse);
    });

    test('sorts list of matches by matchRank ascending', () {
      final list = [
        const TribeMatch(
          archetypeKey: 'recomp_rebel',
          tribeId: 'id-4',
          tribeName: 'Recomp Rebel',
          matchPercentage: 14.71,
          matchRank: 4,
          recommended: false,
        ),
        const TribeMatch(
          archetypeKey: 'yoga_harmonizer',
          tribeId: 'id-1',
          tribeName: 'Yoga Harmonizer',
          matchPercentage: 29.41,
          matchRank: 1,
          recommended: true,
        ),
        const TribeMatch(
          archetypeKey: 'mystic_hybrids',
          tribeId: 'id-2',
          tribeName: 'Mystic Hybrids',
          matchPercentage: 26.47,
          matchRank: 2,
          recommended: false,
        ),
      ];

      final sorted = List<TribeMatch>.from(list)
        ..sort((a, b) => a.matchRank.compareTo(b.matchRank));

      expect(sorted.first.archetypeKey, 'yoga_harmonizer');
      expect(sorted.first.matchRank, 1);
      expect(sorted.first.recommended, isTrue);
      expect(sorted[1].archetypeKey, 'mystic_hybrids');
      expect(sorted[2].archetypeKey, 'recomp_rebel');
    });
  });

  group('TribeJoinException', () {
    test('identifies ALREADY_IN_ANOTHER_HEALTH_TRIBE business conflict', () {
      const ex = TribeJoinException(
        message: 'You can belong to only one Health Tribe at a time.',
        code: 'ALREADY_IN_ANOTHER_HEALTH_TRIBE',
        currentTribeId: '64a6423b-8db2-40e4-a1d7-864f9fd5df73',
        currentTribeName: 'Yoga Harmonizer',
        statusCode: 409,
      );

      expect(ex.isAlreadyInAnotherHealthTribe, isTrue);
      expect(ex.currentTribeName, 'Yoga Harmonizer');
      expect(ex.toString(), 'You can belong to only one Health Tribe at a time.');
    });

    test('handles generic errors without code', () {
      const ex = TribeJoinException(
        message: 'Network timeout',
        statusCode: 504,
      );

      expect(ex.isAlreadyInAnotherHealthTribe, isFalse);
      expect(ex.currentTribeName, isNull);
      expect(ex.toString(), 'Network timeout');
    });
  });

  group('AuthProvider.isGenuineUsername', () {
    test('rejects null, empty, and whitespace strings', () {
      expect(AuthProvider.isGenuineUsername(null), isFalse);
      expect(AuthProvider.isGenuineUsername(''), isFalse);
      expect(AuthProvider.isGenuineUsername('   '), isFalse);
    });

    test('rejects phone numbers in all formats', () {
      expect(AuthProvider.isGenuineUsername('9876543210'), isFalse);
      expect(AuthProvider.isGenuineUsername('+919876543210'), isFalse);
      expect(AuthProvider.isGenuineUsername('+91 98765 43210'), isFalse);
      expect(AuthProvider.isGenuineUsername('09876543210'), isFalse);
      expect(
        AuthProvider.isGenuineUsername('9876543210', phone: '+919876543210'),
        isFalse,
      );
    });

    test('rejects placeholder names and system defaults', () {
      expect(AuthProvider.isGenuineUsername('User'), isFalse);
      expect(AuthProvider.isGenuineUsername('user'), isFalse);
      expect(AuthProvider.isGenuineUsername('New User'), isFalse);
      expect(AuthProvider.isGenuineUsername('new_user'), isFalse);
      expect(AuthProvider.isGenuineUsername('Anonymous'), isFalse);
      expect(AuthProvider.isGenuineUsername('guest'), isFalse);
      expect(AuthProvider.isGenuineUsername('username'), isFalse);
      expect(AuthProvider.isGenuineUsername('default'), isFalse);
      // Profile labels and generic slot names
      expect(AuthProvider.isGenuineUsername('Profile'), isFalse);
      expect(AuthProvider.isGenuineUsername('profile'), isFalse);
      expect(AuthProvider.isGenuineUsername('Profile 1'), isFalse);
      expect(AuthProvider.isGenuineUsername('profile_1'), isFalse);
      expect(AuthProvider.isGenuineUsername('profile-2'), isFalse);
      expect(AuthProvider.isGenuineUsername('User 123'), isFalse);
    });

    test('rejects raw email addresses and UUIDs', () {
      expect(AuthProvider.isGenuineUsername('john@example.com'), isFalse);
      expect(
        AuthProvider.isGenuineUsername('64a6423b-8db2-40e4-a1d7-864f9fd5df73'),
        isFalse,
      );
      expect(
        AuthProvider.isGenuineUsername('user_123', userId: 'user_123'),
        isFalse,
      );
    });

    test('accepts genuine human usernames', () {
      expect(AuthProvider.isGenuineUsername('Nirmal'), isTrue);
      expect(AuthProvider.isGenuineUsername('John Doe'), isTrue);
      expect(AuthProvider.isGenuineUsername('FitnessPro_99'), isTrue);
      expect(AuthProvider.isGenuineUsername('Sarah'), isTrue);
    });
  });

  group('OTP Payload Username & Resolution Gating', () {
    final store = <String, String>{};

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      store.clear();
      const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (methodCall) async {
        final args = methodCall.arguments is Map ? methodCall.arguments as Map : const {};
        final key = args['key']?.toString();
        if (methodCall.method == 'read') {
          return key != null ? store[key] : null;
        } else if (methodCall.method == 'write') {
          if (key != null) store[key] = args['value']?.toString() ?? '';
          return null;
        } else if (methodCall.method == 'delete') {
          if (key != null) store.remove(key);
          return null;
        } else if (methodCall.method == 'deleteAll') {
          store.clear();
          return null;
        } else if (methodCall.method == 'containsKey') {
          return key != null && store.containsKey(key);
        }
        return null;
      });
    });

    test('OTP payload with name: "Profile" and full_name: null resolves hasProfileName as false and isProfileResolved as true', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final auth = AuthProvider();
      await auth.completeOtpLoginForTesting(
        ApiResponse(
          success: true,
          data: {
            'access_token': 'test_token',
            'user_id': 'user-uuid-1',
            'profile': {'id': 'user-uuid-1', 'mobile_no': '9876543210'},
            'profile_options': [
              {
                'id': 'user-uuid-1',
                'full_name': null,
                'name': 'Profile',
                'mobile_no': '9876543210',
              }
            ],
            'requires_profile_selection': false,
          },
        ),
      );

      expect(auth.hasProfileName, isFalse);
      expect(auth.profileName, isEmpty);
      expect(auth.isProfileResolved, isTrue);
      expect(auth.profileResolutionState, ProfileResolutionState.resolved);
    });

    test('OTP payload with genuine full_name resolves hasProfileName as true and isProfileResolved as true', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final auth = AuthProvider();
      await auth.completeOtpLoginForTesting(
        ApiResponse(
          success: true,
          data: {
            'access_token': 'test_token',
            'user_id': 'user-uuid-2',
            'profile': {'id': 'user-uuid-2', 'mobile_no': '9876543210'},
            'profile_options': [
              {
                'id': 'user-uuid-2',
                'full_name': 'Nirmal Kumar',
                'name': 'Profile',
                'mobile_no': '9876543210',
              }
            ],
            'requires_profile_selection': false,
          },
        ),
      );

      expect(auth.hasProfileName, isTrue);
      expect(auth.profileName, 'Nirmal Kumar');
      expect(auth.isProfileResolved, isTrue);
      expect(auth.profileResolutionState, ProfileResolutionState.resolved);
    });

    test('Switching accounts resets username state and profileResolutionState', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final auth = AuthProvider();
      await auth.completeOtpLoginForTesting(
        ApiResponse(
          success: true,
          data: {
            'access_token': 'test_token',
            'user_id': 'user-uuid-3',
            'profile': {'id': 'user-uuid-3', 'mobile_no': '9876543210'},
            'profile_options': [
              {
                'id': 'user-uuid-3',
                'full_name': 'Existing User',
                'name': 'Profile',
              }
            ],
            'requires_profile_selection': false,
          },
        ),
      );

      expect(auth.hasProfileName, isTrue);
      expect(auth.profileName, 'Existing User');

      // Logout User A
      await auth.logout();
      expect(auth.hasProfileName, isFalse);
      expect(auth.profileName, isEmpty);
      expect(auth.profileResolutionState, ProfileResolutionState.unresolved);

      // Login User B with null full_name
      await auth.completeOtpLoginForTesting(
        ApiResponse(
          success: true,
          data: {
            'access_token': 'test_token_b',
            'user_id': 'user-uuid-4',
            'profile': {'id': 'user-uuid-4', 'mobile_no': '9876543211'},
            'profile_options': [
              {
                'id': 'user-uuid-4',
                'full_name': null,
                'name': 'Profile',
              }
            ],
            'requires_profile_selection': false,
          },
        ),
      );

      expect(auth.hasProfileName, isFalse);
      expect(auth.profileName, isEmpty);
      expect(auth.isProfileResolved, isTrue);
    });

    testWidgets('AuthSwitchGate renders UsernamePage immediately without showing GoalsOnboardingPage when username is missing', (tester) async {
      final auth = AuthProvider();
      await auth.completeOtpLoginForTesting(
        ApiResponse(
          success: true,
          data: {
            'access_token': 'test_token',
            'user_id': 'user-uuid-gate-1',
            'profile': {'id': 'user-uuid-gate-1', 'mobile_no': '9876543210'},
            'profile_options': [
              {
                'id': 'user-uuid-gate-1',
                'full_name': null,
                'name': 'Profile',
                'mobile_no': '9876543210',
              }
            ],
            'requires_profile_selection': false,
          },
        ),
      );

      final container = ProviderContainer(
        overrides: [
          splashCompletedProvider.overrideWith((ref) => true),
          authControllerProvider.overrideWith(
            () => _MockAuthController(
              Authenticated(
                userId: 'user-uuid-gate-1',
                expiresAt: DateTime.now().add(const Duration(hours: 1)),
              ),
            ),
          ),
          authProvider.overrideWith((ref) => auth),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: AuthSwitchGate(),
          ),
        ),
      );

      expect(find.byType(UsernamePage), findsOneWidget);
      expect(find.byType(GoalsOnboardingPage), findsNothing);
    });

    testWidgets('AuthSwitchGate renders circular progress or content without sticking on SplashScreen when splashCompleted is true', (tester) async {
      final auth = AuthProvider();
      await auth.completeOtpLoginForTesting(
        ApiResponse(
          success: true,
          data: {
            'access_token': 'test_token',
            'user_id': 'user-uuid-gate-2',
            'profile': {'id': 'user-uuid-gate-2', 'mobile_no': '9876543210', 'full_name': 'Test User'},
            'profile_options': [
              {
                'id': 'user-uuid-gate-2',
                'full_name': 'Test User',
                'name': 'Profile',
                'mobile_no': '9876543210',
              }
            ],
            'requires_profile_selection': false,
          },
        ),
      );

      final container = ProviderContainer(
        overrides: [
          splashCompletedProvider.overrideWith((ref) => true),
          authControllerProvider.overrideWith(
            () => _MockAuthController(
              Authenticated(
                userId: 'user-uuid-gate-2',
                expiresAt: DateTime.now().add(const Duration(hours: 1)),
              ),
            ),
          ),
          authProvider.overrideWith((ref) => auth),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: AuthSwitchGate(),
          ),
        ),
      );

      // Verify that SplashScreen is NOT rendered when splashCompleted is true and session is authenticated
      expect(find.byType(SplashScreen), findsNothing);
    });
  });
}
