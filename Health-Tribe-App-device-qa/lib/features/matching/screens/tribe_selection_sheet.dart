import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/core/services/tribe_service.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:health_tribe_app/features/matching/screens/tribe_welcome_screen.dart';

class TribeSelectionItem {
  final String title;
  final String subtitle;
  final String? imageAsset;
  final String? svgAsset;
  final String? tribeId;
  final double matchPercentage;
  final int matchRank;
  final bool recommended;

  const TribeSelectionItem({
    required this.title,
    this.subtitle = 'Connect with like minded people',
    this.imageAsset,
    this.svgAsset,
    this.tribeId,
    this.matchPercentage = 0.0,
    this.matchRank = 0,
    this.recommended = false,
  });

  factory TribeSelectionItem.fromMatch(TribeMatch match) {
    return TribeSelectionItem(
      title: match.tribeName,
      subtitle: match.defaultSubtitle,
      svgAsset: match.svgAsset,
      tribeId: match.tribeId,
      matchPercentage: match.matchPercentage,
      matchRank: match.matchRank,
      recommended: match.recommended,
    );
  }
}

class TribeSelectionSheet extends ConsumerStatefulWidget {
  final List<TribeMatch>? tribeMatches;
  final VoidCallback? onExplore;
  final bool isModal;

  const TribeSelectionSheet({
    super.key,
    this.tribeMatches,
    this.onExplore,
    this.isModal = true,
  });

  static Future<void> show(
    BuildContext context, {
    List<TribeMatch>? tribeMatches,
    VoidCallback? onExplore,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.4),
      builder: (_) => TribeSelectionSheet(
        tribeMatches: tribeMatches,
        onExplore: onExplore,
        isModal: true,
      ),
    );
  }

  @override
  ConsumerState<TribeSelectionSheet> createState() => _TribeSelectionSheetState();
}

class _TribeSelectionSheetState extends ConsumerState<TribeSelectionSheet> {
  int _selectedIndex = 0;
  bool _isLoadingMatches = false;
  bool _isJoining = false;
  String? _loadError;
  List<TribeSelectionItem> _tribes = [];
  String? _joinedTribeId;

  static const List<TribeSelectionItem> _fallbackTribes = [
    TribeSelectionItem(
      title: 'Metabolic Rebuilder',
      subtitle: 'Connect with like minded people',
      svgAsset: 'assets/images/MetabolicRebuilder_group_icon.svg',
      tribeId: 'f658835d-8bd7-42f1-9955-5cde6014d91b',
      matchRank: 1,
      recommended: true,
    ),
    TribeSelectionItem(
      title: 'Super Movers',
      subtitle: 'Connect with active movers',
      svgAsset: 'assets/images/supermovers_group_icons.svg',
      tribeId: '3e4ab65c-7086-43f3-ba68-4bacde9d2170',
      matchRank: 2,
    ),
    TribeSelectionItem(
      title: 'Yoga Harmonizer',
      subtitle: 'Connect with mindful practitioners',
      svgAsset: 'assets/images/yogaharmonizer_group_icon.svg',
      tribeId: '64a6423b-8db2-40e4-a1d7-864f9fd5df73',
      matchRank: 3,
    ),
    TribeSelectionItem(
      title: 'Recomp Rebel',
      subtitle: 'Transform body & strength',
      svgAsset: 'assets/images/balance_group_icon.svg',
      tribeId: '06695c3c-7664-4b94-a706-59a8fcb50c07',
      matchRank: 4,
    ),
    TribeSelectionItem(
      title: 'Mystic Hybrids',
      subtitle: 'Holistic performance & endurance',
      svgAsset: 'assets/images/running_group_icon.svg',
      tribeId: 'be8bfd10-2ce5-4fb6-ba19-bdac427a340d',
      matchRank: 5,
    ),
  ];

  @override
  void initState() {
    super.initState();
    if (widget.tribeMatches != null && widget.tribeMatches!.isNotEmpty) {
      _applyMatches(widget.tribeMatches!);
    } else {
      _fetchMatches();
    }
    _checkExistingMembership();
  }

  /// Checks if user already belongs to one of the listed tribes.
  Future<void> _checkExistingMembership() async {
    try {
      // Check local cache first (fast)
      final prefs = await SharedPreferences.getInstance();
      final cachedId = prefs.getString('user_tribe_id');
      if (cachedId != null && cachedId.isNotEmpty) {
        if (mounted) {
          setState(() {
            _joinedTribeId = cachedId;
            final idx = _tribes.indexWhere((t) => t.tribeId == cachedId);
            if (idx >= 0) _selectedIndex = idx;
          });
        }
        return;
      }

      // Check server
      final joined = await TribeService.getMyTribes(type: MyTribesFilter.joined);
      if (!mounted) return;
      final tribeIds = _tribes.map((t) => t.tribeId).toSet();
      for (final t in joined) {
        if (tribeIds.contains(t.id)) {
          setState(() {
            _joinedTribeId = t.id;
            final idx = _tribes.indexWhere((tr) => tr.tribeId == t.id);
            if (idx >= 0) _selectedIndex = idx;
          });
          return;
        }
      }
    } catch (_) {}
  }

