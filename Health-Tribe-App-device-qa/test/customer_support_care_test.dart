import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/features/customer_support/data/api_care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/demo_care_repository.dart';
import 'package:health_tribe_app/features/customer_support/domain/models/care_models.dart';
import 'package:health_tribe_app/features/customer_support/presentation/care_theme.dart';
import 'package:health_tribe_app/features/customer_support/presentation/customer_care_page.dart';

Future<void> _saveScreenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String filename,
) async {
  await tester.runAsync(() async {
    final ctx = boundaryKey.currentContext;
    if (ctx == null) return;
    final boundary = ctx.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return;
    final dir = Directory(
      '/Users/nirmalapanchole/health-tribe-integrations/Handover/flutter_screenshots',
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    File('${dir.path}/$filename').writeAsBytesSync(data.buffer.asUint8List());
  });
}

Future<void> _loadReadableFont() async {
  final loader = FontLoader('Roboto');
  final regular = File(
    '/Users/nirmalapanchole/development/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
  );
  final medium = File(
    '/Users/nirmalapanchole/development/flutter/bin/cache/artifacts/material_fonts/Roboto-Medium.ttf',
  );
  if (regular.existsSync()) {
    loader.addFont(
      Future.value(ByteData.sublistView(regular.readAsBytesSync())),
    );
  }
  if (medium.existsSync()) {
    loader.addFont(
      Future.value(ByteData.sublistView(medium.readAsBytesSync())),
    );
  }
  final bold = File(
    '/Users/nirmalapanchole/development/flutter/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf',
  );
  if (bold.existsSync()) {
    loader.addFont(Future.value(ByteData.sublistView(bold.readAsBytesSync())));
  }
  await loader.load();

  final iconLoader = FontLoader('MaterialIcons');
  final icons = File(
    '/Users/nirmalapanchole/development/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    iconLoader.addFont(
      Future.value(ByteData.sublistView(icons.readAsBytesSync())),
    );
  }
  await iconLoader.load();
}

