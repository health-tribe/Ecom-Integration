import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/whey_reward_details_page.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/providers/silver_club_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/utils/wallet_navigation.dart';
import 'package:health_tribe_app/features/rewards/widgets/silver_coins_claim_dialog.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/silver_club_wallet_summary.dart';

const _canvas = Color(0xFF141519);
const _slate = Color(0xFF1E2026);
const _inset = Color(0xFF17191E);
const _border = Color(0xFF2D3039);
const _white = Color(0xFFF5F7FA);
const _gray = Color(0xFF9CA3AF);
const _silver = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [
    Color(0xFFF4F6F8),
    Color(0xFFC8CDD5),
    Color(0xFFE8ECF0),
    Color(0xFF9AA2AE),
  ],
  stops: [0, .33, .58, 1],
);
const _heading = TextStyle(
  color: _white,
  fontSize: 19,
  fontWeight: FontWeight.w800,
);
const _body = TextStyle(color: _gray, fontSize: 13, height: 1.35);

typedef SilverProfileTask = ({
  String id,
  String title,
  String badge,
  String detail,
  String reward,
  int coins,
  IconData icon,
  bool completed,
  bool claimed,
  VoidCallback onTap,
});

class SilverClubProfileScreen extends ConsumerStatefulWidget {
  const SilverClubProfileScreen({
    super.key,
    required this.tasks,
    required this.silverActive,
    required this.reward,
    required this.onOpenWallet,
    required this.onContinueMeal,
    required this.onLogMeal,
    required this.onViewReward,
    required this.onSync,
    this.onClaimTask,
  });

  final List<SilverProfileTask> tasks;
  final bool silverActive;
  final ClubWheyReward reward;
  final ValueChanged<WalletCoin> onOpenWallet;
  final VoidCallback onContinueMeal, onLogMeal, onViewReward;
  final FutureOr<void> Function() onSync;
  final Future<bool> Function(String taskId)? onClaimTask;

  @override
  ConsumerState<SilverClubProfileScreen> createState() =>
      _SilverClubProfileScreenState();
}