  void _applyMatches(List<TribeMatch> matches) {
    final sorted = List<TribeMatch>.from(matches)
      ..sort((a, b) => a.matchRank.compareTo(b.matchRank));
    _tribes = sorted.map(TribeSelectionItem.fromMatch).toList();

    // If we already know the joined tribe, select it; otherwise default select rank 1 (recommended)
    if (_joinedTribeId != null) {
      final joinedIdx = _tribes.indexWhere((t) => t.tribeId == _joinedTribeId);
      if (joinedIdx >= 0) {
        _selectedIndex = joinedIdx;
        return;
      }
    }

    final recIndex = _tribes.indexWhere((t) => t.recommended || t.matchRank == 1);
    _selectedIndex = recIndex >= 0 ? recIndex : 0;
  }

  Future<void> _fetchMatches() async {
    setState(() {
      _isLoadingMatches = true;
      _loadError = null;
    });

    try {
      final matches = await OnboardingService.getTribeMatches();
      if (!mounted) return;

      if (matches.isNotEmpty) {
        setState(() {
          _applyMatches(matches);
          _isLoadingMatches = false;
        });
      } else {
        // Fallback to official default archetypes if matches endpoint returns empty
        setState(() {
          _tribes = List.from(_fallbackTribes);
          if (_joinedTribeId != null) {
            final joinedIdx = _tribes.indexWhere((t) => t.tribeId == _joinedTribeId);
            _selectedIndex = joinedIdx >= 0 ? joinedIdx : 0;
          } else {
            _selectedIndex = 0;
          }
          _isLoadingMatches = false;
        });
      }
      _checkExistingMembership();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Failed to load tribe matches.';
        _isLoadingMatches = false;
        _tribes = List.from(_fallbackTribes);
      });
      _checkExistingMembership();
    }
  }

  Future<void> _handleJoin() async {
    if (_isJoining || _tribes.isEmpty) return;

    final selected = _tribes[_selectedIndex];
    final tribeId = selected.tribeId;
    if (tribeId == null || tribeId.isEmpty) {
      _showError('Invalid tribe selected. Please try again.');
      return;
    }

    // If already in this tribe, skip join API and go straight to welcome
    if (_joinedTribeId == tribeId) {
      final currentUserId = await ApiService.userId;
      if (currentUserId != null && currentUserId.isNotEmpty) {
        ref.invalidate(onboardingStageProvider(currentUserId));
      }

      ref.read(goalsOnboardingCompletedProvider.notifier).state = true;

      if (widget.isModal) {
        Navigator.of(context).pop();
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => TribeWelcomeScreen(
            tribe: selected,
            tier: TribeTier.greenhorn,
            onExplore: widget.onExplore,
          ),
        ),
      );
      return;
    }

    setState(() => _isJoining = true);

    try {
      final status = await TribeService.joinTribe(tribeId);
      if (!mounted) return;

      // Confirmed backend joined status
      final currentUserId = await ApiService.userId;
      if (currentUserId != null && currentUserId.isNotEmpty) {
        ref.invalidate(onboardingStageProvider(currentUserId));
      }

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('user_tribe', selected.title);
        await prefs.setString('user_tribe_id', tribeId);
      } catch (_) {}

      ref.read(goalsOnboardingCompletedProvider.notifier).state = true;

      if (widget.isModal) {
        Navigator.of(context).pop();
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => TribeWelcomeScreen(
            tribe: selected,
            tier: TribeTier.greenhorn,
            onExplore: widget.onExplore,
          ),
        ),
      );
    } on TribeJoinException catch (e) {
      if (!mounted) return;

      // User is already in THIS tribe — treat as success, not error
      if (e.isAlreadyInThisTribe) {
        final currentUserId = await ApiService.userId;
        if (currentUserId != null && currentUserId.isNotEmpty) {
          ref.invalidate(onboardingStageProvider(currentUserId));
        }

        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('user_tribe', selected.title);
          await prefs.setString('user_tribe_id', tribeId);
        } catch (_) {}

        ref.read(goalsOnboardingCompletedProvider.notifier).state = true;

        if (widget.isModal) {
          Navigator.of(context).pop();
        }

        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => TribeWelcomeScreen(
              tribe: selected,
              tier: TribeTier.greenhorn,
              onExplore: widget.onExplore,
            ),
          ),
        );
        return;
      }

      if (e.isAlreadyInAnotherHealthTribe) {
        _showConflictDialog(e.currentTribeName ?? 'another Health Tribe');
      } else {
        _showError(e.message);
      }
    } catch (e) {
      if (!mounted) return;
      _showError('Failed to join tribe. Please check your network connection.');
    } finally {
      if (mounted) {
        setState(() => _isJoining = false);
      }
    }
  }

  void _showConflictDialog(String currentTribeName) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Already in a Tribe',
          style: GoogleFonts.dmSans(fontWeight: FontWeight.bold),
        ),
        content: Text(
          "You're already part of $currentTribeName. You can belong to only one Health Tribe at a time.",
          style: GoogleFonts.dmSans(
            fontSize: 14.5,
            color: const Color(0xFF475569),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(
              'OK',
              style: GoogleFonts.dmSans(
                color: const Color(0xFF14AE5C),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.dmSans()),
        backgroundColor: Colors.red.shade700,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      constraints: widget.isModal
          ? BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.88,
            )
          : null,
      decoration: BoxDecoration(
        color: const Color(0xFFF6F8F6),
        borderRadius: widget.isModal
            ? const BorderRadius.vertical(top: Radius.circular(32))
            : BorderRadius.circular(0),
        boxShadow: widget.isModal
            ? const [
                BoxShadow(
                  color: Color(0x26000000),
                  blurRadius: 24,
                  offset: Offset(0, -4),
                ),
              ]
            : null,
      ),
      child: Column(
        mainAxisSize: widget.isModal ? MainAxisSize.min : MainAxisSize.max,
        children: [
          if (widget.isModal) ...[
            const SizedBox(height: 12),
            Container(
              width: 44,
              height: 4.5,
              decoration: BoxDecoration(
                color: const Color(0xFFD6DCD6),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 12),
          ] else ...[
            const SizedBox(height: 16),
          ],

          // Title & Subtitle header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your Tribe Matches',
                        style: GoogleFonts.dmSans(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF0F172A),
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Ranked by your health & fitness profile',
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          color: const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          if (_isLoadingMatches)
            const Expanded(
              child: Center(
                child: CircularProgressIndicator(color: Color(0xFF14AE5C)),
              ),
            )
          else if (_loadError != null && _tribes.isEmpty)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _loadError!,
                      style: GoogleFonts.dmSans(color: const Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _fetchMatches,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                      ),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          else
            // Scrollable Cards List
            Flexible(
              child: ListView.separated(
                shrinkWrap: widget.isModal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: _tribes.length,
                separatorBuilder: (_, __) => const SizedBox(height: 14),
                itemBuilder: (context, index) {
                  final tribe = _tribes[index];
                  final isSelected = index == _selectedIndex;

                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      setState(() {
                        _selectedIndex = index;
                      });
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeInOut,
                      height: isSelected ? 128.0 : 96.0,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: isSelected
                              ? const Color(0xFF14AE5C)
                              : Colors.transparent,
                          width: 1.8,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x0A000000),
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Row(
                        children: [
                          // Left details column
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(left: 20, right: 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    tribe.title,
                                    style: GoogleFonts.dmSans(
                                      color: const Color(0xFF141714),
                                      fontSize: 17.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.3,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (tribe.matchPercentage > 0) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      '${tribe.matchPercentage.toStringAsFixed(1)}% Match',
                                      style: GoogleFonts.dmSans(
                                        color: const Color(0xFF14AE5C),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                  if (_joinedTribeId == tribe.tribeId) ...[
                                    const SizedBox(height: 3),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF14AE5C).withOpacity(0.15),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '✓ Current Tribe',
                                        style: GoogleFonts.dmSans(
                                          color: const Color(0xFF14AE5C),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (isSelected) ...[
                                    const SizedBox(height: 5),
                                    Text(
                                      tribe.subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.dmSans(
                                        color: const Color(0xFF64748B),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        height: 1.2,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),

                          // Right illustration
                          Padding(
                            padding: const EdgeInsets.only(right: 18),
                            child: SizedBox(
                              width: isSelected ? 80 : 68,
                              height: isSelected ? 80 : 68,
                              child: _buildTribeIllustration(tribe),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

          // Bottom Join CTA Button
          Padding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, 16 + bottomInset),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: _isJoining ? null : _handleJoin,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      const Color(0xFF14AE5C).withOpacity(0.6),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(26),
                  ),
                ),
                child: _isJoining
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2.5,
                        ),
                      )
                    : Text(
                        _tribes.isNotEmpty
                            ? (_joinedTribeId == _tribes[_selectedIndex].tribeId
                                ? 'Continue to ${_tribes[_selectedIndex].title}'
                                : 'Join ${_tribes[_selectedIndex].title}')
                            : 'Join Tribe',
                        style: GoogleFonts.dmSans(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTribeIllustration(TribeSelectionItem tribe) {
    if (tribe.svgAsset != null) {
      return SvgPicture.asset(
        tribe.svgAsset!,
        fit: BoxFit.contain,
      );
    } else if (tribe.imageAsset != null) {
      return Image.asset(
        tribe.imageAsset!,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => SvgPicture.asset(
          'assets/images/MetabolicRebuilder_group_icon.svg',
          fit: BoxFit.contain,
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
