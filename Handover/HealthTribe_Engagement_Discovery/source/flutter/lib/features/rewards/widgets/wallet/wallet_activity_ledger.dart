import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_transaction.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';

/// Paginated ledger of wallet coin transactions.
class WalletActivityLedger extends StatelessWidget {
  const WalletActivityLedger({
    super.key,
    required this.page,
    required this.onPage,
  });

  final WalletActivityPage? page;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    final data = page;
    if (data == null || data.items.isEmpty && data.offset == 0) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text('No wallet activity yet.', style: clubWalletBody),
      );
    }
    return Column(
      children: [
        for (var i = 0; i < data.items.length; i++) ...[
          if (i > 0) const Divider(color: clubWalletBorder, height: 1),
          _ActivityTile(transaction: data.items[i]),
        ],
        if (data.offset > 0 || data.offset + data.limit < data.total)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: data.offset <= 0
                    ? null
                    : () => onPage(math.max(0, data.offset - data.limit)),
                child: const Text('Previous'),
              ),
              TextButton(
                onPressed: data.offset + data.limit >= data.total
                    ? null
                    : () => onPage(data.offset + data.limit),
                child: const Text('Next'),
              ),
            ],
          ),
      ],
    );
  }
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({required this.transaction});

  final WalletTransaction transaction;

  @override
  Widget build(BuildContext context) {
    final value = transaction.amount;
    final date = transaction.createdAt?.toLocal();
    final now = DateTime.now();
    final elapsed = date == null
        ? null
        : DateTime.utc(
            now.year,
            now.month,
            now.day,
          ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
    final when = switch (elapsed) {
      0 => 'Today',
      1 => 'Yesterday',
      final int days when days > 1 && days < 7 => '$days days ago',
      _ =>
        date == null
            ? ''
            : MaterialLocalizations.of(context).formatMediumDate(date),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        value < 0 ? Icons.north_east_rounded : Icons.south_west_rounded,
        size: 18,
        color: value < 0 ? clubWalletMuted : clubWalletEmerald,
      ),
      title: Text(
        transaction.description?.isNotEmpty == true
            ? transaction.description!
            : transaction.type.replaceAll('_', ' '),
        style: const TextStyle(
          color: clubWalletInk,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: when.isEmpty ? null : Text(when, style: clubWalletBody),
      trailing: Text(
        '${value > 0 ? '+' : ''}${coinNumber(value)}',
        semanticsLabel:
            '${value > 0 ? '+' : ''}${coinNumber(value)} ${transaction.unit} coins',
        style: TextStyle(
          color: value > 0 ? clubWalletEmerald : clubWalletInk,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
