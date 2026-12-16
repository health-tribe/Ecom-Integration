import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';

class FightDevilPage extends StatelessWidget {
  const FightDevilPage({super.key});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: AppColors.neutral100,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            double width = constraints.maxWidth;

            return Padding(
              padding: EdgeInsets.symmetric(horizontal: width * 0.06),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(height: size.height * 0.02),

                  /// Top Bar
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.arrow_back_ios_new),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            "BREAK THE LOOP",
                            style: TextStyle(
                              color: Colors.orange,
                              fontWeight: FontWeight.w600,
                              fontSize: width * 0.035,
                              letterSpacing: 1,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        "1/09",
                        style: TextStyle(
                          color: Colors.orange,
                          fontWeight: FontWeight.w600,
                          fontSize: width * 0.035,
                        ),
                      ),
                    ],
                  ),

                  SizedBox(height: size.height * 0.01),

                  const Divider(color: Colors.orange),

                  SizedBox(height: size.height * 0.02),

                  /// Title
                  Center(
                    child: Text(
                      "Fight the Devil",
                      style: TextStyle(
                        fontSize: width * 0.055,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xff2d3748),
                      ),
                    ),
                  ),

                  SizedBox(height: size.height * 0.03),

                  /// Cards
                  DevilCard(text: "No matter how hard I try, nothing changes."),

                  SizedBox(height: size.height * 0.02),

                  DevilCard(
                    text: "Why is everything harder than it needs to be?",
                  ),

                  SizedBox(height: size.height * 0.02),

                  DevilCard(
                    text: "I'm putting in effort, but it's not being seen.",
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class DevilCard extends StatelessWidget {
  final String text;

  const DevilCard({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;

    return GestureDetector(
      onTap: () {
        // handle tap
      },
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(
          vertical: width * 0.04,
          horizontal: width * 0.05,
        ),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.orange, width: 1.5),
          borderRadius: BorderRadius.circular(14),
          color: Colors.white,
        ),
        child: Column(
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: width * 0.035,
                color: const Color(0xff2d3748),
              ),
            ),
            SizedBox(height: width * 0.02),
            Text(
              "TAP TO FIGHT",
              style: TextStyle(
                fontSize: width * 0.03,
                color: Colors.orange,
                fontWeight: FontWeight.w600,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
