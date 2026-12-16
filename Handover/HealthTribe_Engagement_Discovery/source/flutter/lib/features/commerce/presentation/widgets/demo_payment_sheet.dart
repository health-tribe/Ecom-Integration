import 'package:flutter/material.dart';

import '../../data/models/commerce_models.dart';
import '../../data/repositories/demo_commerce_repository.dart';

/// Demo payment sheet used when [DemoCommerceRepository] is active.
Future<void> showDemoPaymentSheet(
  DemoCommerceRepository repository,
  CheckoutSession session, {
  required BuildContext? context,
}) async {
  if (context == null || !context.mounted) return;

  final result = await showModalBottomSheet<CheckoutStatus>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Demo payment',
              style: Theme.of(sheetContext).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            const Text(
              'Choose a preview outcome. The demo does not charge you.',
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(sheetContext, CheckoutStatus.confirmed),
              child: const Text('Simulate successful payment'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () =>
                  Navigator.pop(sheetContext, CheckoutStatus.pending),
              child: const Text('Simulate pending payment'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(sheetContext, CheckoutStatus.failed),
              child: const Text('Simulate failed payment'),
            ),
          ],
        ),
      ),
    ),
  );
  repository.finishDemoPayment(
    session.id,
    result ?? CheckoutStatus.cancelled,
  );
}