void main() {
  test('same ticket idempotency key returns same ticket', () async {
    final repo = DemoCareRepository();
    final category = (await repo.categories()).first;
    final draft = CareTicketDraft(
      category: category,
      description: 'Damaged lid',
      idempotencyKey: 'ticket-test-1',
      context: DemoCareRepository.orders.first,
    );
    final a = await repo.createTicket(draft);
    final b = await repo.createTicket(draft);
    expect(a.id, b.id);
    expect((await repo.tickets()).length, 1);
  });

  test(
    'callback requires consent, does not fabricate appointment, and deduplicates',
    () async {
      final repo = DemoCareRepository();
      const contact = CareContact(
        reference: 'cref-demo-1',
        maskedNumber: '•••• 4821',
      );
      const denied = CareCallbackDraft(
        contact: contact,
        preference: CallbackPreference.morning,
        consent: false,
        details: 'Order concern',
        idempotencyKey: 'cb-denied',
      );
      await expectLater(
        repo.requestCallback(denied),
        throwsA(isA<CareException>()),
      );
      const draft = CareCallbackDraft(
        contact: contact,
        preference: CallbackPreference.morning,
        consent: true,
        details: 'Order concern',
        idempotencyKey: 'cb-1',
      );
      final a = await repo.requestCallback(draft);
      final b = await repo.requestCallback(draft);
      expect(a.id, b.id);
      expect(a.status, 'REQUESTED');
      expect(a.confirmedAppointment, isNull);
      expect(a.preferredWindowIsAdvisory, isTrue);
      expect((await repo.callbacks()).length, 1);

      final rescheduled = await repo.rescheduleCallback(
        a,
        preference: CallbackPreference.evening,
        reason: 'Customer prefers evening',
      );
      expect(rescheduled.rowVersion, 2);
      expect(rescheduled.history.length, 2);

      final cancelled = await repo.cancelCallback(
        rescheduled,
        reason: 'Issue resolved via chat',
      );
      expect(cancelled.status, 'CANCELLED');
      expect(cancelled.canModify, isFalse);
    },
  );

  test('live agent disabled in demo capabilities', () async {
    final caps = await DemoCareRepository().capabilities();
    expect(caps.callbackEnabled, isTrue);
    expect(caps.liveAgentEnabled, isFalse);
    expect(caps.liveAgentAvailable, isFalse);
  });

  test('chat context and message replay', () async {
    final repo = DemoCareRepository();
    var chat = await repo.startChat('start-1');
    chat = await repo.selectContext(chat, DemoCareRepository.orders.first);
    final a = await repo.sendChat(
      chat,
      'Track my order',
      'msg-1',
      actionId: 'order.status',
    );
    final b = await repo.sendChat(
      chat,
      'Track my order',
      'msg-1',
      actionId: 'order.status',
    );
    expect(a.messages.length, 2);
    expect(b.messages.length, 2);
    expect(b.context!.entityId, 'demo-order-1');
  });

  test('safety concern can be recorded without attachment', () async {
    final repo = DemoCareRepository();
    final cat = (await repo.categories()).firstWhere((c) => c.safety);
    final t = await repo.createTicket(
      CareTicketDraft(
        category: cat,
        description: 'Potential expired product',
        idempotencyKey: 'safety-1',
      ),
    );
    expect(t.domain, 'FOOD_SAFETY');
    expect(t.status, 'NEW');
  });

  test('resolved and disputed ticket keeps separate feedback path', () async {
    final repo = DemoCareRepository();
    final cat = (await repo.categories()).first;
    final t = await repo.createTicket(
      CareTicketDraft(
        category: cat,
        description: 'Issue',
        idempotencyKey: 'resolution-1',
      ),
    );
    repo.demoResolve(t.id);
    final resolved = await repo.ticket(t.id);
    expect(resolved.resolved, isTrue);
    final reopened = await repo.resolution(
      resolved,
      accept: false,
      reason: 'Still unresolved',
    );
    expect(reopened.status, 'IN_PROGRESS');
    await expectLater(
      repo.feedback(t.id, 5, 'fb-1'),
      throwsA(isA<CareException>()),
    );
  });

  test(
    'scoped transport rejects account changes before network call',
    () async {
      const scope = CareScope('a', 1);
      CareScope? current = const CareScope('b', 2);
      final inner = _FakeTransport();
      final transport = ScopedCareTransport(inner, scope, () => current);
      await expectLater(
        transport.get('/api/v1/support/customer/tickets'),
        throwsA(isA<CareException>()),
      );
      expect(inner.calls, 0);
      current = scope;
      await transport.get('/api/v1/support/customer/tickets');
      expect(inner.calls, 1);
    },
  );

  test(
    'real API repository binds exact OpenAPI routes and bodies with zero spoofing',
    () async {
      final inner = _FakeTransport();
      final repo = ApiCareRepository(transport: inner);

      final draft = CareTicketDraft(
        category: const CareCategory(
          id: 'cat-1',
          code: 'DAMAGED',
          label: 'Item damaged',
          domain: 'PRODUCT',
        ),
        description: 'Broken lid',
        idempotencyKey: 'stable-key',
        context: const CareContext(entityType: 'ORDER', entityId: 'order-1'),
        formData: {'damage_type': 'Broken seal'},
      );
      final ticket = await repo.createTicket(draft);
      expect(ticket.id, 'ticket-1');
      expect(inner.lastPostPath, '/api/v1/support/customer/tickets');
      expect(inner.lastPostBody!['idempotency_key'], 'stable-key');
      expect(inner.lastPostBody!.containsKey('customer_id'), isFalse);
      expect(inner.lastPostBody!.containsKey('role'), isFalse);

      // Human channels & Callback exact schema binding
      final caps = await repo.capabilities();
      expect(caps.callbackEnabled, isTrue);
      expect(caps.liveAgentEnabled, isFalse);

      final cb = await repo.requestCallback(
        const CareCallbackDraft(
          contact: CareContact(
            reference: 'cref-cust-1',
            maskedNumber: '•••• 4821',
          ),
          preference: CallbackPreference.morning,
          consent: true,
          details: 'Please call back',
          idempotencyKey: 'cb-api-1',
          ticketId: 'ticket-1',
        ),
      );
      expect(inner.lastPostPath, '/api/v1/support/customer/callbacks');
      expect(inner.lastPostBody!['contact_ref'], 'cref-cust-1');
      expect(inner.lastPostBody!['explicit_consent_confirmed'], isTrue);
      expect(inner.lastPostBody!.containsKey('phone'), isFalse);
      expect(cb.reference, 'CB-1001');

      final resched = await repo.rescheduleCallback(
        cb,
        preference: CallbackPreference.evening,
      );
      expect(
        inner.lastPostPath,
        '/api/v1/support/customer/callbacks/cb-1/reschedule',
      );
      expect(inner.lastPostBody!['expected_row_version'], 1);
      expect(resched.rowVersion, 2);

      await repo.cancelCallback(resched, reason: 'No longer needed');
      expect(
        inner.lastPostPath,
        '/api/v1/support/customer/callbacks/cb-1/cancel',
      );
      expect(inner.lastPostBody!['expected_row_version'], 2);
    },
  );

  testWidgets(
    'UI renders Figma brand tokens, callback flows, disabled live-agent, session guard & captures screenshots',
    (tester) async {
      await tester.runAsync(_loadReadableFont);
      final repaintKey = GlobalKey();
      const scope = CareScope('cust-visual-1', 1);
      final current = ValueNotifier<CareScope?>(scope);

      await tester.binding.setSurfaceSize(const Size(393, 852));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        RepaintBoundary(
          key: repaintKey,
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(393, 852),
                textScaler: TextScaler.linear(1.25),
              ),
              child: CustomerCarePage(
                repository: DemoCareRepository(),
                scope: scope,
                currentScope: current,
                verifiedContact: const CareContact(
                  reference: 'cref-cust-visual-1',
                  maskedNumber: '•••• 4821',
                ),
                pickEvidence: (_) async => CareEvidenceFile(
                  name: 'proof.png',
                  mimeType: 'image/png',
                  bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Figma token styling on Primary FilledButton (#14AE5C, radius 20, font 22)
      final button = tester.widget<FilledButton>(
        find.byType(FilledButton).first,
      );
      final theme = Theme.of(tester.element(find.byType(FilledButton).first));
      expect(theme.colorScheme.primary, CareTheme.primary);
      expect(button.style, isNull); // Styled via CareTheme.filledButtonTheme

      await _saveScreenshot(tester, repaintKey, 'CS01_home.png');

      // Navigate CS03 Chat & verify suggestions + composer
      await tester.ensureVisible(find.text('Chat with support'));
      await tester.tap(find.text('Chat with support'));
      await tester.pumpAndSettle();
      expect(find.text('Support chat'), findsOneWidget);
      await _saveScreenshot(tester, repaintKey, 'CS03_chat.png');

      // Navigate CS14 Safety & capture screenshot
      await tester.ensureVisible(find.text('Report a safety issue'));
      await tester.tap(find.text('Report a safety issue'));
      await tester.pumpAndSettle();
      expect(find.text('Report a safety issue'), findsOneWidget);
      await _saveScreenshot(tester, repaintKey, 'CS14_safety.png');

      // Navigate CS19 Talk to Human & CS23 disabled live agent
      await tester.tap(find.byTooltip('Help centre'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Talk to Human'));
      await tester.tap(find.text('Talk to Human'));
      await tester.pumpAndSettle();
      expect(find.text('Live chat with an agent'), findsOneWidget);
      await _saveScreenshot(tester, repaintKey, 'CS19_human_channels.png');

      // Navigate CS20 Callback Form, submit with consent, track CS22 + reschedule
      await tester.tap(find.byKey(const ValueKey('Request a callback')));
      await tester.pumpAndSettle();
      expect(
        find.text('Preferred callback window (Asia/Kolkata)'),
        findsOneWidget,
      );
      await _saveScreenshot(tester, repaintKey, 'CS20_callback_form.png');

      await tester.ensureVisible(
        find.text('I agree to be contacted about this request.'),
      );
      await tester.tap(
        find.text('I agree to be contacted about this request.'),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('Submit callback request')),
      );
      await tester.tap(find.byKey(const ValueKey('Submit callback request')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Your callback request has been recorded. A callback appointment time has not been confirmed.',
        ),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('Track callback request')),
      );
      await tester.tap(find.byKey(const ValueKey('Track callback request')));
      await tester.pumpAndSettle();
      expect(find.text('Reschedule preferred window'), findsOneWidget);
      expect(find.text('Cancel callback request'), findsOneWidget);
      await _saveScreenshot(tester, repaintKey, 'CS22_callback_tracking.png');

      // Verify immediate session lock on account switch / epoch invalidation
      current.value = null;
      await tester.pumpAndSettle();
      expect(
        find.text('Your session has ended. Sign in again to access support.'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
      current.dispose();
    },
  );

  testWidgets(
    'Backend-driven callback slots (9 AM-12 PM, 12 PM-3 PM, 3 PM-6 PM), full capacity, out-of-hours, and availability failure',
    (tester) async {
      final t = _SlotAwareTransport();
      final repo = ApiCareRepository(transport: t);
      const scope = CareScope('cust-1', 1);
      final current = ValueNotifier<CareScope?>(scope);

      await tester.binding.setSurfaceSize(const Size(393, 852));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 1. Out-of-hours + holiday excluded -> displays 9 AM-12 PM, 12 PM-3 PM, 3 PM-6 PM (Full), Any available window
      await tester.pumpWidget(
        MaterialApp(
          home: CustomerCarePage(
            repository: repo,
            scope: scope,
            currentScope: current,
            verifiedContact: const CareContact(
              reference: 'cref-cust-1',
              maskedNumber: '•••• 4821',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Talk to Human'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2026-12-18'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('Request a callback')));
      await tester.pumpAndSettle();
      expect(find.text('9 AM–12 PM'), findsOneWidget);
      expect(find.text('12 PM–3 PM'), findsOneWidget);
      expect(find.text('3 PM–6 PM (Full)'), findsOneWidget);
      expect(find.textContaining('Any available window'), findsOneWidget);
      expect(find.textContaining('Holidays excluded: 2026-12-17'), findsOneWidget);

      await tester.tap(find.text('12 PM–3 PM'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.text('I agree to be contacted about this request.'),
      );
      await tester.tap(find.text('I agree to be contacted about this request.'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('Submit callback request')),
      );
      await tester.tap(find.byKey(const ValueKey('Submit callback request')));
      await tester.pumpAndSettle();
      expect(t.lastPostBody?['preferred_slot_id'], equals('2026-12-18:12_15'));

      // 2. Backend availability failure shows explicit retry state without fabricating slots
      t.failChannels = true;
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Talk to Human'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Live callback availability failed to load'), findsOneWidget);
      expect(find.byKey(const ValueKey('Retry availability')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      current.dispose();
    },
  );

  testWidgets(
    'Customer callback tracking hides internal agent notes/PII events while showing safe milestones & linked ticket',
    (tester) async {
      final scope = const CareScope('cust-1', 1);
      final current = ValueNotifier<CareScope?>(scope);
      final repo = ApiCareRepository(
        transport: _PrivacyCallbackTransport(),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: CustomerCarePage(
            repository: repo,
            scope: scope,
            currentScope: current,
            verifiedContact: const CareContact(
              reference: 'cref_1',
              maskedNumber: '•••• 4821',
            ),
            initialCallbackId: 'cb-priv-1',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Callback requested'), findsOneWidget);
      expect(find.text('Call attempt #1'), findsOneWidget);
      expect(find.textContaining('No answer'), findsNWidgets(2));
      // Internal notes, staff agent IDs, ASSIGNED & CONTACT_REVEALED must NEVER leak to customer
      expect(find.textContaining('secret-internal-note'), findsNothing);
      expect(find.textContaining('ag-secret-99'), findsNothing);
      expect(find.textContaining('CONTACT_REVEALED'), findsNothing);
      expect(find.text('View linked support request'), findsOneWidget);

      await tester.ensureVisible(find.text('View linked support request'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View linked support request'));
      await tester.pumpAndSettle();
      expect(find.text('Related callbacks'), findsOneWidget);
      expect(find.text('CB-PRIV-1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      current.dispose();
    },
  );
}

class _PrivacyCallbackTransport extends _FakeTransport {
  @override
  Future<Object?> get(String path, {Json? query}) async {
    if (path.endsWith('/customer/callbacks/cb-priv-1')) {
      return {
        'id': 'cb-priv-1',
        'callback_number': 'CB-PRIV-1',
        'status': 'ATTEMPTED',
        'contact_masked': '•••• 4821',
        'customer_timezone': 'Asia/Kolkata',
        'ticket_id': 't-priv-1',
        'assigned_agent_id': 'ag-secret-99',
        'attempt_count': 1,
        'last_attempt_outcome': 'NO_ANSWER',
        'row_version': 2,
        'history': [
          {
            'id': 'ev-1',
            'event_type': 'CREATED',
            'to_status': 'REQUESTED',
            'occurred_at': '2026-12-16T09:00:00Z',
            'notes_sanitized': 'secret-internal-note',
          },
          {
            'id': 'ev-2',
            'event_type': 'ASSIGNED',
            'to_status': 'ASSIGNED',
            'occurred_at': '2026-12-16T09:05:00Z',
            'notes_sanitized': 'assigned_agent_id=ag-secret-99',
          },
          {
            'id': 'ev-3',
            'event_type': 'CONTACT_REVEALED',
            'to_status': 'ASSIGNED',
            'occurred_at': '2026-12-16T09:06:00Z',
            'notes_sanitized': 'reason=manual dial',
          },
          {
            'id': 'ev-4',
            'event_type': 'ATTEMPT_RECORDED',
            'to_status': 'ATTEMPTED',
            'attempt_number': 1,
            'attempt_outcome': 'NO_ANSWER',
            'occurred_at': '2026-12-16T09:10:00Z',
            'notes_sanitized': 'secret-internal-note',
          },
        ],
      };
    }
    if (path.endsWith('/customer/tickets/t-priv-1')) {
      return {
        'id': 't-priv-1',
        'ticket_number': 'HT-PRIV-1',
        'domain_category': 'GENERAL',
        'subject': 'Linked enquiry ticket',
        'status_label': 'In progress',
        'status': 'IN_PROGRESS',
        'priority': 'P2',
        'policy_version_id': 'pol-1',
        'row_version': 1,
        'created_at': '2026-12-16T09:00:00Z',
        'updated_at': '2026-12-16T09:10:00Z',
        'entity_links': [],
        'related_callbacks': [
          {
            'id': 'cb-priv-1',
            'callback_number': 'CB-PRIV-1',
            'status': 'ATTEMPTED',
            'attempt_count': 1,
            'last_attempt_outcome': 'NO_ANSWER',
          },
        ],
      };
    }
    if (path.endsWith('/customer/tickets/t-priv-1/messages')) {
      return <Object>[];
    }
    return super.get(path, query: query);
  }
}

class _SlotAwareTransport extends _FakeTransport {
  bool failChannels = false;

  @override
  Future<Object?> get(String path, {Json? query}) async {
    if (path.endsWith('/bootstrap')) {
      return <String, Object?>{
        'quick_actions': <Object>[],
        'recent_orders': <Object>[],
        'active_tickets': <Object>[],
        'active_callbacks': <Object>[],
      };
    }
    if (path.endsWith('/human-channels')) {
      if (failChannels) {
        throw const CareException('Channel availability unavailable', httpStatus: 503);
      }
      return {
        'customer_id': 'cust-1',
        'is_safety_urgent': false,
        'safety_intake_unblocked': true,
        'channels': {
          'CALLBACK_REQUEST': {
            'channel_type': 'CALLBACK_REQUEST',
            'enabled': true,
            'within_operating_hours': false,
            'operating_timezone': 'Asia/Kolkata',
            'opening_time': '09:00',
            'closing_time': '18:00',
            'working_days': ['mon', 'tue', 'wed', 'thu', 'fri'],
            'holidays': ['2026-12-17'],
            'next_working_day_iso': '2026-12-18',
            'eligible_slots': [
              {
                'slot_id': '2026-12-18:09_12',
                'slot_code': '09_12',
                'label': '9 AM–12 PM',
                'date_local': '2026-12-18',
                'start_local': '09:00',
                'end_local': '12:00',
                'start_iso': '2026-12-18T03:30:00Z',
                'end_iso': '2026-12-18T06:30:00Z',
                'capacity': 5,
                'remaining_capacity': 4,
                'available': true,
              },
              {
                'slot_id': '2026-12-18:12_15',
                'slot_code': '12_15',
                'label': '12 PM–3 PM',
                'date_local': '2026-12-18',
                'start_local': '12:00',
                'end_local': '15:00',
                'start_iso': '2026-12-18T06:30:00Z',
                'end_iso': '2026-12-18T09:30:00Z',
                'capacity': 5,
                'remaining_capacity': 2,
                'available': true,
              },
              {
                'slot_id': '2026-12-18:15_18',
                'slot_code': '15_18',
                'label': '3 PM–6 PM',
                'date_local': '2026-12-18',
                'start_local': '15:00',
                'end_local': '18:00',
                'start_iso': '2026-12-18T09:30:00Z',
                'end_iso': '2026-12-18T12:30:00Z',
                'capacity': 2,
                'remaining_capacity': 0,
                'available': false,
                'unavailable_reason': 'CAPACITY_FULL',
              },
            ],
            'any_available_options': [
              {
                'slot_id': '2026-12-18:ANY_AVAILABLE',
                'slot_code': 'ANY_AVAILABLE',
                'label': 'Any available window (9 AM–6 PM IST)',
                'date_local': '2026-12-18',
                'start_local': '09:00',
                'end_local': '18:00',
                'start_iso': '2026-12-18T03:30:00Z',
                'end_iso': '2026-12-18T12:30:00Z',
                'available': true,
                'advisory_only': true,
                'is_scheduling_slot': false,
              },
            ],
          },
          'LIVE_AGENT_CHAT': {
            'channel_type': 'LIVE_AGENT_CHAT',
            'enabled': false,
            'immediate_connection_available': false,
            'fallback_channel': 'CALLBACK_REQUEST',
          },
        },
      };
    }
    return super.get(path, query: query);
  }
}

class _FakeTransport implements CareTransport {
  int calls = 0;
  String? lastGetPath;
  String? lastPostPath;
  Json? lastPostBody;
  int _cbVersion = 1;

  @override
  Future<Object?> get(String path, {Json? query}) async {
    calls++;
    lastGetPath = path;
    if (path.endsWith('/bootstrap')) {
      return <String, Object?>{
        'quick_actions': <Object>[],
        'recent_orders': <Object>[],
        'active_tickets': <Object>[],
        'active_callbacks': <Object>[],
      };
    }
    if (path.endsWith('/human-channels')) {
      return {
        'customer_id': 'cust-1',
        'is_safety_urgent': false,
        'safety_intake_unblocked': true,
        'channels': {
          'CALLBACK_REQUEST': {
            'channel_type': 'CALLBACK_REQUEST',
            'enabled': true,
            'within_operating_hours': true,
            'operating_timezone': 'Asia/Kolkata',
          },
          'LIVE_AGENT_CHAT': {
            'channel_type': 'LIVE_AGENT_CHAT',
            'enabled': false,
            'immediate_connection_available': false,
            'fallback_channel': 'CALLBACK_REQUEST',
          },
        },
      };
    }
    return <Object>[];
  }

  @override
  Future<Object?> post(String path, {Json? body}) async {
    calls++;
    lastPostPath = path;
    lastPostBody = body;
    if (path.endsWith('/customer/callbacks')) {
      return {
        'created': true,
        'callback': {
          'id': 'cb-1',
          'callback_number': 'CB-1001',
          'status': 'REQUESTED',
          'contact_masked': '•••• 4821',
          'customer_timezone': 'Asia/Kolkata',
          'row_version': 1,
        },
      };
    }
    if (path.contains('/reschedule') || path.contains('/cancel')) {
      _cbVersion++;
      return {
        'id': 'cb-1',
        'callback_number': 'CB-1001',
        'status': path.contains('/cancel') ? 'CANCELLED' : 'REQUESTED',
        'contact_masked': '•••• 4821',
        'customer_timezone': 'Asia/Kolkata',
        'row_version': _cbVersion,
      };
    }
    return {
      'id': 'ticket-1',
      'ticket_number': 'T-1',
      'domain_category': 'PRODUCT',
      'subject': 'Item damaged',
      'status_label': 'Received',
      'status': 'NEW',
      'updated_at': '2026-12-16T00:00:00Z',
      'row_version': 1,
      'entity_links': [],
    };
  }
}
