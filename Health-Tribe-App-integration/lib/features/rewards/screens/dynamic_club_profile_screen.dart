import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/rewards/models/club_dynamic_challenge.dart';
import 'package:health_tribe_app/features/rewards/providers/club_progress_controller.dart';
import 'package:health_tribe_app/features/rewards/widgets/universal_reward_claim_dialog.dart';

/// Dynamic Health Tribe Club Profile & Challenges screen driven by
/// [ClubProgressController] and [ClubLifecycleSnapshot].
class DynamicClubProfileScreen extends StatefulWidget {
  final ClubProgressController controller;
  final VoidCallback onRetryFetch;
  final ValueChanged<DynamicClubChallenge> onNavigateToAction;
  final VoidCallback onOpenSilverWallet;
  final VoidCallback onOpenGoldWallet;
  final Future<bool> Function(String challengeId, String idempotencyKey)
      onServerClaim;
  final VoidCallback? onConvertToGold;

  const DynamicClubProfileScreen({
    super.key,
    required this.controller,
    required this.onRetryFetch,
    required this.onNavigateToAction,
    required this.onOpenSilverWallet,
    required this.onOpenGoldWallet,
    required this.onServerClaim,
    this.onConvertToGold,
  });

  @override
  State<DynamicClubProfileScreen> createState() =>
      _DynamicClubProfileScreenState();
}

class _DynamicClubProfileScreenState extends State<DynamicClubProfileScreen> {
  bool _isExpanded = true;

  static const Color _bgCanvas = Color(0xFF141519);
  static const Color _cardSurface = Color(0xFF1E2026);
  static const Color _cardInset = Color(0xFF16181D);
  static const Color _borderSubtle = Color(0xFF2D3039);
  static const Color _textPrimary = Color(0xFFF5F7FA);
  static const Color _textSecondary = Color(0xFF9CA3AF);
  static const Color _textMuted = Color(0xFF6B7280);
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
    stops: [0.0, 0.28, 0.55, 0.80, 1.0],
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final snap = widget.controller.snapshot;

