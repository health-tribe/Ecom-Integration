import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/features/wellness/games/breathinggame/breathinggame1.dart';

class Groundingscreen extends StatelessWidget {
  const Groundingscreen({super.key});

  @override
  Widget build(BuildContext context) {
    const cardColor = Color(0xFFF2F5FF);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          splashRadius: 24,
                          icon: Icon(
                            Theme.of(context).platform == TargetPlatform.iOS
                                ? Icons.arrow_back_ios_new_rounded
                                : Icons.arrow_back_rounded,
                            size: 24,
                            color: Colors.black,
                          ),
                        ),
                      ),
                      const Center(
                        child: Text(
                          'Grounding',
                          style: TextStyle(
                            color: Color(0xFF303030),
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 30),
                _GroundingActionCard(
                  title: 'Anchor your thoughts',
                  titleColor: const Color(0xFFDCAE1D),
                  iconAsset: 'assets/images/accessory.svg',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const ZenFlowApp()),
                    );
                  },
                  backgroundColor: const Color(0xFFFAF5DF),
                  iconBoxColor: const Color(0xFFDCAE1D),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GroundingActionCard extends StatelessWidget {
  const _GroundingActionCard({
    required this.title,
    required this.titleColor,
    required this.iconAsset,
    required this.onTap,
    required this.backgroundColor,
    required this.iconBoxColor,
  });

  final String title;
  final Color titleColor;
  final String iconAsset;
  final VoidCallback onTap;
  final Color backgroundColor;
  final Color iconBoxColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Container(
          height: 96,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: iconBoxColor,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Center(
                  child: SvgPicture.asset(
                    iconAsset,
                    width: 48,
                    height: 48,
                    colorFilter: const ColorFilter.mode(
                      Colors.white,
                      BlendMode.srcIn,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: titleColor,
                    fontSize: 21,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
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