class _SilverClubProfileScreenState
    extends ConsumerState<SilverClubProfileScreen> {
  bool _expanded = false;

  void _toggle() => setState(() => _expanded = !_expanded);

  void _collectTask(SilverProfileTask task) {
    if (task.claimed || task.coins <= 0) return;
    final balance = ref.read(walletBalanceProvider).asData?.value;
    final account = ref.read(walletAccountProvider);
    if (account == null) return;
    showSilverCoinsClaimPopup(
      context,
      coinsToClaim: task.coins,
      currentSilverBalance: balance?.silver,
      rewardSourceTitle: '${task.title} (${task.badge})',
      onCoinsClaimed: () async {
        if (!mounted || ref.read(walletAccountProvider) != account) return false;
        final claim = widget.onClaimTask;
        if (claim != null) return claim(task.id);
        await widget.onSync();
        return mounted &&
            ref.read(walletAccountProvider) == account &&
            ref.read(silverClubRewardsProvider).credited.contains(task.id);
      },
      onConvertToGold: balance?.hasSeparateBalances != true
          ? null
          : () {
              if (!mounted || ref.read(walletAccountProvider) != account) return;
              final confirmedBalance = ref.read(walletBalanceProvider).asData?.value;
              if (confirmedBalance == null) return;
              unawaited(
                openSilverConversionFlow(
                  context: context,
                  ref: ref,
                  account: account,
                  silverBalance: confirmedBalance.silver,
                ),
              );
            },
    );
  }

  void _viewTarget(SilverClubMilestones? measured) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _slate,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Label('NEXT TIER · CONSISTENT'),
              const SizedBox(height: 8),
              const Text('Keep your momentum.', style: _heading),
              const SizedBox(height: 10),
              const Text(
                'A day counts when you log a meal or sync a positive step count. Reach 8 active days in a rolling 28-day window.',
                style: _body,
              ),
              const SizedBox(height: 14),
              _Progress(
                value: (measured?.activeDays ?? 0) / 8,
                label: measured == null
                    ? 'Progress unavailable'
                    : '${measured.activeDays} of 8 active days',
              ),
              const SizedBox(height: 20),
              _SilverButton(
                'Log a meal',
                onTap: () {
                  Navigator.pop(sheet);
                  widget.onLogMeal();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final progress = ref.watch(silverClubMilestonesProvider);
    return Theme(
      data: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: _canvas,
        colorScheme: const ColorScheme.dark(primary: _white, surface: _slate),
      ),
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: _canvas,
          scrolledUnderElevation: 0,
          centerTitle: false,
          systemOverlayStyle: SystemUiOverlayStyle.light,
          titleSpacing: 0,
          leading: IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: () => Navigator.maybePop(context),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: _white, size: 18),
          ),
          title: const Text('Profile', style: _heading),
        ),
        body: SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: () async {
              await Future.wait([
                Future<void>.sync(widget.onSync),
                ref
                    .refresh(walletBalanceProvider.future)
                    .then<void>((_) {}, onError: (Object _) {}),
                ref
                    .refresh(silverClubMilestonesProvider.future)
                    .then<void>((_) {}, onError: (Object _) {}),
              ]);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _HeroCard(active: widget.silverActive),
                        const SizedBox(height: 18),
                        SilverClubWalletSummary(
                          onOpen: widget.onOpenWallet,
                          onSync: widget.onSync,
                        ),
                        const SizedBox(height: 20),
                        _BadgesCard(
                          tasks: widget.tasks,
                          progress: progress,
                          expanded: _expanded,
                          onToggle: _toggle,
                          onRetry: () =>
                              ref.invalidate(silverClubMilestonesProvider),
                          onMeal: widget.onContinueMeal,
                          onTarget: () => _viewTarget(progress.isLoading ? null : progress.asData?.value),
                          onCollectTask: _collectTask,
                        ),
                        const SizedBox(height: 24),
                        const _Benefits(),
                        const SizedBox(height: 14),
                        _Perk(
                          reward: widget.reward,
                          onTap: widget.onViewReward,
                        ),
                        const SizedBox(height: 22),
                        _NextTier(
                          onTap: () => _viewTarget(progress.isLoading ? null : progress.asData?.value),
                        ),
                        const SizedBox(height: 24),
                        const Center(
                          child: _Label('HEALTHIER HABITS. MORE REWARDING.'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.color = _gray});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: color,
      fontSize: 10,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.2,
    ),
  );
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = _slate,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;

  @override
  Widget build(BuildContext context) => Material(
    color: color,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: const BorderSide(color: _border),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
    decoration: BoxDecoration(
      gradient: _silver,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFC8CDD5)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: _Label('HEALTH TRIBE CLUB', color: Color(0xFF313841)),
            ),
            const SizedBox(width: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: _white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                child: _Label(active ? 'ACTIVE' : 'UNLOCKED', color: _canvas),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Silver',
          style: TextStyle(
            color: _canvas,
            fontSize: 42,
            height: 1,
            fontWeight: FontWeight.w900,
            letterSpacing: -1.8,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Your healthy habits. A little more rewarding.',
          style: TextStyle(
            color: Color(0xFF303641),
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

class _BadgesCard extends StatelessWidget {
  const _BadgesCard({
    required this.tasks,
    required this.progress,
    required this.expanded,
    required this.onToggle,
    required this.onRetry,
    required this.onMeal,
    required this.onTarget,
    required this.onCollectTask,
  });
  final List<SilverProfileTask> tasks;
  final AsyncValue<SilverClubMilestones?> progress;
  final bool expanded;
  final VoidCallback onToggle, onRetry, onMeal, onTarget;
  final ValueChanged<SilverProfileTask> onCollectTask;

  @override
  Widget build(BuildContext context) {
    if (progress.hasError) {
      return _Panel(
        child: Column(
          children: [
            const Icon(Icons.cloud_off_rounded, color: _gray, size: 28),
            const SizedBox(height: 10),
            const Text(
              'Unable to verify challenge progress',
              textAlign: TextAlign.center,
              style: _heading,
            ),
            const SizedBox(height: 4),
            const Text(
              'Check your connection and retry.',
              textAlign: TextAlign.center,
              style: _body,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Retry progress'),
            ),
          ],
        ),
      );
    }
    final m = progress.isLoading ? null : progress.asData?.value;
    final mealDone = (m?.mealDays ?? 0) >= 7;
    final consistent = m?.consistencyEarned ?? false;
    final streak = m?.longestStreak ?? 0;
    final done = <(String, String, IconData, SilverProfileTask?)>[
      for (final task in tasks)
        if (task.claimed) (task.badge, task.detail, task.icon, task),
      if (mealDone)
        ('Meal finisher', '7 days', Icons.emoji_events_outlined, null),
      if (consistent)
        ('Consistent', '8 active days', Icons.calendar_month_outlined, null),
      if (streak >= 14)
        ('14-day streak', 'Milestone', Icons.workspace_premium_outlined, null),
      if (streak >= 30)
        ('30-day streak', 'Milestone', Icons.workspace_premium_outlined, null),
    ];
    final todo = tasks.where((task) => !task.claimed);
    final available =
        todo.length + (m != null && !mealDone ? 1 : 0) + (m != null && !consistent ? 1 : 0);
    final locked = [
      if (streak < 14) '14-day streak',
      if (streak < 30) '30-day streak',
    ];
    final total = tasks.length + 4;
    final ratio = done.length / total;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: expanded,
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onToggle,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 13),
                child: Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _Label('COLLECT YOUR SMALL WINS'),
                          SizedBox(height: 5),
                          Text('Challenges & badges', style: _heading),
                        ],
                      ),
                    ),
                    AnimatedRotation(
                      turns: expanded ? .5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(
                        Icons.expand_more_rounded,
                        color: _white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: _inset,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(
                children: [
                  _stat('$available', 'Available'),
                  _stat('${done.length}', 'Completed'),
                  _stat('${locked.length}', 'Locked'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 13),
          _Progress(
            value: ratio,
            label: progress.isLoading && m == null
                ? 'Loading badge progress'
                : '${done.length} of $total badges earned',
            trailing: '${(ratio * 100).round()}%',
          ),
          if (progress.hasError)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: onRetry,
                child: const Text('Retry progress'),
              ),
            ),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            alignment: Alignment.topCenter,
            curve: Curves.easeInOut,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [
                  for (final child in previous)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ExcludeSemantics(child: child),
                      ),
                    ),
                  if (current != null) current,
                ],
              ),
              child: !expanded
                  ? const SizedBox.shrink(key: ValueKey('collapsed'))
                  : Column(
                      key: const ValueKey('expanded'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 16),
                        if (available > 0) ...[
                          _group(
                            'Available now',
                            trailing: m == null
                                ? null
                                : available.toString().padLeft(2, '0'),
                          ),
                          for (final task in todo)
                            _Challenge(
                              title: task.title,
                              detail: task.completed
                                  ? '${task.badge} · ${task.detail}'
                                  : task.reward,
                              icon: task.icon,
                              coins: task.coins,
                              value: task.completed ? 1.0 : 0.0,
                              progress: task.completed ? '1 of 1' : null,
                              onTap: task.completed
                                  ? () => onCollectTask(task)
                                  : task.onTap,
                              onClaim: task.completed
                                  ? () => onCollectTask(task)
                                  : null,
                            ),
                          if (m != null && !mealDone)
                            _Challenge(
                              title: '7-day meal finisher',
                              detail: 'Log 2 meals a day for 7 days.',
                              icon: Icons.emoji_events_outlined,
                              value: m.mealDays / 7,
                              progress: '${m.mealDays} of 7 days',
                              onTap: onMeal,
                            ),
                          if (m != null && !consistent)
                            _Challenge(
                              title: 'Consistency starter',
                              detail: 'Reach 8 active days in 28 days.',
                              icon: Icons.calendar_month_outlined,
                              value: m.activeDays / 8,
                              progress: '${m.activeDays} of 8 active days',
                              onTap: onTarget,
                            ),
                        ],
                        if (done.isNotEmpty) ...[
                          _group('Completed', checked: true),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final columns =
                                  constraints.maxWidth >= 275 &&
                                      MediaQuery.textScalerOf(context)
                                              .scale(13) <=
                                          18
                                  ? 4
                                  : 2;
                              final width =
                                  (constraints.maxWidth - (columns - 1) * 6) /
                                  columns;
                              return Wrap(
                                spacing: 6,
                                runSpacing: 12,
                                children: [
                                  for (final (name, detail, icon, task) in done)
                                    SizedBox(
                                      width: width,
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap: task != null &&
                                                task.coins > 0 &&
                                                !task.claimed
                                            ? () => onCollectTask(task)
                                            : null,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 4,
                                            horizontal: 2,
                                          ),
                                          child: Column(
                                            children: [
                                              _Medallion(icon),
                                              const SizedBox(height: 5),
                                              Text(
                                                name,
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                  color: _white,
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              Text(
                                                detail,
                                                textAlign: TextAlign.center,
                                                style: const TextStyle(
                                                  color: _gray,
                                                  fontSize: 10,
                                                ),
                                              ),
                                              if (task != null &&
                                                  task.coins > 0) ...[
                                                const SizedBox(height: 5),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 7,
                                                    vertical: 3,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    gradient: task.claimed
                                                        ? null
                                                        : _silver,
                                                    color: task.claimed
                                                        ? const Color(
                                                            0xFF10B981,
                                                          ).withValues(
                                                            alpha: 0.16,
                                                          )
                                                        : null,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    task.claimed
                                                        ? 'Claimed'
                                                        : 'Collect +${task.coins}',
                                                    style: TextStyle(
                                                      color: task.claimed
                                                          ? const Color(
                                                              0xFF10B981,
                                                            )
                                                          : _canvas,
                                                      fontSize: 9.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 14),
                        ],
                        if (m != null && locked.isNotEmpty) ...[
                          _group(
                            'Yet to be unlocked',
                            trailing: locked.length.toString().padLeft(2, '0'),
                          ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var i = 0; i < locked.length; i++) ...[
                                if (i > 0) const SizedBox(width: 8),
                                Expanded(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: _inset,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.lock_outline,
                                            color: _gray,
                                            size: 17,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              '${locked[i]}\nLocked',
                                              style: _body,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'More milestones to work towards.',
                            style: _body,
                          ),
                        ],
                        Center(
                          child: TextButton.icon(
                            onPressed: onToggle,
                            icon: const Icon(Icons.expand_less_rounded),
                            label: const Text('Show less'),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stat(String value, String label) => Expanded(
    child: Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            color: _white,
            fontSize: 23,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _gray, fontSize: 11),
        ),
      ],
    ),
  );

  Widget _group(String title, {String? trailing, bool checked = false}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: _white,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (checked)
              const Icon(
                Icons.check_circle_outline,
                size: 17,
                color: Color(0xFF9FD4BB),
              ),
            if (trailing != null) Text(trailing, style: _body),
          ],
        ),
      );
}

class _Progress extends StatelessWidget {
  const _Progress({required this.value, required this.label, this.trailing});
  final double value;
  final String label;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text(label, style: _body)),
          if (trailing != null)
            Text(
              trailing!,
              style: const TextStyle(
                color: _white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
      const SizedBox(height: 7),
      ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: SizedBox(
          height: 5,
          child: ColoredBox(
            color: const Color(0xFF3A3E49),
            child: FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: value.clamp(0.0, 1.0),
              child: const DecoratedBox(
                decoration: BoxDecoration(gradient: _silver),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _Medallion extends StatelessWidget {
  const _Medallion(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    height: 42,
    width: 42,
    decoration: const BoxDecoration(shape: BoxShape.circle, gradient: _silver),
    child: Icon(icon, color: const Color(0xFF28303A), size: 22),
  );
}

class _Challenge extends StatelessWidget {
  const _Challenge({
    required this.title,
    required this.detail,
    required this.icon,
    required this.onTap,
    this.value = 0,
    this.progress,
    this.coins,
    this.onClaim,
  });
  final String title, detail;
  final IconData icon;
  final VoidCallback onTap;
  final double value;
  final String? progress;
  final int? coins;
  final VoidCallback? onClaim;

  @override
  Widget build(BuildContext context) {
    final canClaim = onClaim != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xFF292D35),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _Medallion(icon),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: _white,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(detail, style: _body),
                        ],
                      ),
                    ),
                    if (canClaim) ...[
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (coins != null && coins! > 0)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Text(
                                '+$coins Coins',
                                style: const TextStyle(
                                  color: _white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          Material(
                            color: Colors.transparent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Ink(
                              decoration: BoxDecoration(
                                gradient: _silver,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: InkWell(
                                onTap: onClaim,
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 7,
                                  ),
                                  child: Text(
                                    'Claim',
                                    style: TextStyle(
                                      color: _canvas,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
                if (progress != null) ...[
                  const SizedBox(height: 9),
                  _Progress(value: value, label: progress!),
                ],
                if (!canClaim) ...[
                  const SizedBox(height: 5),
                  const Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Continue',
                          style: TextStyle(
                            color: _white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: _white,
                          size: 17,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Benefits extends StatelessWidget {
  const _Benefits();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: Text('Your Silver benefits', style: _heading)),
          DecoratedBox(
            decoration: BoxDecoration(
              color: _slate,
              borderRadius: BorderRadius.all(Radius.circular(8)),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 5, horizontal: 8),
              child: _Label('INCLUDED'),
            ),
          ),
        ],
      ),
      SizedBox(height: 12),
      _Panel(
        child: Column(
          children: [
            _Benefit(
              Icons.document_scanner_outlined,
              '1 month of free AI meal tracking',
              'A simpler way to log your meals.',
            ),
            Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(height: 1, color: _border),
            ),
            _Benefit(
              Icons.toll_outlined,
              'Earn XP & Silver Coins',
              'Explore platform-wide offers.',
            ),
          ],
        ),
      ),
    ],
  );
}

class _Benefit extends StatelessWidget {
  const _Benefit(this.icon, this.title, this.detail);
  final IconData icon;
  final String title, detail;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, color: const Color(0xFFD9DFE9), size: 22),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: _white,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(detail, style: _body),
          ],
        ),
      ),
    ],
  );
}

class _Perk extends StatelessWidget {
  const _Perk({required this.reward, required this.onTap});
  final ClubWheyReward reward;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _Panel(
    padding: EdgeInsets.zero,
    child: InkWell(
      key: const ValueKey('silver-whey-perk'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _Label('A LITTLE EXTRA'),
                  const SizedBox(height: 6),
                  const Text('Consistency comes with perks.', style: _heading),
                  const SizedBox(height: 6),
                  Text(
                    'Free whey for the first ${reward.finisherLimit} finishers of the ${reward.days}-day meal challenge.',
                    style: _body,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Image.asset(
              'assets/images/silver_gift_box.png',
              width: 66,
              height: 66,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
            ),
          ],
        ),
      ),
    ),
  );
}

class _NextTier extends StatelessWidget {
  const _NextTier({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: _silver,
      borderRadius: BorderRadius.circular(21),
    ),
    child: Padding(
      padding: const EdgeInsets.all(1),
      child: _Panel(
        color: const Color(0xFF22252C),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _Label('NEXT TIER · CONSISTENT'),
            const SizedBox(height: 8),
            const Text('Keep your momentum.', style: _heading),
            const SizedBox(height: 7),
            const Text(
              'Reach 8 active days in a rolling 28-day window for 3 months of free AI tracking in total.',
              style: _body,
            ),
            const SizedBox(height: 14),
            _SilverButton('View target', onTap: onTap),
          ],
        ),
      ),
    ),
  );
}

class _SilverButton extends StatelessWidget {
  const _SilverButton(this.label, {required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: Ink(
      decoration: const ShapeDecoration(
        gradient: _silver,
        shape: StadiumBorder(),
      ),
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 14),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _canvas,
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
