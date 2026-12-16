import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/wellness/reset/EmotionPage.dart';

class mapsurrounding extends StatefulWidget {
  const mapsurrounding({super.key});

  @override
  State<mapsurrounding> createState() => _BreakTheLoopPageState();
}

class _BreakTheLoopPageState extends State<mapsurrounding> {
  final Set<String> selectedItems = {};

  int get positiveCount =>
      positives.where((e) => selectedItems.contains(e["title"])).length;

  int get negativeCount =>
      negatives.where((e) => selectedItems.contains(e["title"])).length;

  bool get canContinue => selectedItems.length >= 3;

  final List<Map<String, dynamic>> positives = [
    {"title": "Calm", "icon": Icons.spa},
    {"title": "Ideas", "icon": Icons.lightbulb_outline},
    {"title": "Growth", "icon": Icons.trending_up},
    {"title": "Teamwork", "icon": Icons.groups},
    {"title": "Focus", "icon": Icons.track_changes},
    {"title": "Recognition", "icon": Icons.star_border},
    {"title": "Mentorship", "icon": Icons.psychology},
    {"title": "Autonomy", "icon": Icons.lock_open},
    {"title": "Learning", "icon": Icons.menu_book},
    {"title": "Balance", "icon": Icons.balance},
  ];

  final List<Map<String, dynamic>> negatives = [
    {"title": "Stress", "icon": Icons.cloud},
    {"title": "Toxic", "icon": Icons.warning_amber},
    {"title": "Pressure", "icon": Icons.flash_on},
    {"title": "Micromanage", "icon": Icons.visibility},
    {"title": "Burnout", "icon": Icons.local_fire_department},
    {"title": "Blame", "icon": Icons.gavel},
    {"title": "Overload", "icon": Icons.inventory_2},
    {"title": "Politics", "icon": Icons.account_balance},
    {"title": "Isolation", "icon": Icons.person_off},
    {"title": "Noise", "icon": Icons.volume_up},
  ];

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: AppColors.neutral100,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Center(
              child: Container(
                width: constraints.maxWidth > 600 ? 500 : double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 10),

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
                              const Text(
                                "BREAK THE LOOP",
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.orange,
                                  letterSpacing: 1,
                                ),
                              ),
                            ],
                          ),
                          const Text(
                            "1 of 9",
                            style: TextStyle(color: Colors.orange),
                          ),
                        ],
                      ),

                      const SizedBox(height: 10),

                      /// Title
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.orange.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.orange,
                                width: 1,
                              ),
                            ),
                            child: const Icon(
                              Icons.work_outline,
                              color: Colors.orange,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                "Map your surroundings",
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const Text(
                                "Recreate your current work environment",
                                style: TextStyle(color: Colors.grey),
                              ),
                            ],
                          ),
                        ],
                      ),

                      const SizedBox(height: 20),

                      /// Drawing Area
                      Container(
                        height: size.height * 0.25,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8E1DA),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.orange, width: 1.5),
                        ),
                      ),

                      const SizedBox(height: 10),

                      /// Positives
                      const Text(
                        "+ POSITIVES",
                        style: TextStyle(
                          color: Colors.green,
                          fontWeight: FontWeight.bold,
                        ),
                      ),

                      const SizedBox(height: 10),

                      buildChips(positives),

                      const SizedBox(height: 10),

                      /// Negatives
                      const Text(
                        "- NEGATIVES",
                        style: TextStyle(
                          color: Colors.orange,
                          fontWeight: FontWeight.bold,
                        ),
                      ),

                      const SizedBox(height: 10),

                      buildChips(negatives),

                      const SizedBox(height: 10),

                      // Center(
                      //   child: Text(
                      //     "Select at least 3 elements to continue",
                      //     style: TextStyle(color: Colors.grey.shade600),
                      //   ),
                      // ),
                      if (!canContinue)
                        Center(
                          child: Text(
                            "Select at least 3 elements to continue",
                            style: TextStyle(color: Colors.grey.shade600),
                          ),
                        ),

                      if (canContinue) ...[
                        const SizedBox(height: 10),

                        /// Pos / Neg Counter Row
                        Row(
                          children: [
                            Text(
                              "+$positiveCount pos",
                              style: const TextStyle(
                                color: Colors.green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              "+$negativeCount neg",
                              style: const TextStyle(
                                color: Colors.orange,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 10),

                            /// Progress Bar
                            Expanded(
                              child: LinearProgressIndicator(
                                value:
                                    selectedItems.length /
                                    10, // max expected selections
                                backgroundColor: Colors.grey.shade300,
                                color: Colors.green,
                                minHeight: 6,
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),

                            const SizedBox(width: 10),
                            const Text(
                              "+30",
                              style: TextStyle(
                                color: Colors.green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 10),

                        /// Analyze Button
                        SizedBox(
                          width: double.infinity,
                          height: 55,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.green,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),

                            onPressed: canContinue
                                ? () {
                                    showDialog(
                                      context: context,
                                      barrierDismissible: false,
                                      builder: (_) => EnvironmentResultDialog(
                                        positiveCount: positiveCount,
                                        negativeCount: negativeCount,
                                      ),
                                    );
                                  }
                                : null,
                            child: const Text(
                              "Analyze Surroundings →",
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],

                      const SizedBox(height: 10),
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

  Widget buildChips(List<Map<String, dynamic>> items) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const AlwaysScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 90,
        crossAxisSpacing: 5,
        mainAxisSpacing: 10,
        childAspectRatio: 1.6,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final isSelected = selectedItems.contains(item["title"]);

        return GestureDetector(
          onTap: () {
            setState(() {
              if (isSelected) {
                selectedItems.remove(item["title"]);
              } else {
                selectedItems.add(item["title"]);
              }
            });
          },
          child: Container(
            decoration: BoxDecoration(
              color: isSelected ? Colors.green.withOpacity(0.15) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isSelected ? Colors.green : Colors.orange,
                width: 1.5,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(item["icon"], size: 18, color: Colors.orange),
                const SizedBox(height: 2),
                Text(
                  item["title"],
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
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

class EnvironmentResultDialog extends StatelessWidget {
  final int positiveCount;
  final int negativeCount;

  const EnvironmentResultDialog({
    super.key,
    required this.positiveCount,
    required this.negativeCount,
  });

  int get totalScore => positiveCount * 10;
  int get score => (positiveCount * 10) - (negativeCount * 10);

  String get title {
    if (score >= 20) return "Mostly Positive";
    if (score >= 0) return "Mixed Signals";
    return "Under Strain";
  }

  String get description {
    if (score >= 20) {
      return "Some real strengths present. Let’s build on what’s working.";
    }
    if (score >= 0) {
      return "A tangle of tensions and strengths. Let’s untangle what matters most.";
    }
    return "More weighing on you than lifting you. There’s work to do here.";
  }

  Color get scoreColor {
    if (score >= 20) return Colors.green;
    if (score >= 0) return Colors.purple;
    return Colors.orange;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return Dialog(
      backgroundColor: Colors.transparent,
      child: Center(
        child: Container(
          width: size.width > 500 ? 380 : size.width * 0.85,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.orange, width: 2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                "ENVIRONMENT SCAN",
                style: TextStyle(
                  letterSpacing: 2,
                  fontSize: 12,
                  color: Colors.grey,
                ),
              ),

              const SizedBox(height: 16),

              const Icon(Icons.favorite, color: Colors.green, size: 40),

              const SizedBox(height: 10),

              Text(
                score >= 0 ? "+$score" : "$score",
                style: TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.bold,
                  color: scoreColor,
                ),
              ),

              const SizedBox(height: 10),

              /// Progress Bar
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: LinearProgressIndicator(
                  value: 0.5,
                  minHeight: 6,
                  backgroundColor: Colors.grey.shade300,
                  color: Colors.green,
                ),
              ),

              const SizedBox(height: 20),

              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 6),

              Text(
                description,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey),
              ),

              const SizedBox(height: 18),

              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.withOpacity(.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      "+${positiveCount * 10}\n$positiveCount POSITIVE",
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.green,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  const SizedBox(width: 12),

                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.orange.withOpacity(.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      // "$negativeCount\nNEGATIVE",
                      "-${negativeCount * 10}\n$negativeCount NEGATIVE",
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.orange,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 22),

              /// Continue Button
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (context) => EmotionPage()),
                      // FrequencyPage()),
                    );
                  },
                  child: const Text(
                    "Proceed to Tuner →",
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: Colors.white,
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
