import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health_tribe_app/features/rewards/widgets/club_wallet_ui.dart';
import 'package:health_tribe_app/features/rewards/widgets/reward_coin_image.dart';

/// Launches the dark brushed-silver "Claim Silver Coins" modal pop-up.
Future<bool?> showSilverCoinsClaimPopup(
  BuildContext context, {
  required int coinsToClaim,
  int? currentSilverBalance,
  String rewardSourceTitle = 'Completed 7-day meal finisher challenge.',
  String eyebrowLabel = 'TASK REWARD UNLOCKED',
  required FutureOr<bool> Function() onCoinsClaimed,
  VoidCallback? onConvertToGold,
}) {
  return showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Claim Silver Coins',
    barrierColor: const Color(0xFF0A0B0E).withValues(alpha: 0.80),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (context, _, _) => BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
      child: Center(
        child: SilverCoinsClaimDialog(
          coinsToClaim: coinsToClaim,
          currentSilverBalance: currentSilverBalance,
          rewardSourceTitle: rewardSourceTitle,
          eyebrowLabel: eyebrowLabel,
          onCoinsClaimed: onCoinsClaimed,
          onConvertToGold: onConvertToGold,
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutBack,
        reverseCurve: Curves.easeIn,
      );
      return FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.88, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class SilverCoinsClaimDialog extends StatefulWidget {
  const SilverCoinsClaimDialog({
    super.key,
    required this.coinsToClaim,
    this.currentSilverBalance,
    this.rewardSourceTitle = 'Completed 7-day meal finisher challenge.',
    this.eyebrowLabel = 'TASK REWARD UNLOCKED',
    required this.onCoinsClaimed,
    this.onConvertToGold,
  });

  final int coinsToClaim;
  final int? currentSilverBalance;
  final String rewardSourceTitle;
  final String eyebrowLabel;
  final FutureOr<bool> Function() onCoinsClaimed;
  final VoidCallback? onConvertToGold;

  @override
  State<SilverCoinsClaimDialog> createState() => _SilverCoinsClaimDialogState();
}

class _SilverCoinsClaimDialogState extends State<SilverCoinsClaimDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerController;
  bool _isClaiming = false;
  bool _isClaimed = false;
  bool _claimUnconfirmed = false;

  static const Color _cardSurface = clubWalletSlate;
  static const Color _cardInset = clubWalletInset;
  static const Color _borderSubtle = clubWalletBorder;
  static const Color _borderMetallic = Color(0xFF3E424E);
  static const Color _textPrimary = clubWalletInk;
  static const Color _textSecondary = clubWalletMuted;
  static const Color _emeraldAccent = clubWalletEmerald;

  static const LinearGradient _brushedSilverGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFFD5D9E0),
      Color(0xFFF6F8FA),
      Color(0xFFB8BFC9),
      Color(0xFFE5E9EF),
      Color(0xFF9AA2AE),
    ],
    stops: [0.0, 0.28, 0.55, 0.80, 1.0],
  );

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  Future<void> _handleClaim({bool openConverterAfter = false}) async {
    if (_isClaiming || _isClaimed) return;
    HapticFeedback.heavyImpact();
    setState(() {
      _isClaiming = true;
      _claimUnconfirmed = false;
    });
    bool confirmed;
    try {
      confirmed = await widget.onCoinsClaimed();
    } catch (_) {
      confirmed = false;
    }
    if (!mounted) return;
    if (!confirmed) {
      setState(() {
        _isClaiming = false;
        _claimUnconfirmed = true;
      });
      return;
    }
    setState(() {
      _isClaiming = false;
      _isClaimed = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context).pop(true);
    if (openConverterAfter) widget.onConvertToGold?.call();
  }

  @override
  Widget build(BuildContext context) {
    final currentBalance = widget.currentSilverBalance;
    return Material(
      color: Colors.transparent,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 22),
        constraints: const BoxConstraints(maxWidth: 380),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
        decoration: BoxDecoration(
          color: _cardSurface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: _borderMetallic, width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.65),
              blurRadius: 32,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
            Align(
              alignment: Alignment.centerRight,
              child: GestureDetector(
                onTap: () => Navigator.of(context).pop(false),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: _cardInset,
                    shape: BoxShape.circle,
                    border: Border.all(color: _borderSubtle),
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    color: _textSecondary,
                    size: 16,
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 118,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 114,
                    height: 114,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          const Color(0xFFE5E9EF).withValues(alpha: 0.25),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: _shimmerController,
                    builder: (context, child) {
                      final sweep = (_shimmerController.value * 2.4) - 1.2;
                      return Container(
                        width: 86,
                        height: 86,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: _brushedSilverGradient,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.85),
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.45),
                              blurRadius: 14,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        foregroundDecoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment(sweep - 0.5, -1.0),
                            end: Alignment(sweep + 0.5, 1.0),
                            colors: [
                              Colors.white.withValues(alpha: 0.0),
                              Colors.white.withValues(alpha: 0.55),
                              Colors.white.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                        child: child,
                      );
                    },
                    child: Center(
                      child: RewardCoinImage.silver(
                        width: 68,
                        height: 68,
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: clubWalletCanvas,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: _borderMetallic),
                      ),
                      child: const Text(
                        'SILVER COIN REWARD',
                        style: TextStyle(
                          color: _textPrimary,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              widget.eyebrowLabel,
              style: const TextStyle(
                color: _textSecondary,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.3,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '+${coinNumber(widget.coinsToClaim)} Silver Coins',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _textPrimary,
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              widget.rewardSourceTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _textSecondary,
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _cardInset,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _borderSubtle),
              ),
              child: Column(
                children: [
                  if (currentBalance != null) ...[
                    _buildBreakdownRow(
                      label: 'Current Silver Balance',
                      value: coinNumber(currentBalance),
                      valueColor: _textSecondary,
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Divider(color: _borderSubtle, height: 1),
                    ),
                  ],
                  _buildBreakdownRow(
                    label: 'Reward Credit',
                    value: '+${coinNumber(widget.coinsToClaim)} Silver Coins',
                    valueColor: _emeraldAccent,
                    isBold: true,
                  ),
                ],
              ),
            ),
            if (_claimUnconfirmed) ...[
              const SizedBox(height: 12),
              const Text(
                'Could not confirm this reward. Try again.',
                style: TextStyle(color: _textPrimary),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 18),
            Builder(
              builder: (_) {
                final claimButton = AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  decoration: BoxDecoration(
                    gradient: _isClaimed ? null : _brushedSilverGradient,
                    color: _isClaimed ? _emeraldAccent : null,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_isClaiming) ...[
                        const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF111827),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ] else if (_isClaimed) ...[
                        const Icon(
                          Icons.check_circle_rounded,
                          color: Colors.white,
                          size: 19,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        _isClaimed
                            ? 'Added to Wallet!'
                            : 'Claim +${coinNumber(widget.coinsToClaim)} Silver Coins',
                        style: TextStyle(
                          color: _isClaimed
                              ? Colors.white
                              : const Color(0xFF111827),
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                );

                return GestureDetector(
                  onTap: _isClaiming || _isClaimed ? null : () => _handleClaim(),
                  child: claimButton,
                );
              },
            ),
            if (widget.onConvertToGold != null) ...[
              const SizedBox(height: 12),
              GestureDetector(
                onTap: _isClaiming || _isClaimed
                    ? null
                    : () => _handleClaim(openConverterAfter: true),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    'Convert to Gold Coins →',
                    style: TextStyle(
                      color: _textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
          ),
        ),
      ),
    );
  }

  Widget _buildBreakdownRow({
    required String label,
    required String value,
    required Color valueColor,
    bool isBold = false,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: _textSecondary,
            fontSize: 12,
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              color: valueColor,
              fontSize: 12.5,
              fontWeight: isBold ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
