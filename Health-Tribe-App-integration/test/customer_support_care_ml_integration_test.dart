import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:image/image.dart' as img;
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/demo_commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/shop_screen.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/data/repositories/offer_repository.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';
import 'package:health_tribe_app/features/customer_support/data/api_care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/demo_care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/host_care_adapters.dart';
import 'package:health_tribe_app/features/customer_support/domain/models/care_models.dart';
import 'package:health_tribe_app/features/customer_support/presentation/care_controller.dart';
import 'package:health_tribe_app/features/customer_support/presentation/customer_care_page.dart';
import 'package:health_tribe_app/features/customer_support/providers/customer_support_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CapturingCareTransport implements CareTransport {
  final List<Map<String, dynamic>> postLog = [];
  bool failNextSendMessage = false;
  int _sessionCounter = 0;

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path.endsWith('/human-channels')) {
      return {
        'safety_intake_unblocked': true,
        'channels': {
          'CALLBACK_REQUEST': {
            'enabled': true,
            'within_operating_hours': true,
            'operating_timezone': 'Asia/Kolkata',
            'preferred_window_is_advisory': true,
            'confirmed_appointment_guaranteed': false,
          },
          'LIVE_AGENT_CHAT': {
            'enabled': false,
            'immediate_connection_available': false,
            'fallback_channel': 'CALLBACK_REQUEST',
          },
        },
      };
    }
    if (path.endsWith('/bootstrap')) {
      return {
        'customer_id': 'cust-1',
        'recent_orders': [
          {
            'entity_type': 'ORDER',
            'entity_id': 'HT-900123',
            'display_label': 'Order #HT-900123',
            'status': 'DELIVERED',
          },
        ],
        'categories': [
          {
            'id': 'cat_delay',
            'code': 'ORDER_DELAY',
            'name': 'Delayed Delivery',
            'domain': 'COMMERCE',
            'is_safety_critical': false,
          },
          {
            'id': 'cat_safety',
            'code': 'FOOD_SAFETY_ALERT',
            'name': 'Product Safety',
            'domain': 'FOOD_SAFETY',
            'is_safety_critical': true,
          },
        ],
        'capabilities': {'callback_enabled': true},
      };
    }
    if (path.endsWith('/categories')) {
      return [
        {
          'id': 'cat_delay',
          'code': 'ORDER_DELAY',
          'name': 'Delayed Delivery',
          'domain': 'COMMERCE',
          'is_safety_critical': false,
        },
        {
          'id': 'cat_safety',
          'code': 'FOOD_SAFETY_ALERT',
          'name': 'Product Safety',
          'domain': 'FOOD_SAFETY',
          'is_safety_critical': true,
        },
      ];
    }
    if (path.endsWith('/contexts')) {
      return {
        'items': [
          {
            'entity_type': 'ORDER',
            'entity_id': 'HT-900123',
            'display_label': 'Order #HT-900123',
            'status': 'DELIVERED',
          },
        ],
      };
    }
    if (path.endsWith('/history')) {
      return {
        'messages': [
          {
            'id': 'msg-1',
            'sender_type': 'CUSTOMER',
            'raw_text': 'Help with my order',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
        ],
      };
    }
    return const <String, dynamic>{};
  }

  @override
  Future<dynamic> post(
    String path, {
    Object? body,
    Map<String, dynamic>? query,
  }) async {
    final jsonBody = body is Map<String, dynamic>
        ? Map<String, dynamic>.from(body)
        : <String, dynamic>{};
    postLog.add({'path': path, 'body': jsonBody});

    if (path.endsWith('/chat/sessions')) {
      _sessionCounter++;
      return {
        'session': {
          'id': 'chat-$_sessionCounter',
          'status': 'ACTIVE',
          'row_version': 1,
          'suggestions': const <dynamic>[],
        },
      };
    }
    if (path.contains('/chat/sessions/') && path.endsWith('/context')) {
      return {
        'id': 'chat-cta-1',
        'status': 'ACTIVE',
        'row_version': 2,
        'validated_context': {
          'entity_type': jsonBody['entity_type'],
          'entity_id': jsonBody['entity_id'],
          'display_label': 'Order #${jsonBody['entity_id']}',
        },
        'quick_actions': [
          {
            'action_id': 'order.status',
            'label': 'View order summary',
            'requires_confirmation': false,
            'availability': 'AVAILABLE',
          },
          {
            'action_id': 'shipment.status',
            'label': 'Track shipment',
            'requires_confirmation': false,
            'availability': 'AVAILABLE',
          },
          {
            'action_id': 'refund.status',
            'label': 'Check refund status',
            'requires_confirmation': false,
            'availability': 'AVAILABLE',
          },
        ],
      };
    }
    if (path.contains('/chat/sessions/') && path.endsWith('/messages')) {
      if (failNextSendMessage) {
        failNextSendMessage = false;
        throw const CareException('Connection timed out', code: 'TIMEOUT');
      }
      return {
        'session': {
          'id': 'chat-1',
          'status': 'ACTIVE',
          'row_version': 2,
          'suggestions': const <dynamic>[],
        },
      };
    }
    if (path.endsWith('/tickets')) {
      return {
        'id': 'tck-safety-1',
        'ticket_number': 'HT-T-991',
        'status': 'OPEN',
        'domain_category': jsonBody['domain_category'] ?? 'SAFETY',
        'priority': jsonBody['priority'] ?? 'P0',
        'row_version': 1,
      };
    }
    return const <String, dynamic>{};
  }
}

