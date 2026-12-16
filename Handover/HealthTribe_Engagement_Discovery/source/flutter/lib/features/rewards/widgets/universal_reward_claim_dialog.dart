import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health_tribe_app/features/rewards/models/club_dynamic_challenge.dart';

/// Polymorphic claim modal that adapts to any challenge, badge, or coin reward.
class UniversalRewardClaimDialog extends StatefulWidget {
  final DynamicClubChallenge challenge;
  final int currentSilverBalance;
  final int nextEarnedBadgeCount;
  final int totalBadgeCount;
  final Future<bool> Function() onConfirmClaim;
  final VoidCallback? onConvertToGold;

  const UniversalRewardClaimDialog({
    super.key,
    required this.challenge,
    required this.currentSilverBalance,
    required this.nextEarnedBadgeCount,
    required this.totalBadgeCount,
    required this.onConfirmClaim,
    this.onConvertToGold,
  });

  @override
  State<UniversalRewardClaimDialog> createState() =>
      _UniversalRewardClaimDialogState();
}

class _UniversalRewardClaimDialogState
    extends State<UniversalRewardClaimDialog> {
  bool _submitting = false;
  bool _claimed = false;

  static const Color _cardSurface = Color(0xFF1E2026);
  static const Color _cardInset = Color(0xFF16181D);
  static const Color _borderSubtle = Color(0xFF2D3039);
  static const Color _textPrimary = Color(0xFFF5F7FA);
  static const Color _textSecondary = Color(0xFF9CA3AF);
  static const Color _emeraldAccent = Color(0xFF10B981);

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
  );

  Future<void> _submit({bool openConverterAfter = false}) async {
    if (_submitting || _claimed) return;
    setState(() => _submitting = true);
    HapticFeedback.heavyImpact();

    final ok = await widget.onConfirmClaim();
    if (!mounted) return;

    if (ok) {
      setState(() {
        _submitting = false;
        _claimed = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 550));
      if (!mounted) return;
      Navigator.of(context).pop(true);
      if (openConverterAfter) {
        widget.onConvertToGold?.call();
      }
    } else {
      setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final updatedSilver =
        widget.currentSilverBalance + widget.challenge.silverReward;
    final badgePct = widget.totalBadgeCount > 0
        ? ((widget.nextEarnedBadgeCount / widget.totalBadgeCount) * 100)
            .round()
        : 0;

    return Material(
      color: Colors.transparent,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 22),
        constraints: const BoxConstraints(maxWidth: 380),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
        decoration: BoxDecoration(
          color: _cardSurface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF454A57)),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: GestureDetector(
                  onTap: () => Navigator.of(context).pop(false),
                  child: const Icon(
                    Icons.close_rounded,
                    color: _textSecondary,
                    size: 20,
                  ),
                ),
              ),
              Container(
                width: 82,
                height: 82,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: _brushedSilverGradient,
                ),
                child: Icon(
                  widget.challenge.resolvedIcon,
                  color: const Color(0xFF111827),
                  size: 38,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                widget.challenge.grantsBadge
                    ? 'SILVER BADGE & REWARD UNLOCKED'
                    : 'SILVER REWARD UNLOCKED',
                style: const TextStyle(
                  color: _textSecondary,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.challenge.title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _textPrimary,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.challenge.subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _cardInset,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _borderSubtle),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Silver Coin Credit',
                            style: TextStyle(color: _textSecondary, fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '+${widget.challenge.silverReward} Silver Coins',
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                              color: _emeraldAccent,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Divider(color: _borderSubtle, height: 1),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Updated Silver Balance',
                            style: TextStyle(color: _textSecondary, fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '$updatedSilver Silver (≈ ${updatedSilver ~/ 10} Gold)',
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                              color: _textPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (widget.challenge.grantsBadge) ...[
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Divider(color: _borderSubtle, height: 1),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Expanded(
                            child: Text(
                              'Badge Collection',
                              style: TextStyle(
                                color: _textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${widget.nextEarnedBadgeCount} of ${widget.totalBadgeCount} ($badgePct%)',
                              textAlign: TextAlign.end,
                              style: const TextStyle(
                                color: _textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),
              GestureDetector(
                onTap: () => _submit(),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  decoration: BoxDecoration(
                    gradient: _claimed ? null : _brushedSilverGradient,
                    color: _claimed ? _emeraldAccent : null,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: _submitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Color(0xFF111827),
                            ),
                          )
                        : Text(
                            _claimed
                                ? 'Claimed!'
                                : 'Claim +${widget.challenge.silverReward} Silver Coins',
                            style: TextStyle(
                              color: _claimed
                                  ? Colors.white
                                  : const Color(0xFF111827),
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ),
              ),
              if (widget.onConvertToGold != null) ...[
                const SizedBox(height: 10),
                TextButton(
                  onPressed: _submitting
                      ? null
                      : () => _submit(openConverterAfter: true),
                  child: const Text(
                    'Convert to Gold Coins →',
                    style: TextStyle(
                      color: Color(0xFFFBBF24),
                      fontWeight: FontWeight.w700,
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
}
