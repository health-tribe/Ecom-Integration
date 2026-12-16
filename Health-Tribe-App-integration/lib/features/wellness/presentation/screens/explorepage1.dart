/*
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/theme/app_text_styles.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/experts/screens/experts_screen.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/health_dashboard_screen.dart';
import 'package:health_tribe_app/features/masterclass/screens/master_hub_screen.dart';
import 'package:health_tribe_app/features/programs/screens/programs_list_screen.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';

class ExplorePage1 extends ConsumerStatefulWidget {
  const ExplorePage1({super.key});

  @override
  ConsumerState<ExplorePage1> createState() => _ExplorePage1State();
}

class _ExplorePage1State extends ConsumerState<ExplorePage1>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  static const Curve _entranceCurve = Curves.easeInOutSine;

  @override
  void initState() {
    super.initState();
    final shouldAnimate = ref.read(authProvider).consumeExploreIntroAnimation();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
      value: shouldAnimate ? 0 : 1,
    );

    if (shouldAnimate) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Animation<double> _buildCardAnimation(int index) {
    final start = 0.12 + (index * 0.10);
    final end = (start + 0.40).clamp(0.0, 1.0).toDouble();

    return CurvedAnimation(
      parent: _controller,
      curve: Interval(start, end, curve: _entranceCurve),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final width = size.width;
    final height = size.height;
    final headerAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.28, curve: _entranceCurve),
    );
    final cards = [
      // _HubCardData(
      //   title: "Health Hub",
      //   subtitle: "know your body, inside and out",
      //   color1: const Color(0xFF2EBF6C),
      //   color2: AppColors.primary500,
      //   svgPath: "assets/images/heart-health.svg",
      //   destination: const HealthDashboardScreen(),
      // ),
      // _HubCardData(
      //   title: "Gaming Hub",
      //   subtitle: "sharpen your mind and emotions.",
      //   color1: const Color(0xFF2979FF),
      //   color2: AppColors.secondary300,
      //   svgPath: "assets/images/park-game.svg",
      //   destination: const Gaminghub(),
      // ),
      _HubCardData(
        title: "Programs",
        subtitle: "Get personalised guidance experts for yourself",
        color1: const Color(0xFFFF9800),
        color2: AppColors.tertiary400,
        svgPath: "assets/images/hugeicons_wellness.svg",
        destination: const ProgramsListScreen(),
      ),
      _HubCardData(
        title: "Learnings",
        subtitle: "Learn about your body and mind",
        color1: const Color(0xFF2979FF),
        color2: AppColors.secondary300,
        svgPath: "assets/images/mdi_learn-outline.svg",
        destination: const MasterHubScreen(),
      ),
      _HubCardData(
        title: "Experts",
        subtitle: "Fitness meets with experts and professionals",
        color1: const Color(0xFF2EBF6C),
        color2: AppColors.primary500,
        svgPath: "assets/images/personstart.svg",
        destination: const ExpertsScreen(),
      ),
    ];

    return Scaffold(
      extendBody: true,
      backgroundColor: AppColors.neutral100,
      bottomNavigationBar: const Bottomnavigation(activeIndex: 3),
      body: BottomNavSwipeContainer(
        activeIndex: 3,
        child: BottomNavSafeBody(
          extend: true,
          padding: EdgeInsets.symmetric(horizontal: width * 0.05),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: height * 0.02),
              _SlideFadeTransition(
                animation: headerAnimation,
                beginOffset: const Offset(0, -0.10),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => navigateToBottomNavTab(
                        context,
                        currentIndex: VisibleTabIndex.discover,
                        targetIndex: VisibleTabIndex.klik,
                      ),
                      icon: const Icon(Icons.arrow_back_ios_new),
                    ),
                    const Spacer(),
                    Text("Explore Hub", style: AppTextStyles.title28),
                    const Spacer(flex: 2),
                  ],
                ),
              ),
              SizedBox(height: height * 0.03),
              Expanded(
                child: ListView.separated(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.only(
                    bottom: Bottomnavigation.recommendedBodyBottomPadding(context),
                  ),
                  itemCount: cards.length,
                  separatorBuilder: (_, __) => SizedBox(height: height * 0.015),
                  itemBuilder: (context, index) {
                    final card = cards[index];

                    return HubCard(
                      title: card.title,
                      subtitle: card.subtitle,
                      color1: card.color1,
                      color2: card.color2,
                      svgPath: card.svgPath,
                      destination: card.destination,
                      animation: _buildCardAnimation(index),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HubCardData {
  final String title;
  final String subtitle;
  final Color color1;
  final Color color2;
  final String svgPath;
  final Widget destination;

  const _HubCardData({
    required this.title,
    required this.subtitle,
    required this.color1,
    required this.color2,
    required this.svgPath,
    required this.destination,
  });
}

class _SlideFadeTransition extends StatelessWidget {
  final Animation<double> animation;
  final Offset beginOffset;
  final Widget child;

  const _SlideFadeTransition({
    required this.animation,
    required this.beginOffset,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: beginOffset,
          end: Offset.zero,
        ).animate(animation),
        child: child,
      ),
    );
  }
}

class HubCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final Color color1;
  final Color color2;
  final String svgPath;
  final Widget destination;
  final Animation<double> animation;

  const HubCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.color1,
    required this.color2,
    required this.svgPath,
    required this.destination,
    required this.animation,
  });

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;

    return _SlideFadeTransition(
      animation: animation,
      beginOffset: const Offset(0, 0.06),
      child: InkWell(
        borderRadius: BorderRadius.circular(30),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => destination),
          );
        },
        child: Container(
          height: 140,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [color1, color2],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(25),
            boxShadow: [
              BoxShadow(
                color: color1.withOpacity(0.4),
                blurRadius: 15,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Stack(
            children: [
              Positioned(
                right: -50,
                top: -20,
                child: _SlideFadeTransition(
                  animation: animation,
                  beginOffset: const Offset(0.20, 0),
                  child: Container(
                    width: 180,
                    height: 180,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.08),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 25,
                top: 35,
                child: _SlideFadeTransition(
                  animation: animation,
                  beginOffset: const Offset(0.16, 0),
                  child: Container(
                    width: 70,
                    height: 70,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.15),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withOpacity(0.2),
                        width: 0.5,
                      ),
                    ),
                    child: Center(
                      child: SvgPicture.asset(
                        svgPath,
                        width: 32,
                        height: 32,
                        colorFilter: const ColorFilter.mode(
                          Colors.white,
                          BlendMode.srcIn,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: width * 0.06,
                  vertical: 25,
                ),
                child: _SlideFadeTransition(
                  animation: animation,
                  beginOffset: const Offset(-0.14, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTextStyles.h5.copyWith(color: Colors.white),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: width * 0.45,
                        child: Text(
                          subtitle,
                          style: AppTextStyles.size12.copyWith(
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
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
*/
