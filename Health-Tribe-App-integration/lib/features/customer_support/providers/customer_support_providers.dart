import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import '../data/api_care_repository.dart';
import '../data/care_repository.dart';
import '../data/host_care_adapters.dart';
import '../domain/models/care_models.dart';

/// Account-scoped support session identity paired with client epoch counters.
final customerCareScopeProvider = Provider<CareScope?>((ref) {
  final auth = ref.watch(authControllerProvider);
  final userId = switch (auth) {
    Authenticated(:final userId) => userId,
    Refreshing(:final userId) => userId,
    LockedBiometric(:final userId) => userId,
    _ => null,
  };
  final normalized = userId?.trim();
  if (normalized == null || normalized.isEmpty) return null;
  final epoch =
      ref.watch(tokenVaultProvider).sessionEpoch +
      DioClient.instance.sessionEpoch;
  return CareScope(normalized, epoch > 0 ? epoch : 1);
});

bool _isSafeVerifiedContactRef(String refToken) {
  if (refToken.isEmpty || refToken.length > 128) return false;
  // Reject raw phone numbers / client-crafted guesses; accept backend-issued token refs only.
  if (refToken.startsWith('+') || RegExp(r'^\d{7,}$').hasMatch(refToken)) {
    return false;
  }
  return RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{3,127}$').hasMatch(refToken);
}

/// Resolves an authoritative backend-issued verified contact reference (`CARE-01`).
/// Never synthesizes client `cref-*` fallback tokens or transmits raw phone numbers.
/// Fails closed (`null`) when backend verification is absent so UI shows a safe prompt.
final customerCareVerifiedContactProvider = Provider<CareContact?>((ref) {
  final scope = ref.watch(customerCareScopeProvider);
  if (scope == null) return null;
  final authProv = ref.watch(authProvider);
  final profile = authProv.profile ?? const <String, dynamic>{};
  final explicitRef =
      (profile['contact_ref'] ?? profile['verified_contact_ref'])
          ?.toString()
          .trim();
  if (explicitRef == null || !_isSafeVerifiedContactRef(explicitRef)) {
    return null;
  }
  final profileMasked = profile['contact_masked']?.toString().trim();
  final rawPhone = (authProv.phoneNumber ?? profile['phone']?.toString() ?? '')
      .trim();
  final masked = (profileMasked != null && profileMasked.isNotEmpty)
      ? profileMasked
      : (rawPhone.length >= 4
            ? '•••• ${rawPhone.substring(rawPhone.length - 4)}'
            : 'Verified account contact');

  return CareContact(reference: explicitRef, maskedNumber: masked);
});

final customerCareDraftPersistenceProvider = Provider<CareDraftPersistence>(
  (ref) => const HostCareDraftPersistence(),
);

/// Builds an authenticated, session-scoped ApiCareRepository per CareScope.
/// Never falls back to DemoCareRepository on failure.
final customerCareRepositoryProvider = Provider<CareRepository?>((ref) {
  final scope = ref.watch(customerCareScopeProvider);
  if (scope == null) return null;
  final dio = ref.watch(dioProvider);
  final baseTransport = HostCareTransport(dio);
  final scopedTransport = ScopedCareTransport(
    baseTransport,
    scope,
    () => ref.read(customerCareScopeProvider),
  );
  final parsedBase = Uri.tryParse(dio.options.baseUrl);
  final baseUploader = HostCareSignedUploader(
    approvedLocalOrigins: [
      if (Env.isDev &&
          parsedBase != null &&
          parsedBase.scheme == 'http' &&
          Env.isLocalOrPrivateHost(parsedBase.host))
        parsedBase,
    ],
  );
  final scopedUploader = ScopedCareUploader(
    baseUploader,
    scope,
    () => ref.read(customerCareScopeProvider),
  );
  return ApiCareRepository(
    transport: scopedTransport,
    uploader: scopedUploader,
  );
});

/// Exposes a ValueListenable bridge for CustomerCarePage epoch invalidation.
ValueNotifier<CareScope?> createCareScopeNotifier(
  WidgetRef ref, {
  CareScope? initial,
}) {
  final notifier = ValueNotifier<CareScope?>(
    initial ?? ref.read(customerCareScopeProvider),
  );
  ref.listenManual<CareScope?>(customerCareScopeProvider, (prev, next) {
    if (notifier.value != next) {
      notifier.value = next;
    }
  });
  return notifier;
}

TextTheme customerCareDmSansTextTheme() => GoogleFonts.dmSansTextTheme();

/// Customer Care feature coordinator consuming the single shared ML runtime.
/// Session ownership is controlled exclusively by `customerCareScopeProvider`.
final careIntelligenceCoordinatorProvider =
    Provider<CareIntelligenceCoordinator>((ref) {
      final sharedMl = ref.watch(sharedMlServiceProvider);
      final flags = ref.watch(careIntelligenceFeatureFlagsProvider);
      final scope = ref.watch(customerCareScopeProvider);
      final repo = ref.watch(customerCareRepositoryProvider);

      if (scope != null) {
        unawaited(
          sharedMl.setAuthenticatedSession(
            CareSessionScope(
              accountId: scope.accountId,
              sessionEpoch: scope.epoch,
            ),
          ),
        );
      } else {
        unawaited(sharedMl.clearAuthenticatedSession());
      }

      final coordinator = CareIntelligenceCoordinator(
        config: CareIntelligenceConfig(flags: flags),
        sharedMlService: sharedMl,
        contextValidationAdapter: repo == null
            ? null
            : AuthorizedRecordContextValidator(
                fetchCustomerRecords: (intelScope) async {
                  final activeScope = ref.read(customerCareScopeProvider);
                  if (activeScope == null ||
                      activeScope.accountId != intelScope.accountId ||
                      activeScope.epoch != intelScope.sessionEpoch) {
                    return const [];
                  }
                  final items = await repo.contexts();
                  return items
                      .map(
                        (c) => AuthorizedContextRecord(
                          entityType: c.entityType,
                          entityId: c.entityId,
                          accountId: activeScope.accountId,
                          displayLabel: c.display,
                          statusLabel: c.status,
                        ),
                      )
                      .toList(growable: false);
                },
              ),
      );
      ref.onDispose(coordinator.dispose);
      return coordinator;
    });
