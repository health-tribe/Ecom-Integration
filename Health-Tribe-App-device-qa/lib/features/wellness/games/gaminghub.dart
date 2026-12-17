/*
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/theme/app_text_styles.dart';
import 'package:health_tribe_app/features/wellness/games/breathinggame/breathinggame1.dart';
import 'package:health_tribe_app/features/wellness/games/fireflygame/firefly_breathing_game.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';

class Gaminghub extends StatefulWidget {
  const Gaminghub({super.key});

  @override
  State<Gaminghub> createState() => _ExplorePage2State();
}

class _ExplorePage2State extends State<Gaminghub> {
  int selectedIndex = 2;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final crossAxisCount = size.width > 600 ? 3 : 2;

    return Scaffold(
      backgroundColor: AppColors.neutral100,
      bottomNavigationBar: const Bottomnavigation(activeIndex: 3),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: MediaQuery.of(context).size.width * 0.06,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 20),
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_ios_new),
                  ),
                  const Spacer(),

                  Text("Gaming Hub", style: AppTextStyles.title28),
                  const Spacer(flex: 2),
                ],
              ),
              SizedBox(height: size.height * 0.03),
              Expanded(
                child: GridView.builder(
                  itemCount: 6,
                  padding: const EdgeInsets.only(bottom: 20),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: crossAxisCount,
                    mainAxisSpacing: 20,
                    crossAxisSpacing: 20,
                    childAspectRatio: 0.75,
                  ),
                  itemBuilder: (context, index) {
                    final cards = [
                      CustomCard(
                        title: "Firefly",
                        topColor: Color(0xFF0B6234),
                        bottomColor: Color(0xFFF9DB18),
                        curveFromTop: true,
                        destination: const FireflyBreathingGame(),
                      ),
                      CustomCard(
                        title: "Zen Breathing",
                        topColor: Color(0xFF00368D),
                        bottomColor: Color(0xFFFF8608),
                        curveFromTop: false,
                        showImage: true,
                        destination: const ZenFlowApp(),
                      ),
                      CustomCard(
                        title: "COMING SOON",
                        topColor: Color(0xFFFF8608),
                        bottomColor: Color(0xFF133D8D),
                        curveFromTop: false,
                        destination: const FireflyBreathingGame(),
                      ),
                      CustomCard(
                        title: "COMING SOON",
                        topColor: Color(0xFFFFE01C),
                        bottomColor: Color(0xFF0C6837),
                        curveFromTop: true,
                        destination: const ZenFlowApp(),
                      ),
                      CustomCard(
                        title: "Firefly",
                        topColor: Color(0xFFFFE01C),
                        bottomColor: Color(0xFF0C6837),
                        curveFromTop: false,
                        destination: const FireflyBreathingGame(),
                      ),
                      CustomCard(
                        title: "Zen Breathing",
                        topColor: Color(0xFF133D8D),
                        bottomColor: Color(0xFFFF8608),
                        curveFromTop: true,
                        destination: const ZenFlowApp(),
                      ),
                    ];

                    return cards[index];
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

class CustomCard extends StatelessWidget {
  final String title;
  final Color topColor;
  final Color bottomColor;
  final bool curveFromTop;
  final bool showImage;
  final Widget destination;

  const CustomCard({
    super.key,
    required this.title,
    required this.topColor,
    required this.bottomColor,
    required this.curveFromTop,
    this.showImage = false,
    required this.destination,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => destination),
            );
          },
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              // gradient: LinearGradient(
              //   begin: Alignment.bottomCenter,
              //   end: Alignment.topCenter,
              //   colors: [bottomColor, topColor],
              // ),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [topColor, topColor, bottomColor, bottomColor],
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [
                BoxShadow(
                  color: Color(0xFFEBEBEB),
                  blurRadius: 4,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Stack(
              children: [
                /// CURVE SHAPE
                Positioned(
                  left: -20,
                  top: curveFromTop ? -60 : 85,
                  child: Container(
                    width: 215,
                    height: 216,
                    decoration: BoxDecoration(
                      color: curveFromTop ? topColor : bottomColor,
                      borderRadius: BorderRadius.circular(340),
                    ),
                  ),
                ),

                /// TITLE
                Positioned(
                  top: curveFromTop ? constraints.maxHeight * 0.80 : 16,
                  left: 20,
                  right: 20,
                  child: Text(
                    title,
                    textAlign: curveFromTop ? TextAlign.center : TextAlign.left,
                    style: AppTextStyles.size16.copyWith(color: Colors.white),
                  ),
                ),
                if (showImage)
                  Positioned(
                    bottom: 20,
                    right: 40,
                    child: SvgPicture.asset(
                      "assets/images/Group 189.svg",
                      height: 100,
                      fit: BoxFit.contain,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
*/
