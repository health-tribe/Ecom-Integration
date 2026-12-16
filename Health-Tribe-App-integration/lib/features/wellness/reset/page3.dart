import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/wellness/reset/avatarscreen.dart';

class Page3 extends StatelessWidget {
  const Page3({super.key});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: AppColors.neutral100,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: size.width * 0.06),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: size.height * 0.02),

              /// Small Heading
              const Text(
                "MENTAL WELLNESS",
                style: TextStyle(
                  color: Color(0xFFFF7A00),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),

              const SizedBox(height: 6),

              /// Main Heading
              const Text(
                "Break the Loop",
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF1C1C1E),
                ),
              ),

              const SizedBox(height: 8),

              /// Subtitle
              const Text(
                "What's on your mind?\nChoose a space to begin your session.",
                style: TextStyle(fontSize: 14, color: Colors.black54),
              ),

              SizedBox(height: size.height * 0.04),

              /// Grid
              Expanded(
                child: GridView.count(
                  crossAxisCount: 2,
                  crossAxisSpacing: 18,
                  mainAxisSpacing: 18,
                  childAspectRatio: 0.78,
                  children: const [
                    SpaceCard(
                      title: "Workspace",
                      subtitle: "Office & career",
                      icon: Icons.work,
                      destination: AvatarSelectScreen(),
                    ),
                    SpaceCard(
                      title: "Relationships",
                      subtitle: "People & bonds",
                      icon: Icons.favorite,
                      destination: AvatarSelectScreen(),
                    ),
                    SpaceCard(
                      title: "Emotions",
                      subtitle: "Inner landscape",
                      icon: Icons.emoji_emotions,
                      destination: AvatarSelectScreen(),
                    ),
                    SpaceCard(
                      title: "Social",
                      subtitle: "Groups & spaces",
                      icon: Icons.people,
                      destination: AvatarSelectScreen(),
                    ),
                  ],
                ),
              ),

              /// Footer Text
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 15),
                  child: Text(
                    "TAP A SPACE TO BEGIN",
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.2,
                      color: Colors.grey.shade500,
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

/// Card Widget
class SpaceCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Widget destination;

  const SpaceCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.destination,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: () {
        Navigator.push(context, MaterialPageRoute(builder: (_) => destination));
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFFF7A00), width: 1.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            /// Small Icon Box
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFFFF7A00)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 20, color: const Color(0xFFFF7A00)),
            ),

            const Spacer(),

            /// Title
            Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),

            const SizedBox(height: 4),

            /// Subtitle
            Text(
              subtitle,
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}
