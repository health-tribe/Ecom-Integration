import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/services/thoughts_service.dart';
import 'package:health_tribe_app/features/wellness/reset/breakloop.dart';
import 'package:health_tribe_app/features/wellness/reset/coming_soon_page.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';
// import 'package:health_tribe_app/features/wellness/reset/screens/groundingscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/screens/zenbreathing.dart';

class Breakloopscreen extends StatefulWidget {
  const Breakloopscreen({super.key});

  @override
  State<Breakloopscreen> createState() => _BreakloopscreenState();
}

class _BreakloopscreenState extends State<Breakloopscreen> {
  @override
  void initState() {
    super.initState();
    unawaited(
      ThoughtsService.getMap().catchError(
        (_) => ThoughtMap.fromList(const []),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Scaffold(
      backgroundColor: AppColors.neutral100,
      body: SafeArea(
        maintainBottomViewPadding: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomInset),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Column(
                  children: [
                    SizedBox(
                      height: 44,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: IconButton(
                              onPressed: () => Navigator.maybePop(context),
                              padding: EdgeInsets.zero,
                              alignment: Alignment.centerLeft,
                              constraints: const BoxConstraints(
                                minWidth: 40,
                                minHeight: 40,
                              ),
                              splashRadius: 24,
                              icon: SvgPicture.asset(
                                'assets/images/profile_back_button.svg',
                                width: 11,
                                height: 20,
                                fit: BoxFit.contain,
                                colorFilter: const ColorFilter.mode(
                                  Color(0xFF303030),
                                  BlendMode.srcIn,
                                ),
                              ),
                            ),
                          ),
                          const Text(
                            'Reset',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF303030),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),
                    _ResetActionCard(
                      title: 'Break the loop',
                      subtitle: 'Break bad habit and form new one',
                      iconAsset: 'assets/images/Breakloop_character.svg',
                      backgroundColor: const Color(0xFFF5F5F5),
                      onTap: () {
                        Navigator.push(
                          context,
                          buildResetSlideRoute(const BreakloopPage()),
                        );
                      },
                    ),
                    /*
                    const SizedBox(height: 16),
                    _ResetActionCard(
                      title: 'Grounding',
                      subtitle: 'find calm and reconnect in the present moment.',
                      iconAsset: 'assets/images/feelings.svg',
                      color: const Color(0xFF1565F6),
                      backgroundColor: const Color(0xFFEEF3FF),
                      onTap: () {
                        Navigator.push(
                          context,
                          buildResetSlideRoute(const Groundingscreen()),
                        );
                      },
                    ),
                    */
                    const SizedBox(height: 16),
                    _ResetActionCard(
                      title: 'Zen Breathing',
                      subtitle: 'Clam yourself and release stress',
                      iconAsset: 'assets/images/zenbreathing_character.svg',
                      backgroundColor: const Color(0xFFF5F5F5),
                      onTap: () {
                        Navigator.push(
                          context,
                          buildResetSlideRoute(const Zenbreathing()),
                        );
                      },
                    ),
                    /*
                    const SizedBox(height: 16),
                    _ResetActionCard(
                      title: 'Neural Reset',
                      subtitle: 'rewire your mind and optimize your focus.',
                      iconAsset:
                          'assets/images/fluent_brain-circuit-20-regular.svg',
                      gradient: const LinearGradient(
                        colors: [Color(0xFF8A4DE7), Color(0xFFA15EF7)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      backgroundColor: const Color(0xFFF5EEFF),
                      onTap: () {
                        Navigator.push(
                          context,
                          buildResetSlideRoute(
                            const ComingSoonPage(featureTitle: 'Neural reset'),
                          ),
                        );
                      },
                    ),
                    */
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}


class _ResetActionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String iconAsset;
  final Color? color;
  final LinearGradient? gradient;
  final Color backgroundColor;
  final VoidCallback onTap;

  const _ResetActionCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.iconAsset,
    this.color,
    this.gradient,
    required this.backgroundColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Container(
          height: 136,
          padding: const EdgeInsets.only(left: 24, right: 8),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontFamily: 'DM Sans',
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1C1C1E),
                        height: 28 / 24,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontFamily: 'DM Sans',
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFF1C1C1E).withOpacity(0.48),
                        height: 1.0,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SvgPicture.asset(
                iconAsset,
                width: 110,
                height: 64,
                fit: BoxFit.contain,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
