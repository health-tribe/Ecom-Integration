import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/services/engagement/host_support_suppression_adapter.dart';
import 'package:health_tribe_app/features/customer_support/data/api_care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/host_care_adapters.dart';
import 'package:health_tribe_app/features/customer_support/domain/models/care_models.dart';

/// Independently identifiable live local reference-backend HTTP scenarios (CARE-05).
/// Requires `HT_TEST_BACKEND_URL=http://127.0.0.1:<port>` pointing to local_support_ref_server.py.
class _LoopbackHttpOverrides extends HttpOverrides {}

void main() {
  final backendUrl = Platform.environment['HT_TEST_BACKEND_URL'] ?? '';
  if (backendUrl.isEmpty) {
    test(
      'skipped unless HT_TEST_BACKEND_URL is provided by local test runner',
      () {},
      skip:
          'Set HT_TEST_BACKEND_URL=http://127.0.0.1:<port> to run live reference HTTP integration',
    );
    return;
  }

  Dio makeAuthDio(String bearerToken) => Dio(
    BaseOptions(
      baseUrl: backendUrl,
      headers: {
        'Authorization': 'Bearer $bearerToken',
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
    ),
  );

  ApiCareRepository makeRepo(String customerId, String bearerToken) {
    final scope = CareScope(customerId, 1);
    return ApiCareRepository(
      transport: ScopedCareTransport(
        HostCareTransport(makeAuthDio(bearerToken)),
        scope,
        () => scope,
      ),
      uploader: ScopedCareUploader(
        HostCareSignedUploader(approvedLocalOrigins: [Uri.parse(backendUrl)]),
        scope,
        () => scope,
      ),
    );
  }

  late ApiCareRepository repo1;
  late ApiCareRepository repo2;
  late List<CareCategory> categories;

  CareCategory catByCode(String code) =>
      categories.firstWhere((c) => c.code == code);

  const syntheticContact = CareContact(
    reference: 'cref-cust-demo-1',
    maskedNumber: '•••• 4821',
  );

  setUpAll(() async {
    HttpOverrides.global = _LoopbackHttpOverrides();
    repo1 = makeRepo('cust-demo-1', 'cust-token-1');
    repo2 = makeRepo('cust-demo-2', 'cust-token-2');
    categories = await repo1.categories();
  });

  test(
    'CARE-E2E-01: capabilities, bootstrap, contexts, dynamic categories & KB articles',
    () async {
      final caps = await repo1.capabilities();
      expect(caps.callbackEnabled, isTrue);
      expect(caps.liveAgentEnabled, isFalse);

      final boot = await repo1.bootstrap();
      expect(boot.recentOrders.length, greaterThanOrEqualTo(2));

      final ctxs = await repo1.contexts();
      expect(ctxs.isNotEmpty, isTrue);

      final dmgCat = catByCode('DAMAGED');
      expect(dmgCat.formFields.any((f) => f.key == 'damage_type'), isTrue);

      final articles = await repo1.articles('track');
      expect(articles.isNotEmpty, isTrue);
      final detail = await repo1.article(articles.first.slug);
      expect(detail.title, isNotEmpty);
    },
  );

  test(
    'CARE-E2E-02: delivery complaint intake persists and replays idempotently',
    () async {
      final draft = CareTicketDraft(
        category: catByCode('DELIVERY'),
        description:
            'Courier marked delivered but parcel not received at gate.',
        idempotencyKey: 'e2e-deliv-1',
        context: const CareContext(
          entityType: 'ORDER',
          entityId: 'ord-deliv-1',
        ),
      );
      final first = await repo1.createTicket(draft);
      final replay = await repo1.createTicket(draft);
      expect(first.domain, 'DELIVERY');
      expect(replay.id, first.id);

      final fetched = await repo1.ticket(first.id);
      expect(fetched.number, first.number);
    },
  );

  test(
    'CARE-E2E-03: evidence staging, PUT upload without auth leakage, confirm CLEAN & damaged intake',
    () async {
      final pngBytes = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x00,
        0x00,
        0x00,
        0x0D,
        0x49,
        0x48,
        0x44,
        0x52,
      ]);
      final staged = await repo1.stageEvidence(
        CareEvidenceFile(
          name: 'broken_seal.png',
          mimeType: 'image/png',
          bytes: pngBytes,
        ),
      );
      expect(staged.id, isNotEmpty);

      final damagedTicket = await repo1.createTicket(
        CareTicketDraft(
          category: catByCode('DAMAGED'),
          description: 'Jar arrived with cracked rim and broken inner seal.',
          idempotencyKey: 'e2e-dmg-1',
          context: const CareContext(
            entityType: 'ORDER',
            entityId: 'ord-dmg-1',
          ),
          evidence: [staged],
          formData: const {'damage_type': 'Broken seal'},
        ),
      );
      expect(damagedTicket.domain, 'PRODUCT');
    },
  );

  test(
    'CARE-E2E-04: orderless payment dispute and rewards complaint persist cleanly',
    () async {
      final payTicket = await repo1.createTicket(
        CareTicketDraft(
          category: catByCode('PAYMENT'),
          description: 'Amount debited via UPI without confirmation.',
          idempotencyKey: 'e2e-pay-1',
          context: const CareContext(entityType: 'PAYMENT', entityId: 'pay-1'),
        ),
      );
      expect(payTicket.domain, 'PAYMENTS');

      final rewardTicket = await repo1.createTicket(
        CareTicketDraft(
          category: catByCode('REWARD'),
          description: 'Silver coins missing after challenge completion.',
          idempotencyKey: 'e2e-rew-1',
          context: const CareContext(
            entityType: 'REWARD_TX',
            entityId: 'rew-1',
          ),
        ),
      );
      expect(rewardTicket.domain, 'REWARDS');
    },
  );

  test(
    'CARE-E2E-05: urgent P0 food safety complaint accepted without mandatory attachment',
    () async {
      final safetyTicket = await repo1.createTicket(
        CareTicketDraft(
          category: catByCode('FOOD_SAFETY'),
          description: 'Unusual chemical smell noticed after opening seal.',
          idempotencyKey: 'e2e-safe-1',
          context: const CareContext(
            entityType: 'ORDER',
            entityId: 'ord-dmg-1',
          ),
        ),
      );
      expect(safetyTicket.domain, 'FOOD_SAFETY');
      expect(safetyTicket.priority, 'P0');
    },
  );

  test(
    'CARE-E2E-06: callback request, backend IST slots, reschedule, cancel & independent ticket',
    () async {
      final caps = await repo1.capabilities();
      expect(caps.callbackOperatingTimezone, 'Asia/Kolkata');
      expect(caps.callbackOpeningTime, '09:00');
      expect(caps.callbackClosingTime, '18:00');
      expect(caps.eligibleSlots.length, greaterThanOrEqualTo(3));

      final availSlots = caps.eligibleSlots.where((s) => s.available).toList();
      expect(availSlots.length, greaterThanOrEqualTo(2));
      final firstSlot = availSlots.first;
      final secondSlot = availSlots[1];

      final cb = await repo1.requestCallback(
        CareCallbackDraft(
          contact: syntheticContact,
          preference: firstSlot.asPreference,
          slotId: firstSlot.slotId,
          windowStartIso: firstSlot.startIso,
          windowEndIso: firstSlot.endIso,
          consent: true,
          details: 'Need callback regarding delayed delivery ord-deliv-1',
          idempotencyKey: 'e2e-cb-1',
          domainCategory: 'DELIVERY',
        ),
      );
      expect(cb.status, 'REQUESTED');
      expect(cb.confirmedAppointment, isNull);
      expect(cb.preferredSlotId, firstSlot.slotId);

      final cbResched = await repo1.rescheduleCallback(
        cb,
        preference: secondSlot.asPreference,
        slot: secondSlot,
        reason: 'Customer prefers afternoon call',
      );
      expect(cbResched.rowVersion, cb.rowVersion + 1);
      expect(cbResched.preferredSlotId, secondSlot.slotId);

      final cbTracked = await repo1.callback(cb.id);
      expect(cbTracked.history.length, greaterThanOrEqualTo(2));

      final cancelled = await repo1.cancelCallback(
        cbTracked,
        reason: 'Issue explained over tracking',
      );
      expect(cancelled.status, 'CANCELLED');
      if (cancelled.ticketId != null) {
        final tAfter = await repo1.ticket(cancelled.ticketId!);
        expect(tAfter.status, isNot('CLOSED'));
      }
    },
  );

  test(
    'CARE-E2E-07: conversational support session, turn handling & escalation to ticket',
    () async {
      final chatStarted = await repo1.startChat(
        'e2e-chat-1',
        context: const CareContext(
          entityType: 'ORDER',
          entityId: 'ord-deliv-1',
        ),
      );
      final chatTurn = await repo1.sendChat(
        chatStarted,
        'Track my order ord-deliv-1',
        'e2e-chat-msg-1',
      );
      final escalatedTicket = await repo1.escalateChat(
        chatTurn,
        idempotencyKey: 'e2e-chat-esc-1',
        reason: 'Still need manual courier check',
      );
      expect(escalatedTicket.id, isNotEmpty);

      // Durable automatic P0 safety escalation over live HTTP without extra /escalate click
      final safetyChat = await repo1.startChat('e2e-chat-safety-start');
      final safetyTurn = await repo1.sendChat(
        safetyChat,
        'Severe dizziness and chest tightness after taking capsules',
        'e2e-chat-safety-msg-1',
      );
      expect(safetyTurn.status, 'ESCALATED');
      expect(safetyTurn.linkedTicketId, isNotNull);
      final autoSafetyTicket = await repo1.ticket(safetyTurn.linkedTicketId!);
      expect(autoSafetyTicket.priority, 'P0');
      expect(autoSafetyTicket.domain, 'FOOD_SAFETY');
    },
  );

  test(
    'CARE-E2E-08: ticket resolution confirmation, CSAT score, duplicate 409 & error handling',
    () async {
      final adminDio = makeAuthDio('ops-token-1');
      var resTicket = await repo1.createTicket(
        CareTicketDraft(
          category: catByCode('OTHER'),
          description: 'General packaging feedback ticket to resolve & rate.',
          idempotencyKey: 'e2e-res-1',
        ),
      );
      Future<void> adminTransition(String toStatus, String? resCode) async {
        await adminDio.post<Map<String, dynamic>>(
          '/api/v1/support/admin/tickets/${resTicket.id}/transition',
          data: {
            'to_status': toStatus,
            'expected_row_version': resTicket.rowVersion,
            'reason': 'Synthetic setup for customer resolution test',
            if (resCode != null) 'resolution_code': resCode,
          },
        );
        resTicket = await repo1.ticket(resTicket.id);
      }

      await adminTransition('TRIAGED', null);
      await adminTransition('IN_PROGRESS', null);
      await adminTransition('RESOLVED', 'EXPLAINED');

      final closed = await repo1.resolution(resTicket, accept: true);
      expect(closed.status, 'CLOSED');
      await repo1.feedback(
        closed.id,
        5,
        'e2e-fb-1',
        comment: 'Helpful follow-up.',
      );
      final fbList = await repo1.getFeedback(closed.id);
      expect(fbList.single.score, 5);

      await expectLater(
        repo1.feedback(closed.id, 4, 'e2e-fb-dup', comment: 'Duplicate'),
        throwsA(
          isA<CareException>().having((e) => e.httpStatus, 'httpStatus', 409),
        ),
      );
    },
  );

  test(
    'CARE-E2E-09: cross-customer ticket and callback isolation fail closed with 404',
    () async {
      final t1 = await repo1.createTicket(
        CareTicketDraft(
          category: catByCode('DELIVERY'),
          description: 'Owner-only visibility test.',
          idempotencyKey: 'e2e-iso-t1',
          context: const CareContext(
            entityType: 'ORDER',
            entityId: 'ord-deliv-1',
          ),
        ),
      );
      final cb1 = await repo1.requestCallback(
        CareCallbackDraft(
          contact: syntheticContact,
          preference: CallbackPreference.anyTime,
          consent: true,
          details: 'Owner-only callback visibility test',
          idempotencyKey: 'e2e-iso-cb1',
          ticketId: t1.id,
        ),
      );

      await expectLater(
        repo2.ticket(t1.id),
        throwsA(
          isA<CareException>().having((e) => e.httpStatus, 'httpStatus', 404),
        ),
      );
      await expectLater(
        repo2.callback(cb1.id),
        throwsA(
          isA<CareException>().having((e) => e.httpStatus, 'httpStatus', 404),
        ),
      );

      final outFile = Platform.environment['HT_TEST_RECORDS_OUT'];
      if (outFile != null && outFile.isNotEmpty) {
        File(outFile).writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
            'customer_id': 'cust-demo-1',
            'isolated_ticket_id': t1.id,
            'isolated_callback_id': cb1.id,
          }),
        );
      }
    },
  );

  test(
    'CARE-E2E-10: verified contact references & live engagement suppression summary binding',
    () async {
      final scope1 = CareScope('cust-demo-1', 1);
      final transport1 = ScopedCareTransport(
        HostCareTransport(makeAuthDio('cust-token-1')),
        scope1,
        () => scope1,
      );
      final contacts =
          (await transport1.get('/api/v1/support/customer/contact-references'))!
              as Map<String, dynamic>;
      expect(contacts['canonical_verified'], isTrue);
      final items = contacts['items'] as List;
      expect(items, isNotEmpty);

      final supAdapter1 = HostSupportSuppressionAdapter.fromSupportDio(
        makeAuthDio('cust-token-1'),
        currentAccountProvider: () => 'cust-demo-1',
      );
      final snap1 = await supAdapter1.evaluate('cust-demo-1');
      expect(snap1.status, SupportStatus.unresolvedComplaint);

      final supAdapter2 = HostSupportSuppressionAdapter.fromSupportDio(
        makeAuthDio('cust-token-2'),
        currentAccountProvider: () => 'cust-demo-2',
      );
      final snap2 = await supAdapter2.evaluate('cust-demo-2');
      expect(snap2.status, SupportStatus.clear);
    },
  );
}
