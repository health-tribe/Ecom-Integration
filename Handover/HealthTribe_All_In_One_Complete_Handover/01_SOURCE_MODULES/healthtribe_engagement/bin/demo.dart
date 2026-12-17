import 'dart:convert';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';

Future<void> main() async {
  final now = DateTime.utc(2026, 12, 16, 4);
  final scheduler = FakeNotificationPort();
  final service = EngagementService(
      store: MemoryStore(),
      notifications: scheduler,
      clock: () => now,
      config: const EngagementConfig(enabled: true));
  await service.activate('demo');
  await service.record(EngagementEvent(
      id: 'open',
      accountId: 'demo',
      type: EventType.appOpened,
      occurredAt: now));
  await service.refresh(DomainSnapshots(
      commerce: Snapshot(
          'demo',
          now,
          CommerceSnapshot(
              cartId: 'c',
              cartRevision: '1',
              itemCount: 1,
              lastCartInteraction: now,
              payment: PaymentState.none,
              orderConfirmed: false,
              unresolvedSupport: false))));
  print(const JsonEncoder.withIndent('  ').convert(await service.inspect()));
}
