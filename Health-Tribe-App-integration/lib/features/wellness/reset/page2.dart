import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/wellness/reset/breaktheloopscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/coming_soon_page.dart';
import 'package:health_tribe_app/features/wellness/reset/focusswitchpage.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';

class Page2 extends StatelessWidget {
  const Page2({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.neutral100,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 20),

              /// Top Bar
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_ios_new),
                  ),
                  const Spacer(),
                  const Text(
                    "Reset",
                    style: TextStyle(fontSize: 30, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(flex: 2),
                ],
              ),
              const SizedBox(height: 16),

              /// Title
              const SizedBox(
                height: 76,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Text(
                    "Break the loop.",
                    style: TextStyle(fontSize: 25, fontWeight: FontWeight.w600),
                  ),
                ),
              ),

              const SizedBox(height: 30),

              /// Cards
              FocusCard(
                title: "Pattern Break",
                imagePath: 'assets/animations/Link Broken.gif',
                onTap: () {
                  Navigator.push(
                    context,
                    buildResetSlideRoute(const BreakTheLoopApp()),
                  );
                },
              ),

              const SizedBox(height: 20),

              FocusCard(
                title: "Focus Switch",
                imagePath: 'assets/animations/Focus.gif',
                onTap: () {
                  Navigator.push(
                    context,
                    buildResetSlideRoute(const ResetApp()),
                  );
                },
              ),

              const SizedBox(height: 20),

              FocusCard(
                title: "Counter Reset",
                imagePath: 'assets/animations/System Restart Symbol.gif',
                onTap: () {
                  Navigator.push(
                    context,
                    buildResetSlideRoute(
                      const ComingSoonPage(featureTitle: 'Counter Reset'),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Custom Card Widget
class FocusCard extends StatelessWidget {
  final String title;
  final VoidCallback onTap;
  final String imagePath;

  const FocusCard({
    Key? key,
    required this.title,
    required this.onTap,
    required this.imagePath,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(25),
      child: Container(
        height: 110,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(25),
          border: Border.all(color: const Color(0xFFFF7A00), width: 2),
        ),
        child: Row(
          children: [
            /// Text Section
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
              ),
            ),

            const SizedBox(width: 16),

            /// Animated Asset
            SizedBox(
              width: 56,
              height: 56,
              child: ClipRect(
                child: Image.asset(imagePath, fit: BoxFit.contain),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