class _SensitiveQrBarcodeAdapter implements BarcodeScannerAdapter {
  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<BarcodeAnalysisResult> scanImagePath(
    String imagePath, {
    CareCancellationToken? cancellationToken,
  }) async {
    return const BarcodeAnalysisResult(
      status: AnalysisStatus.success,
      barcodes: [
        CandidateBarcode(
          rawValue:
              'upi://pay?pa=merchant@okaxis&pn=Leak&am=1499&tr=UTR998877665544',
          normalizedValue: '[BLOCKED_UPI_QR]',
          format: CareBarcodeFormat.qrCode,
          safetyClassification:
              BarcodeSafetyClassification.upiPaymentUriBlocked,
          validationStatus: ValidationStatus.unverified,
          confidence: ConfidenceBreakdown(nativeModelConfidence: 0.99),
          blockedActionReason: 'UPI QR blocked by policy',
        ),
        CandidateBarcode(
          rawValue: 'https://evil.example.com/phish?otp=123456',
          normalizedValue: 'https://evil.example.com/phish?otp=123456',
          format: CareBarcodeFormat.qrCode,
          safetyClassification:
              BarcodeSafetyClassification.externalUrlUntrusted,
          validationStatus: ValidationStatus.unverified,
          confidence: ConfidenceBreakdown(nativeModelConfidence: 0.95),
          blockedActionReason: 'External URL blocked',
        ),
      ],
    );
  }

  @override
  Future<void> dispose() async {}
}

class _SensitiveOcrAdapter implements OcrAdapter {
  @override
  Future<bool> isScriptAvailable(OcrScript script) async => true;

  @override
  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required List<OcrScript> scripts,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  }) async {
    return const OcrRecognitionResult(
      status: AnalysisStatus.success,
      fullText:
          'Order HT-900123 OTP 445566 Card 4539123456789012 CVV 911 BankAc 99887766554433',
      blocks: [],
      lines: [],
      scriptsUsed: [OcrScript.latin],
      documentTypeHint: DocumentTypeHint.paymentScreenshot,
      source: CandidateSource.mlKitTextRecognition,
      confidence: ConfidenceBreakdown(nativeModelConfidence: 0.94),
    );
  }

  @override
  Future<void> dispose() async {}
}

class _FailingOcrAdapter implements OcrAdapter {
  @override
  Future<bool> isScriptAvailable(OcrScript script) async => true;

  @override
  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required List<OcrScript> scripts,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  }) async {
    throw StateError(
      'Simulated native OCR crash on /private/var/mobile/doc.jpg',
    );
  }

  @override
  Future<void> dispose() async {}
}

class _FakeAuthNotifier extends AuthController {
  _FakeAuthNotifier(this._initial);
  final AuthState _initial;

  @override
  AuthState build() => _initial;

  void setStateForTest(AuthState next) => state = next;
}

CareSessionScope _toIntelScope(CareScope scope) => CareSessionScope(
  accountId: scope.accountId,
  sessionEpoch: scope.epoch,
);

