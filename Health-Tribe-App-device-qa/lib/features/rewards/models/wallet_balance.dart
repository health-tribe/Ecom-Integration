/// Balances reported by the signed-in user's wallet endpoint.
class WalletBalance {
  const WalletBalance({
    required this.silver,
    required this.gold,
    required this.hasSeparateBalances,
    this.lifetimeEarnedInr,
    this.silverPerGold,
  });

  factory WalletBalance.fromJson(Map<String, dynamic> json) {
    final split = json['denomination_balances_initialized'] == true;
    return WalletBalance(
      silver: json[split ? 'silver_balance' : 'silver'] as int,
      gold: json[split ? 'gold_balance' : 'gold'] as int,
      hasSeparateBalances: split,
      silverPerGold: json['silver_per_gold'] as int?,
      lifetimeEarnedInr: num.tryParse(
        json['lifetime_earned_value_inr']?.toString() ?? '',
      ),
    );
  }

  final int silver;
  final int gold;
  final bool hasSeparateBalances;
  final num? lifetimeEarnedInr;
  final int? silverPerGold;
}

enum WalletCoin { silver, gold }

class SilverClubMilestones {
  const SilverClubMilestones({
    required this.mealDays,
    required this.activeDays,
    required this.consistencyEarned,
    required this.longestStreak,
  });

  factory SilverClubMilestones.fromJson(Map<String, dynamic> json) {
    return SilverClubMilestones(
      mealDays: json['meal_days'] as int,
      activeDays: json['active_days_28'] as int,
      consistencyEarned: json['consistency_earned'] as bool,
      longestStreak: json['longest_active_streak'] as int,
    );
  }

  final int mealDays;
  final int activeDays;
  final bool consistencyEarned;
  final int longestStreak;
}
