import 'wallet_balance.dart';

class WalletConversionOptions {
  const WalletConversionOptions({
    required this.available,
    required this.rate,
    required this.minimum,
    required this.maximum,
    this.message,
    this.currencyVersion,
    this.policyVersion,
  });

  factory WalletConversionOptions.fromJson(Map<String, dynamic> json) =>
      WalletConversionOptions(
        available: json['available'] == true,
        rate: json['rate'] as int,
        minimum: json['minimum'] as int,
        maximum: json['maximum'] as int,
        message: json['message'] as String?,
        currencyVersion: json['currency_version'] as int?,
        policyVersion: json['policy_version'] as int?,
      );

  final bool available;
  final int rate, minimum, maximum;
  final String? message;
  final int? currencyVersion, policyVersion;

  int snap(num amount) {
    if (!available || rate <= 0) return 0;
    if (amount <= 0 || maximum <= 0 || maximum < minimum) return 0;
    return ((amount / rate).floor() * rate).clamp(minimum, maximum);
  }
}

class WalletConversionRequest {
  const WalletConversionRequest({
    required this.id,
    required this.silver,
    required this.gold,
    required this.rate,
    required this.currencyVersion,
    required this.policyVersion,
  });

  factory WalletConversionRequest.fromQuote(
    String id,
    Map<String, dynamic> quote,
  ) => WalletConversionRequest(
    id: id,
    silver: quote['source_amount'] as int,
    gold: quote['destination_amount'] as int,
    rate: quote['silver_per_gold_snapshot'] as int,
    currencyVersion: quote['currency_config_version'] as int,
    policyVersion: quote['conversion_policy_version'] as int,
  );

  final String id;
  final int silver, gold, rate, currencyVersion, policyVersion;

  Map<String, dynamic> toJson() => {
    'idempotency_key': id,
    'source_amount': silver,
    'destination_amount': gold,
    'silver_per_gold_snapshot': rate,
    'currency_config_version': currencyVersion,
    'conversion_policy_version': policyVersion,
  };

  Map<String, dynamic> executeBody(String account) => {
    'expected_account': account,
    'source_amount': silver,
    'expected_currency_config_version': currencyVersion,
    'expected_conversion_policy_version': policyVersion,
    'idempotency_key': id,
  };
}

class WalletConversionReceipt {
  const WalletConversionReceipt({
    required this.silver,
    required this.gold,
    required this.balance,
  });

  factory WalletConversionReceipt.fromJson(
    Map<String, dynamic> json,
    WalletConversionRequest request,
  ) {
    final conversion = json['conversion'] as Map<String, dynamic>;
    if (conversion['status'] != 'COMPLETED' ||
        conversion['idempotency_key'] != request.id ||
        conversion['source_amount'] != request.silver ||
        conversion['destination_amount'] != request.gold) {
      throw const FormatException('Unexpected conversion receipt.');
    }
    return WalletConversionReceipt(
      silver: request.silver,
      gold: request.gold,
      balance: WalletBalance.fromJson(json['wallet'] as Map<String, dynamic>),
    );
  }

  final int silver, gold;
  final WalletBalance balance;
}