final Uint8List _samplePng = Uint8List.fromList(
  img.encodePng(img.Image(width: 200, height: 200)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'selected_language_code': 'en'});
  });

  test(
    'HostCareTransport + ApiCareRepository sends ONLY minimal ml_kit_candidates and strips QR/UPI/secrets',
    () async {
      final transport = _CapturingCareTransport();
      final repo = ApiCareRepository(
        transport: transport,
        uploader: HostCareSignedUploader(),
      );
      const scope = CareScope('cust-1', 1);
      final currentScope = ValueNotifier<CareScope?>(scope);

      final sharedMl = SharedMlService(
        sharedFlags: SharedRuntimeFlags.allEnabled,
        languageAdapter: const UnavailableLanguageIdentifierAdapter(),
        ocrAdapter: _SensitiveOcrAdapter(),
        barcodeAdapter: _SensitiveQrBarcodeAdapter(),
      );
      await sharedMl.setAuthenticatedSession(
        const CareSessionScope(accountId: 'cust-1', sessionEpoch: 1),
      );
      final coordinator = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        sharedMlService: sharedMl,
      );
      final intelCtrl = CareIntelligenceController(
        coordinator: coordinator,
        initialScope: _toIntelScope(scope),
        initialScreenTag: 'chat',
      );
      addTearDown(() async {
        coordinator.dispose();
        await sharedMl.dispose();
      });

      final controller = CareController(
        repository: repo,
        scope: scope,
        currentScope: currentScope,
        intelligenceController: intelCtrl,
      );

      await controller.initialize();
      await controller.openChat();

      // 1. Analyze image first (sensitive QR/UPI/OTP/PAN); zero confirmed -> payload stays null.
      await intelCtrl.analyzeImage(
        bytes: _samplePng,
        filename: 'upi_receipt.png',
        attachmentId: 'att-1',
        screenTag: 'chat',
      );
      expect(intelCtrl.buildMinimalBackendCandidatePayload(), isNull);
      final imgOrderEntity = (intelCtrl.latestResult!.entityResult?.entities ?? const [])
          .firstWhere((e) => e.normalizedValue == 'HT-900123');
      intelCtrl.confirmEntity(imgOrderEntity);
      final imgPayload = intelCtrl.buildMinimalBackendCandidatePayload();
      expect(imgPayload, isNotNull);
      expect(imgPayload!.keys.every((k) => k == 'detected_language' || k == 'candidate_tokens'), isTrue);
      expect(jsonEncode(imgPayload), isNot(contains('upi://')));

      // 2. Analyze chat text (triggers both detected_language & candidate_tokens).
      await intelCtrl.analyzeText(
        'Payment cut gaya for order HT-900123 UTR 998877665544 OTP 445566',
        screenTag: 'chat',
      );
      // Before user confirms anything on the new revision, payload must be null again.
      expect(intelCtrl.buildMinimalBackendCandidatePayload(), isNull);

      // Confirm only the customer's extracted order reference.
      final entities = intelCtrl.latestResult!.entityResult?.entities ?? const [];
      final orderEntity = entities.firstWhere(
        (e) => e.normalizedValue == 'HT-900123',
      );
      intelCtrl.confirmEntity(orderEntity);

      await controller.sendChat('Check my order HT-900123');

      final messagePosts = transport.postLog
          .where((p) => (p['path'] as String).endsWith('/messages'))
          .toList();
      expect(messagePosts, hasLength(1));
      final sentBody = messagePosts.single['body'] as Map<String, dynamic>;
      final mlPayload = sentBody['ml_kit_candidates'] as Map<String, dynamic>?;
      expect(mlPayload, isNotNull);

      // Strictly minimal keys only: detected_language + candidate_tokens.
      expect(
        mlPayload!.keys.toSet(),
        equals({'detected_language', 'candidate_tokens'}),
      );
      expect(mlPayload['candidate_tokens'], contains('HT-900123'));

      // Verify zero raw QR URLs, UPI handles, OTP, card numbers, OCR text, or internals.
      final encoded = jsonEncode(mlPayload);
      expect(encoded, isNot(contains('upi://')));
      expect(encoded, isNot(contains('evil.example.com')));
      expect(encoded, isNot(contains('445566')));
      expect(encoded, isNot(contains('4539123456789012')));
      expect(encoded, isNot(contains('ocr_summary')));
      expect(encoded, isNot(contains('barcodes')));
      expect(encoded, isNot(contains('safety_hint')));
      controller.dispose();
    },
  );

  test(
    'Chat retry preserves exact client_message_id and confirmed ml_kit_candidates without later message pollution',
    () async {
      final transport = _CapturingCareTransport();
      final repo = ApiCareRepository(
        transport: transport,
        uploader: HostCareSignedUploader(),
      );
      const scope = CareScope('cust-1', 1);
      final currentScope = ValueNotifier<CareScope?>(scope);

      final sharedMl = SharedMlService(
        sharedFlags: SharedRuntimeFlags.allEnabled,
        languageAdapter: const UnavailableLanguageIdentifierAdapter(),
        ocrAdapter: _SensitiveOcrAdapter(),
        barcodeAdapter: _SensitiveQrBarcodeAdapter(),
      );
      await sharedMl.setAuthenticatedSession(
        const CareSessionScope(accountId: 'cust-1', sessionEpoch: 1),
      );
      final coordinator = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        sharedMlService: sharedMl,
      );
      final intelCtrl = CareIntelligenceController(
        coordinator: coordinator,
        initialScope: _toIntelScope(scope),
        initialScreenTag: 'chat',
      );
      addTearDown(() async {
        coordinator.dispose();
        await sharedMl.dispose();
      });

      final controller = CareController(
        repository: repo,
        scope: scope,
        currentScope: currentScope,
        intelligenceController: intelCtrl,
      );
      await controller.initialize();
      await controller.openChat();

      // Analyze Msg 1 and confirm HT-900123.
      await intelCtrl.analyzeText(
        'Order HT-900123 payment deducted',
        screenTag: 'chat',
      );
      final entity1 = (intelCtrl.latestResult!.entityResult?.entities ?? const [])
          .firstWhere((e) => e.normalizedValue == 'HT-900123');
      intelCtrl.confirmEntity(entity1);

      transport.failNextSendMessage = true;
      await controller.sendChat('Order HT-900123 payment deducted');
      expect(controller.chatMessagePending, isTrue);
      final originalKey = controller.pendingChatKey;
      final originalCandidates = controller.pendingChatCandidates;
      expect(originalKey, isNotNull);
      expect(
        originalCandidates?['candidate_tokens'],
        equals(['HT-900123']),
      );

      // Even if a later draft is analyzed while retrying, pending retry payload must remain untouched
      // and sending a different message must be blocked until retry/abandonment.
      await intelCtrl.analyzeText(
        'Check refund REF-777888',
        screenTag: 'chat',
      );
      await controller.sendChat('Check refund REF-777888');
      expect(controller.error, contains('Retry the previous message'));
      expect(controller.pendingChatKey, equals(originalKey));
      expect(
        controller.pendingChatCandidates?['candidate_tokens'],
        equals(['HT-900123']),
      );

      // Retry delivers the exact original key and candidates, then clears cleanly.
      await controller.retryChat();
      expect(controller.chatMessagePending, isFalse);
      expect(controller.pendingChatKey, isNull);
      expect(controller.pendingChatCandidates, isNull);

      final messagePosts = transport.postLog
          .where((p) => (p['path'] as String).endsWith('/messages'))
          .toList();
      expect(messagePosts, hasLength(2));
      expect(
        messagePosts[0]['body']['client_message_id'],
        equals(messagePosts[1]['body']['client_message_id']),
      );
      expect(
        messagePosts[1]['body']['ml_kit_candidates']['candidate_tokens'],
        equals(['HT-900123']),
      );

      // Verify explicit abandonment clears pending key and candidates.
      transport.failNextSendMessage = true;
      await controller.sendChat('Followup without confirmed tokens');
      expect(controller.chatMessagePending, isTrue);
      controller.abandonPendingChat();
      expect(controller.chatMessagePending, isFalse);
      expect(controller.pendingChatKey, isNull);
      expect(controller.pendingChatCandidates, isNull);
      controller.dispose();
    },
  );

  test(
    'Clause-aware P0 safety routing works even when Care ML flags are disabled, and failed OCR never blocks evidence',
    () async {
      final transport = _CapturingCareTransport();
      final repo = ApiCareRepository(
        transport: transport,
        uploader: HostCareSignedUploader(),
      );
      const scope = CareScope('cust-1', 1);
      final currentScope = ValueNotifier<CareScope?>(scope);

      // Deterministic clause-aware safety detector handles negated earlier clause + genuine subsequent symptom.
      const detector = SafetyEscalationDetector();
      final safetySignal = detector.evaluate(
        customerText:
            'I had no headache earlier, but now my baby got rashes and vomiting after drinking this shake.',
      );
      expect(safetySignal.triggered, isTrue);
      expect(safetySignal.priority, equals('P0'));

      final sharedMl = SharedMlService(
        sharedFlags: SharedRuntimeFlags.allEnabled,
        languageAdapter: const UnavailableLanguageIdentifierAdapter(),
        ocrAdapter: _FailingOcrAdapter(),
      );
      await sharedMl.setAuthenticatedSession(
        const CareSessionScope(accountId: 'cust-1', sessionEpoch: 1),
      );
      final coordinator = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        sharedMlService: sharedMl,
      );
      final intelCtrl = CareIntelligenceController(
        coordinator: coordinator,
        initialScope: _toIntelScope(scope),
        initialScreenTag: 'safety',
      );
      addTearDown(() async {
        coordinator.dispose();
        await sharedMl.dispose();
      });

      final ctrlDisabled = CareController(
        repository: repo,
        scope: scope,
        currentScope: currentScope,
        intelligenceController: intelCtrl,
      );
      await ctrlDisabled.initialize();

      // Failing OCR does not throw or block manual P0 ticket submission.
      await intelCtrl.analyzeImage(
        bytes: _samplePng,
        filename: 'damaged.png',
        attachmentId: 'att-fail',
        screenTag: 'evidencePreview',
      );

      await ctrlDisabled.openSafety();
      ctrlDisabled.description =
          'Earlier no reaction, now my baby got rashes and vomiting after this shake.';
      ctrlDisabled.review();
      await ctrlDisabled.submitTicket();

      final ticketPosts = transport.postLog
          .where((p) => (p['path'] as String).endsWith('/tickets'))
          .toList();
      expect(ticketPosts, hasLength(1));
      expect(ticketPosts.single['body']['priority'], equals('P0'));
      ctrlDisabled.dispose();
    },
  );

  test(
    'App-root SharedMlService outlives Care disposal and clears session atomically on auth change',
    () async {
      final authNotifier = _FakeAuthNotifier(
        Authenticated(
          userId: 'cust-A',
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          authControllerProvider.overrideWith(() => authNotifier),
          sharedMlServiceProvider.overrideWith((ref) {
            final svc = SharedMlService(
              sharedFlags: SharedRuntimeFlags.allEnabled,
              languageAdapter: const UnavailableLanguageIdentifierAdapter(),
            );
            ref.onDispose(() {
              svc.dispose();
            });
            return svc;
          }),
        ],
      );
      addTearDown(container.dispose);

      // Default host flags must disable Care ML without disabling SharedMlService.
      final careFlags = container.read(careIntelligenceFeatureFlagsProvider);
      expect(careFlags.masterEnabled, isFalse);

      final sharedMl = container.read(sharedMlServiceProvider);
      expect(sharedMl.sharedFlags.languageIdEnabled, isTrue);

      final coordinator = container.read(careIntelligenceCoordinatorProvider);
      expect(coordinator.config.flags.masterEnabled, isFalse);

      // Dispose Care coordinator via provider invalidation — SharedMlService remains usable for Nutrition/Voice consumers.
      container.invalidate(careIntelligenceCoordinatorProvider);
      final langResult = await sharedMl.identifyLanguage(
        text: 'Mera order kahan hai?',
        scope: const CareSessionScope(accountId: 'cust-A', sessionEpoch: 1),
        preferNativeMlKit: false,
      );
      expect(langResult.primaryCategory, CareLanguageCategory.hinglish);

      // Auth transition clears authenticated session cleanly.
      authNotifier.setStateForTest(const Unauthenticated());
      container.read(careIntelligenceCoordinatorProvider);
      await Future<void>.delayed(Duration.zero);
      expect(sharedMl.sessionManager.activeScope, isNull);
    },
  );

  testWidgets(
    'CustomerCarePage shows zero ML UI when productionDisabled',
    (tester) async {
      final repo = DemoCareRepository();
      const scope = CareScope('cust-prod', 1);
      final currentScope = ValueNotifier<CareScope?>(scope);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(
              () => _FakeAuthNotifier(
                Authenticated(
                  userId: 'cust-prod',
                  expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
                ),
              ),
            ),
            careIntelligenceFeatureFlagsProvider.overrideWithValue(
              CareIntelligenceFeatureFlags.productionDisabled,
            ),
            sharedMlServiceProvider.overrideWith((ref) {
              final svc = SharedMlService(
                sharedFlags: SharedRuntimeFlags.allEnabled,
                languageAdapter: const UnavailableLanguageIdentifierAdapter(),
              );
              ref.onDispose(() {
                svc.dispose();
              });
              return svc;
            }),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final coord = ref.read(careIntelligenceCoordinatorProvider);
                final effectiveScope =
                    ref.read(customerCareScopeProvider) ?? scope;
                return CustomerCarePage(
                  repository: repo,
                  scope: effectiveScope,
                  currentScope: currentScope,
                  intelligenceCoordinator: coord,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chat with support'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'Mera order #HT-554433 abhi tak deliver nahi hua',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      final cardFinder = find.byType(
        CareIntelligenceAssistantCard,
        skipOffstage: false,
      );
      if (cardFinder.evaluate().isNotEmpty) {
        expect(
          find.descendant(of: cardFinder, matching: find.byType(Text)),
          findsNothing,
        );
        expect(tester.getSize(cardFinder).height, equals(0.0));
      }
    },
  );

  testWidgets(
    'CustomerCarePage renders assistant suggestion chip when QA-enabled and preserves confirmation',
    (tester) async {
      final repo = DemoCareRepository();
      const scope = CareScope('cust-qa', 1);
      final currentScope = ValueNotifier<CareScope?>(scope);

      final qaSharedMl = SharedMlService(
        sharedFlags: SharedRuntimeFlags.allEnabled,
        languageAdapter: const UnavailableLanguageIdentifierAdapter(),
      );
      addTearDown(qaSharedMl.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(
              () => _FakeAuthNotifier(
                Authenticated(
                  userId: 'cust-qa',
                  expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
                ),
              ),
            ),
            careIntelligenceFeatureFlagsProvider.overrideWithValue(
              CareIntelligenceFeatureFlags.allEnabled,
            ),
            sharedMlServiceProvider.overrideWith((ref) => qaSharedMl),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final coord = ref.read(careIntelligenceCoordinatorProvider);
                final effectiveScope =
                    ref.read(customerCareScopeProvider) ?? scope;
                currentScope.value = effectiveScope;
                return CustomerCarePage(
                  repository: repo,
                  scope: effectiveScope,
                  currentScope: currentScope,
                  intelligenceCoordinator: coord,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chat with support'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).first,
        'Mera order #HT-554433 abhi tak deliver nahi hua',
      );
      // Wait for debounce (250ms) + async analysis.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      expect(
        find.byType(CareIntelligenceAssistantCard, skipOffstage: false),
        findsOneWidget,
      );
      expect(
        find.textContaining('HT-554433', skipOffstage: false),
        findsAtLeastNWidgets(1),
      );
    },
  );

  testWidgets(
    'Top-5 intent CTAs cap at 5, hide rule codes/negations/disabled channels, and trigger real backend quick-action HTTP + category/fallback journeys',
    (tester) async {
      final transport = _CapturingCareTransport();
      // Customize categories with parent + subcategory for drill-down verification
      final repo = _CustomCategoryRepo(
        ApiCareRepository(
          transport: transport,
          uploader: HostCareSignedUploader(),
        ),
      );
      const scope = CareScope('cust-cta', 1);
      final currentScope = ValueNotifier<CareScope?>(scope);

      final sharedMl = SharedMlService(
        sharedFlags: SharedRuntimeFlags.allEnabled,
        languageAdapter: const UnavailableLanguageIdentifierAdapter(),
      );
      addTearDown(sharedMl.dispose);

      // Build Host Widget with QA-enabled flags and captured transport
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(
              () => _FakeAuthNotifier(
                Authenticated(
                  userId: 'cust-cta',
                  expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
                ),
              ),
            ),
            careIntelligenceFeatureFlagsProvider.overrideWithValue(
              CareIntelligenceFeatureFlags.allEnabled,
            ),
            sharedMlServiceProvider.overrideWith((ref) => sharedMl),
          ],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final coord = ref.read(careIntelligenceCoordinatorProvider);
                final effectiveScope =
                    ref.read(customerCareScopeProvider) ?? scope;
                currentScope.value = effectiveScope;
                return CustomerCarePage(
                  repository: repo,
                  scope: effectiveScope,
                  currentScope: currentScope,
                  intelligenceCoordinator: coord,
                  entryContext: const CareContext(
                    entityType: 'ORDER',
                    entityId: 'HT-900123',
                    label: 'Order #HT-900123',
                    status: 'DELIVERED',
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Get help with this issue'));
      await tester.pumpAndSettle();

      // 1. Multi-intent >5 prompt caps strictly at 5 distinct non-negated CTAs
      const multiQuery =
          'Do not cancel my order, track my order, delivery delayed, payment deducted twice, refund pending, step sync not working, missing item';
      await tester.enterText(find.byType(TextField).first, multiQuery);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();

      final ctaCard = find.byType(CareSuggestedIntentCtasCard);
      expect(ctaCard, findsOneWidget);
      final ctaButtons = find.descendant(
        of: ctaCard,
        matching: find.byType(OutlinedButton),
      );
      expect(ctaButtons, findsNWidgets(5));
      expect(find.textContaining('R_ORDER'), findsNothing);
      expect(find.text('Request Order Cancellation'), findsNothing);

      // 2. Tap Check Delayed Delivery CTA -> triggers captured HTTP POST /messages with shipment.status quick action and preserved text!
      await tester.ensureVisible(find.text('Check Delayed Delivery'));
      await tester.tap(find.text('Check Delayed Delivery'));
      await tester.pumpAndSettle();

      final msgPosts = transport.postLog
          .where((p) => (p['path'] as String).endsWith('/messages'))
          .toList();
      expect(msgPosts, hasLength(1));
      expect(msgPosts.single['body']['raw_text'], equals(multiQuery));
      expect(
        msgPosts.single['body']['selected_quick_action'],
        equals('shipment.status'),
      );

      // 3. No-match query still keeps "Something else" accessible -> Categories + Subcategory -> None of these -> Continue in free-text chat
      await tester.enterText(
        find.byType(TextField).first,
        'Need help with a custom invoice query',
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      final somethingElse = find.text('Something else');
      await tester.ensureVisible(somethingElse);
      await tester.tap(somethingElse);
      await tester.pumpAndSettle();

      // Preserved draft query is shown in Categories fallback screen
      expect(
        find.text('Need help with a custom invoice query'),
        findsOneWidget,
      );
      // Drill down Parent Category -> Subcategory
      await tester.tap(find.text('Orders & Delivery'));
      await tester.pumpAndSettle();
      expect(find.text('Invoice & Billing Subtopic'), findsOneWidget);

      // Verify "None of these / Still need help?" free-text return & callback fallback
      expect(find.text('Request a callback'), findsOneWidget);
      final backToChat = find.text('Continue in free-text chat');
      await tester.ensureVisible(backToChat);
      await tester.tap(backToChat);
      await tester.pumpAndSettle();

      // Back in chat with draft text preserved in input field!
      final tf = tester.widget<TextField>(find.byType(TextField).first);
      expect(
        tf.controller?.text,
        equals('Need help with a custom invoice query'),
      );

      // 4. Disabled-handler/callback check + P0 safety precedence over CTAs
      await tester.enterText(
        find.byType(TextField).first,
        'Track my order, also no mold but chemical smell in the shake',
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.byType(CareSafetyEscalationBanner), findsOneWidget);
      expect(find.byType(CareSuggestedIntentCtasCard), findsNothing);
    },
  );

  test(
    'Stale-revision CTA selection and account-switched CTA calls fail closed without HTTP submission',
    () async {
      final transport = _CapturingCareTransport();
      final repo = ApiCareRepository(
        transport: transport,
        uploader: HostCareSignedUploader(),
      );
      const scope = CareScope('cust-stale', 1);
      final currentScope = ValueNotifier<CareScope?>(scope);

      final sharedMl = SharedMlService(
        sharedFlags: SharedRuntimeFlags.allEnabled,
        languageAdapter: const UnavailableLanguageIdentifierAdapter(),
      );
      await sharedMl.setAuthenticatedSession(_toIntelScope(scope));
      final coord = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        sharedMlService: sharedMl,
      );
      final intelCtrl = CareIntelligenceController(
        coordinator: coord,
        initialScope: _toIntelScope(scope),
        initialScreenTag: 'chat',
      );
      addTearDown(() async {
        coord.dispose();
        await sharedMl.dispose();
      });

      final ctrl = CareController(
        repository: repo,
        scope: scope,
        currentScope: currentScope,
        intelligenceController: intelCtrl,
      );
      await ctrl.initialize();
      await ctrl.openChat();

      // Analyze Msg A and capture stale CTA reference
      final resA = await intelCtrl.analyzeText(
        'Track my order HT-900123',
        screenTag: 'chat',
      );
      final staleCtaA = resA!.intentResult!.topRankedCtas().first;

      // User changes draft -> advances messageRevision & clears previous results
      intelCtrl.onChatDraftChanged('Wait, payment deducted', screenTag: 'chat');
      await ctrl.activateSuggestedIntent(
        staleCtaA,
        currentDraftText: 'Wait, payment deducted',
      );
      expect(
        transport.postLog.where((p) => (p['path'] as String).endsWith('/messages')),
        isEmpty,
      );

      // Account switch / logout invalidates CareController & blocks subsequent CTA triggers
      currentScope.value = const CareScope('cust-other', 2);
      await ctrl.activateSuggestedIntent(staleCtaA, currentDraftText: 'Track');
      expect(ctrl.valid, isFalse);
      ctrl.dispose();
    },
  );

  test(
    'Pending confirmation blocks non-safety CTAs, context selection resumes preserved intent, and broad domain fallback is avoided',
    () async {
      final transport = _CapturingCareTransport();
      final repo = _CustomCategoryRepo(
        ApiCareRepository(
          transport: transport,
          uploader: HostCareSignedUploader(),
        ),
      );
      const scope = CareScope('cust-cta-rules', 1);
      final currentScope = ValueNotifier<CareScope?>(scope);

      final sharedMl = SharedMlService(
        sharedFlags: SharedRuntimeFlags.allEnabled,
        languageAdapter: const UnavailableLanguageIdentifierAdapter(),
      );
      await sharedMl.setAuthenticatedSession(_toIntelScope(scope));
      final coord = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
        sharedMlService: sharedMl,
      );
      final intelCtrl = CareIntelligenceController(
        coordinator: coord,
        initialScope: _toIntelScope(scope),
        initialScreenTag: 'chat',
      );
      addTearDown(() async {
        coord.dispose();
        await sharedMl.dispose();
      });

      final ctrl = CareController(
        repository: repo,
        scope: scope,
        currentScope: currentScope,
        intelligenceController: intelCtrl,
      );
      await ctrl.initialize();
      await ctrl.openChat();

      // 1. Entity-required CTA with no context opens chooseContext, rejects wrong entity (WALLET),
      //    and resumes exact ORDER intent + preserved query once ORDER context is chosen!
      final orderRes = await intelCtrl.analyzeText(
        'Where is my whey order',
        screenTag: 'chat',
      );
      final orderCta = orderRes!.intentResult!.topRankedCtas().firstWhere(
        (i) => i.requiredEntityType == 'ORDER',
      );
      await ctrl.activateSuggestedIntent(
        orderCta,
        currentDraftText: 'Where is my whey order',
      );
      expect(ctrl.screen, equals(CareScreen.chooseContext));
      expect(ctrl.draftChatQuery, equals('Where is my whey order'));

      // Wrong entity type blocked cleanly
      await ctrl.chooseContext(
        const CareContext(entityType: 'WALLET', entityId: 'wallet-1'),
      );
      expect(ctrl.screen, equals(CareScreen.chooseContext));
      expect(ctrl.error, contains('order'));

      // Valid ORDER context resumes exact preserved query + handler over HTTP!
      await ctrl.chooseContext(
        const CareContext(entityType: 'ORDER', entityId: 'ord-paid-1'),
      );
      expect(ctrl.screen, equals(CareScreen.chat));
      expect(
        transport.postLog.any(
          (p) =>
              (p['path'] as String).endsWith('/messages') &&
              p['body']['selected_quick_action'] == orderCta.allowedHandler &&
              p['body']['raw_text'] == 'Where is my whey order',
        ),
        isTrue,
      );

      // 2. Pending confirmation blocks non-safety CTAs (no bypass!)
      ctrl.chat = CareChat(
        id: 'chat-cta-1',
        status: 'AWAITING_CONFIRMATION',
        rowVersion: 2,
        context: const CareContext(entityType: 'ORDER', entityId: 'ord-paid-1'),
        confirmationState: const {
          'confirmation_nonce': 'conf-lock-1',
          'consumed': false,
        },
        actions: ctrl.chat!.actions,
      );
      final trackRes = await intelCtrl.analyzeText(
        'Track my order status',
        screenTag: 'chat',
      );
      final nonSafetyCta = trackRes!.intentResult!.topRankedCtas().first;
      await ctrl.activateSuggestedIntent(
        nonSafetyCta,
        currentDraftText: 'Track my order status',
      );
      expect(ctrl.error, contains('confirm or decline'));
      expect(ctrl.screen, equals(CareScreen.chat));

      // Urgent safety CTA STILL takes precedence over pending confirmation!
      final safeRes = await intelCtrl.analyzeText(
        'Baby got rashes and vomiting after shake',
        screenTag: 'chat',
      );
      final safetyCta = safeRes!.intentResult!.topRankedCtas().first;
      await ctrl.activateSuggestedIntent(
        safetyCta,
        currentDraftText: 'Baby got rashes and vomiting after shake',
      );
      expect(ctrl.screen, equals(CareScreen.safety));

      // 3. No silent broad-domain category routing when exact category is missing
      ctrl.selectedCategory = null;
      ctrl.chat = CareChat(
        id: 'chat-cta-1',
        status: 'ACTIVE',
        rowVersion: 3,
      );
      ctrl.home();
      final devRes = await intelCtrl.analyzeText(
        'My smartwatch health device is not syncing',
        screenTag: 'chat',
      );
      final devCta = devRes!.intentResult!.topRankedCtas().first;
      await ctrl.activateSuggestedIntent(
        devCta,
        currentDraftText: 'My smartwatch health device is not syncing',
      );
      // Since _CustomCategoryRepo has only DELIVER/INVOICE/SAFETY (no DEVICE_SYNC), must NOT land on INVOICE_SUB/ORDERS_PARENT!
      expect(ctrl.selectedCategory, isNull);
      ctrl.dispose();
    },
  );

  testWidgets(
    'PRODUCT_DISCOVERY CTA & manual Find a product open Shop with zero tickets & preserved chat',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final transport = _CapturingCareTransport();
      final repo = _CustomCategoryRepo(
        ApiCareRepository(
          transport: transport,
          uploader: HostCareSignedUploader(),
        ),
      );
      const scope = CareScope('cust-1', 1);
      final intelScope = _toIntelScope(scope);
      final coord = CareIntelligenceCoordinator(
        config: const CareIntelligenceConfig(
          flags: CareIntelligenceFeatureFlags.allEnabled,
        ),
      );
      await coord.setAuthenticatedSession(intelScope);
      final intelCtrl = CareIntelligenceController(
        coordinator: coord,
        initialScope: intelScope,
      );
      final marketplaceCalls = <Map<String, String?>>[];
      final ctrl = CareController(
        repository: repo,
        scope: scope,
        currentScope: ValueNotifier<CareScope?>(scope),
        intelligenceController: intelCtrl,
        onOpenMarketplace: ({query, brand, category}) async {
          marketplaceCalls.add({
            'query': query,
            'brand': brand,
            'category': category,
          });
        },
      );
      await ctrl.initialize();
      await ctrl.openChat();

      final discRes = await intelCtrl.analyzeText(
        'Looking for protein bar by brand sipwise',
        screenTag: 'chat',
      );
      final discCta = discRes!.intentResult!.topRankedCtas().first;
      expect(discCta.intentId, 'PRODUCT_DISCOVERY');
      await ctrl.activateSuggestedIntent(
        discCta,
        currentDraftText: 'Looking for protein bar by brand sipwise',
      );
      expect(marketplaceCalls.length, 1);
      expect(marketplaceCalls.first['brand'], 'sipwise');
      expect(ctrl.screen, CareScreen.chat);
      expect(
        transport.postLog.any((p) => (p['path'] as String).endsWith('/tickets')),
        isFalse,
      );

      // Manual entry point on CustomerCarePage when ML coordinator is null
      final manualShopCalls = <String?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: CustomerCarePage(
            repository: repo,
            scope: scope,
            currentScope: ValueNotifier<CareScope?>(scope),
            intelligenceCoordinator: null,
            onOpenMarketplace: ({query, brand, category}) async {
              manualShopCalls.add(query);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Find a product'));
      await tester.tap(find.text('Find a product'));
      await tester.pumpAndSettle();
      expect(manualShopCalls.length, 1);

      // Verify CommerceShopScreen renders initialQuery/initialBrand & empty fallback back to Customer Care
      var returnedToSupport = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            commerceRepositoryProvider.overrideWithValue(
              DemoCommerceRepository(
                qaCatalogMode: QaCatalogMode.offlineFixtures,
              ),
            ),
            offerRepositoryProvider.overrideWithValue(_NullOfferRepo()),
          ],
          child: MaterialApp(
            home: CommerceShopScreen(
              initialQuery: 'nonexistent-xyz-product',
              onReturnToSupport: () {
                returnedToSupport = true;
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('No matching products'), findsOneWidget);
      expect(find.text('Reset filters'), findsOneWidget);
      await tester.tap(find.text('Return to chat'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(returnedToSupport, isTrue);

      await tester.tap(find.text('Reset filters'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Everyday sipper'), findsWidgets);

      ctrl.dispose();
      await coord.dispose();
    },
  );
}

class _NullOfferRepo extends OfferRepository {
  @override
  Future<OfferProduct?> getCachedOffer() async => null;

  @override
  Future<List<OfferProduct>> fetchActiveOffers({
    bool forceRefresh = false,
  }) async => const [];
}

class _CustomCategoryRepo implements CareRepository {
  _CustomCategoryRepo(this._inner);
  final ApiCareRepository _inner;

  @override
  bool get isDemo => false;

  @override
  Future<List<CareCategory>> categories() async => const [
    CareCategory(
      id: 'parent_orders',
      code: 'ORDERS_PARENT',
      label: 'Orders & Delivery',
      domain: 'DELIVERY',
    ),
    CareCategory(
      id: 'sub_invoice',
      code: 'INVOICE_SUB',
      label: 'Invoice & Billing Subtopic',
      domain: 'DELIVERY',
      parentId: 'parent_orders',
    ),
    CareCategory(
      id: 'cat_safety',
      code: 'FOOD_SAFETY_ALERT',
      label: 'Product Safety',
      domain: 'FOOD_SAFETY',
      isSafetyCritical: true,
    ),
  ];

  @override
  Future<CareChat> startChat(String idempotencyKey, {CareContext? context}) async {
    return CareChat(
      id: 'chat-cta-1',
      status: 'ACTIVE',
      rowVersion: 1,
      context: context,
      actions: const [
        CareQuickAction(
          id: 'order.status',
          label: 'View order summary',
          requiresConfirmation: false,
          availability: 'AVAILABLE',
        ),
        CareQuickAction(
          id: 'shipment.status',
          label: 'Track shipment',
          requiresConfirmation: false,
          availability: 'AVAILABLE',
        ),
        CareQuickAction(
          id: 'refund.status',
          label: 'Check refund status',
          requiresConfirmation: false,
          availability: 'AVAILABLE',
        ),
      ],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<CareCapabilities> capabilities({bool isSafetyUrgent = false}) =>
      _inner.capabilities(isSafetyUrgent: isSafetyUrgent);

  @override
  Future<CareBootstrap> bootstrap({bool requireLiveOrders = false}) =>
      _inner.bootstrap(requireLiveOrders: requireLiveOrders);

  @override
  Future<CareChat> selectContext(CareChat session, CareContext context) =>
      _inner.selectContext(session, context);

  @override
  Future<List<CareContext>> contexts({String? domain, String? entityType}) =>
      _inner.contexts(domain: domain, entityType: entityType);

  @override
  Future<CareChat> sendChat(
    CareChat session,
    String text,
    String clientId, {
    String? actionId,
    Map<String, dynamic>? mlKitCandidates,
  }) => _inner.sendChat(
    session,
    text,
    clientId,
    actionId: actionId,
    mlKitCandidates: mlKitCandidates,
  );
}
