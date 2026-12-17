class WalletTransaction {
  const WalletTransaction({
    required this.description,
    required this.type,
    required this.amount,
    required this.unit,
    required this.createdAt,
  });

  factory WalletTransaction.fromJson(Map<String, dynamic> json) {
    final denomination = json['coin_denomination'];
    final denominationAmount = json['denomination_amount'] as int?;
    final hasDenomination =
        (denomination == 'GOLD' || denomination == 'SILVER') &&
        denominationAmount != null;
    return WalletTransaction(
      description: (json['description'] as String?)?.trim(),
      type: json['transaction_type'] as String,
      amount: hasDenomination
          ? denominationAmount
          : json['amount_silver'] as int,
      unit: hasDenomination
          ? (denomination == 'GOLD' ? 'Gold' : 'Silver')
          : 'Silver equivalent',
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? ''),
    );
  }

  final String? description;
  final String type;
  final int amount;
  final String unit;
  final DateTime? createdAt;
}

class WalletActivityPage {
  const WalletActivityPage({
    required this.items,
    required this.total,
    required this.limit,
    required this.offset,
  });

  factory WalletActivityPage.fromJson(Map<String, dynamic> json) {
    return WalletActivityPage(
      items: [
        for (final item in json['items'] as List)
          WalletTransaction.fromJson(item as Map<String, dynamic>),
      ],
      total: json['total'] as int,
      limit: json['limit'] as int,
      offset: json['offset'] as int,
    );
  }

  final List<WalletTransaction> items;
  final int total;
  final int limit;
  final int offset;
}

enum WalletActivityFilter {
  all(null, 'All'),
  earned('IN', 'Earned'),
  spent('OUT', 'Spent');

  const WalletActivityFilter(this.apiValue, this.label);
  final String? apiValue;
  final String label;
}