        return Scaffold(
          backgroundColor: _bgCanvas,
          appBar: AppBar(
            backgroundColor: _bgCanvas,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: _textPrimary,
                size: 18,
              ),
              onPressed: () => Navigator.maybePop(context),
            ),
            title: const Text(
              'Profile',
              style: TextStyle(
                color: _textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          body: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // GUARDRAIL 1: Pending claim banner ONLY appears when verifiedPendingSilver > 0 and no API error.
                if (!widget.controller.hasError &&
                    snap.verifiedPendingSilver > 0) ...[
                  _buildVerifiedPendingBanner(snap),
                  const SizedBox(height: 14),
                ],

                _buildHeroSilverCard(),
                const SizedBox(height: 14),
                _buildBalancesCard(),
                const SizedBox(height: 14),

                // GUARDRAIL 2: On error, show clean Retry card instead of fake Completed pills.
                if (widget.controller.hasError)
                  _buildErrorRetryCard()
                else
                  _buildDynamicChallengesCard(snap),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildVerifiedPendingBanner(ClubLifecycleSnapshot snap) {
    final firstClaimable = snap.claimableOnly.first;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF454A57)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: _brushedSilverGradient,
            ),
            child: const Icon(
              Icons.workspace_premium_rounded,
              color: Color(0xFF1F2937),
              size: 17,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '+${snap.verifiedPendingSilver} Silver Coins ready to claim',
              style: const TextStyle(
                color: _textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          GestureDetector(
            onTap: () => _openClaimModalForChallenge(firstClaimable, snap),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                gradient: _brushedSilverGradient,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'Claim',
                style: TextStyle(
                  color: Color(0xFF111827),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorRetryCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borderSubtle),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            color: _textSecondary,
            size: 28,
          ),
          const SizedBox(height: 10),
          const Text(
            'Unable to verify challenge progress',
            style: TextStyle(
              color: _textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.controller.errorMessage ??
                'Check your connection and retry.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: _textSecondary, fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: widget.onRetryFetch,
            style: OutlinedButton.styleFrom(
              foregroundColor: _textPrimary,
              side: const BorderSide(color: _borderSubtle),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 17),
            label: const Text('Retry progress'),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroSilverCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: _brushedSilverGradient,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'HEALTH TRIBE CLUB',
                style: TextStyle(
                  color: Color(0xFF374151),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.3,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'ACTIVE',
                  style: TextStyle(
                    color: Color(0xFF1F2937),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'Silver',
            style: TextStyle(
              color: Color(0xFF111827),
              fontSize: 34,
              fontWeight: FontWeight.w800,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Your healthy habits. A little more rewarding.',
            style: TextStyle(
              color: Color(0xFF374151),
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBalancesCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borderSubtle),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'LIFETIME EARNINGS',
                style: TextStyle(
                  color: _textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              Text(
                '₹${widget.controller.lifetimeEarningsInr.toStringAsFixed(0)}',
                style: const TextStyle(
                  color: _textPrimary,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Divider(color: _borderSubtle, height: 1),
          ),
          _buildWalletRow(
            label: 'SILVER COINS BALANCE',
            amount: '${widget.controller.silverBalance}',
            colors: const [
              Color(0xFFF3F4F6),
              Color(0xFF9CA3AF),
              Color(0xFFE5E7EB),
            ],
            iconColor: const Color(0xFF1F2937),
            onTap: widget.onOpenSilverWallet,
          ),
          const SizedBox(height: 16),
          _buildWalletRow(
            label: 'GOLD COINS BALANCE',
            amount: '${widget.controller.goldBalance}',
            colors: const [
              Color(0xFFFDE68A),
              Color(0xFFD97706),
              Color(0xFFFBBF24),
            ],
            iconColor: const Color(0xFF451A03),
            onTap: widget.onOpenGoldWallet,
          ),
        ],
      ),
    );
  }

  Widget _buildWalletRow({
    required String label,
    required String amount,
    required List<Color> colors,
    required Color iconColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: colors),
            ),
            child: Icon(
              Icons.workspace_premium_rounded,
              color: iconColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: _textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.9,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  amount,
                  style: const TextStyle(
                    color: _textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.chevron_right_rounded,
            color: _textSecondary,
            size: 22,
          ),
        ],
      ),
    );
  }

  Widget _buildDynamicChallengesCard(ClubLifecycleSnapshot snap) {
    final earnedPct = (snap.badgeProgressRatio * 100).round();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _isExpanded = !_isExpanded),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'COLLECT YOUR SMALL WINS',
                      style: TextStyle(
                        color: _textSecondary,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Challenges & badges',
                      style: TextStyle(
                        color: _textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Icon(
                  _isExpanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  color: _textSecondary,
                  size: 26,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Synced 3-Bucket Counters (Available + Completed + Locked == Total)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: _cardInset,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _borderSubtle),
            ),
            child: Row(
              children: [
                _buildStatCell('${snap.available.length}', 'Available'),
                Container(width: 1, height: 28, color: _borderSubtle),
                _buildStatCell('${snap.completed.length}', 'Completed'),
                Container(width: 1, height: 28, color: _borderSubtle),
                _buildStatCell('${snap.locked.length}', 'Locked'),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Synced Progress Bar
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${snap.earnedBadges} of ${snap.totalBadges} badges earned',
                style: const TextStyle(color: _textSecondary, fontSize: 12),
              ),
              Text(
                '$earnedPct%',
                style: const TextStyle(
                  color: _textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: snap.badgeProgressRatio,
              minHeight: 5,
              backgroundColor: _cardInset,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(Color(0xFFD5D9E0)),
            ),
          ),

          if (_isExpanded) ...[
            const SizedBox(height: 20),

            _buildSectionLabel(
              'Available now',
              snap.available.length.toString().padLeft(2, '0'),
            ),
            const SizedBox(height: 10),
            if (snap.available.isEmpty)
              _buildEmptyBucketPlaceholder('All available challenges completed!')
            else
              ...snap.available.map(
                (challenge) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _buildAvailableChallengeTile(challenge, snap),
                ),
              ),

            const SizedBox(height: 14),

            _buildSectionLabel(
              'Completed',
              snap.completed.length.toString().padLeft(2, '0'),
            ),
            const SizedBox(height: 10),
            if (snap.completed.isEmpty)
              _buildEmptyBucketPlaceholder('No badges completed yet')
            else
              Wrap(
                spacing: 12,
                runSpacing: 14,
                children: snap.completed
                    .map((c) => _buildCompletedBadgeChip(c))
                    .toList(),
              ),

            const SizedBox(height: 18),

            if (snap.locked.isNotEmpty) ...[
              _buildSectionLabel(
                'Yet to be unlocked',
                snap.locked.length.toString().padLeft(2, '0'),
              ),
              const SizedBox(height: 10),
              ...snap.locked.map(
                (c) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _buildLockedTile(c),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildAvailableChallengeTile(
    DynamicClubChallenge challenge,
    ClubLifecycleSnapshot snap,
  ) {
    final isClaimable = challenge.state == ChallengeLifecycleState.claimable;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _cardInset,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isClaimable ? const Color(0xFF454A57) : _borderSubtle,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: _brushedSilverGradient,
                ),
                child: Icon(
                  challenge.resolvedIcon,
                  color: const Color(0xFF1F2937),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      challenge.title,
                      style: const TextStyle(
                        color: _textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      challenge.subtitle,
                      style: const TextStyle(
                        color: _textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    if (challenge.silverReward > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        '+${challenge.silverReward} Silver Coins',
                        style: const TextStyle(
                          color: _textPrimary,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: challenge.progressRatio,
              minHeight: 4,
              backgroundColor: _cardSurface,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(Color(0xFFD5D9E0)),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                challenge.formattedProgress,
                style: const TextStyle(
                  color: _textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (isClaimable)
                GestureDetector(
                  onTap: () => _openClaimModalForChallenge(challenge, snap),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      gradient: _brushedSilverGradient,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Claim +${challenge.silverReward}',
                      style: const TextStyle(
                        color: Color(0xFF111827),
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                )
              else
                GestureDetector(
                  onTap: () => widget.onNavigateToAction(challenge),
                  child: Row(
                    children: [
                      Text(
                        challenge.ctaLabel,
                        style: const TextStyle(
                          color: _textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: _textPrimary,
                        size: 16,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCompletedBadgeChip(DynamicClubChallenge challenge) {
    return SizedBox(
      width: 78,
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: _brushedSilverGradient,
            ),
            child: Icon(
              challenge.resolvedIcon,
              color: const Color(0xFF1F2937),
              size: 22,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            challenge.title,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: _textPrimary,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (challenge.badgeShortLabel != null)
            Text(
              challenge.badgeShortLabel!,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _textMuted, fontSize: 10),
            ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: _emeraldAccent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              'Claimed',
              style: TextStyle(
                color: _emeraldAccent,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLockedTile(DynamicClubChallenge challenge) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: _cardInset,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderSubtle),
      ),
      child: Row(
        children: [
          const Icon(Icons.lock_outline_rounded, color: _textMuted, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              challenge.title,
              style: const TextStyle(
                color: _textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const Text(
            'Locked',
            style: TextStyle(color: _textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyBucketPlaceholder(String label) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: _cardInset,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderSubtle),
      ),
      child: Center(
        child: Text(
          label,
          style: const TextStyle(color: _textMuted, fontSize: 12),
        ),
      ),
    );
  }

  Widget _buildStatCell(String count, String label) {
    return Expanded(
      child: Column(
        children: [
          Text(
            count,
            style: const TextStyle(
              color: _textPrimary,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(color: _textSecondary, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(String title, String trailingCount) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: _textPrimary,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          trailingCount,
          style: const TextStyle(
            color: _textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  /// Universal Claim Modal used across Profile, Meals, Sync, Streaks, etc.
  Future<void> _openClaimModalForChallenge(
    DynamicClubChallenge challenge,
    ClubLifecycleSnapshot snap,
  ) async {
    await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Claim Reward',
      barrierColor: Colors.black.withValues(alpha: 0.78),
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (ctx, _, _) => Center(
        child: UniversalRewardClaimDialog(
          challenge: challenge,
          currentSilverBalance: widget.controller.silverBalance,
          nextEarnedBadgeCount:
              snap.earnedBadges + (challenge.grantsBadge ? 1 : 0),
          totalBadgeCount: snap.totalBadges,
          onConfirmClaim: () => widget.controller.claimChallenge(
            challengeId: challenge.id,
            onServerClaim: widget.onServerClaim,
          ),
          onConvertToGold: widget.onConvertToGold,
        ),
      ),
    );
  }
}
