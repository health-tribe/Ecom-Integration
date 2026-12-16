import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/services/thoughts_service.dart';
import 'package:health_tribe_app/features/wellness/reset/EmotionPage.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';
import 'package:health_tribe_app/features/wellness/reset/workspace_reset_steps_screen.dart';

class BreakloopPage extends StatefulWidget {
  const BreakloopPage({super.key});

  @override
  State<BreakloopPage> createState() => _BreakloopPageState();
}

class _BreakloopPageState extends State<BreakloopPage> {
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
            final maxWidth = constraints.maxWidth;
            return Align(
              alignment: Alignment.topCenter,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 24 + bottomInset),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight - 36 - bottomInset,
                    maxWidth: maxWidth,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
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
                            const Center(
                              child: Text(
                                'Break the loop',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF303030),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),
                      _BreakloopOptionCard(
                        title: 'Workspace',
                        iconAsset: 'assets/images/Workspace_Charcter.svg',
                        isWorkspace: true,
                        onTap: () {
                          Navigator.push(
                            context,
                            buildResetSlideRoute(const FiveStepResetScreen()),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      _BreakloopOptionCard(
                        title: 'Relationships',
                        iconAsset: 'assets/images/Relation_Character.svg',
                        isWorkspace: false,
                        onTap: () {
                          Navigator.push(
                            context,
                            buildResetSlideRoute(const FiveStepResetScreen(
                              l0Slug: 'relationships',
                              title: 'Relationships',
                            )),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _BreakloopOptionCard extends StatelessWidget {
  final String title;
  final String iconAsset;
  final bool isWorkspace;
  final VoidCallback onTap;

  const _BreakloopOptionCard({
    required this.title,
    required this.iconAsset,
    required this.isWorkspace,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const backgroundColor = Color(0xFFF5F5F5);
    const textColor = Color(0xFF202020);

    // Spec dimensions & alignment relative to a 345px width card
    final double imgWidth = isWorkspace ? 118.0 : 143.46;
    final double imgHeight = isWorkspace ? 75.0 : 106.0;
    final double imgTop = isWorkspace ? 31.0 : 16.0;
    // Calculate right offset so it is pinned to the right edge responsively
    final double imgRight = isWorkspace ? -6.0 : -32.0;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          height: 92,
          width: double.infinity,
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(20),
          ),
          clipBehavior: Clip.hardEdge,
          child: Stack(
            children: [
              Positioned(
                right: imgRight,
                top: imgTop,
                width: imgWidth,
                height: imgHeight,
                child: SvgPicture.asset(
                  iconAsset,
                  fit: BoxFit.contain,
                ),
              ),
              Positioned(
                left: 24,
                top: 0,
                bottom: 0,
                right: 120, // Prevent text from overlaying the illustration
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: textColor,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
