import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/wellness/reset/mapsurrounding.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';

class buildavatar extends StatefulWidget {
  final String gender;
  const buildavatar({super.key, required this.gender});
  @override
  State<buildavatar> createState() => _buildavatarState();
}

class _buildavatarState extends State<buildavatar> {
  int selectedTab = 0;
  int selectedItem = 0;
  late String selectedModel;
  @override
  void initState() {
    super.initState();

    if (widget.gender == "Male") {
      selectedModel = 'assets/glb/male.glb';
    } else {
      selectedModel = 'assets/glb/female.glb';
    }
  }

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
              SizedBox(height: size.height * 0.015),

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
                      SizedBox(width: 6),
                      Text(
                        "BREAK THE LOOP",
                        style: TextStyle(
                          fontSize: 12,
                          letterSpacing: 1.2,
                          color: Color(0xFFFF7A00),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  Text("1/09", style: TextStyle(fontSize: 12)),
                ],
              ),

              SizedBox(height: size.height * 0.02),

              /// Title
              const Text(
                "Build Your Avatar",
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),

              const SizedBox(height: 4),

              const Text(
                "Dress for how you feel in Workspace",
                style: TextStyle(fontSize: 13, color: Colors.black54),
              ),

              SizedBox(height: size.height * 0.025),

              /// Avatar Section
              Row(
                children: [
                  /// Large Preview
                  Expanded(
                    flex: 3,
                    child: Container(
                      height: size.height * 0.22,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0xFFFF7A00)),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: ModelViewer(
                          src: selectedModel,
                          alt: "3D Model",
                          autoRotate: true,
                          cameraControls: true,
                          backgroundColor: Colors.transparent,
                        ),
                      ),
                    ),
                  ),

                  SizedBox(width: size.width * 0.03),

                  /// Side Options
                  Column(
                    children: [
                      _smallOptionCard(size),
                      SizedBox(height: size.height * 0.015),
                      _smallOptionCard(size),
                    ],
                  ),
                ],
              ),

              SizedBox(height: size.height * 0.02),

              /// Suggested Banner
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFFF7A00)),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.auto_awesome,
                      color: Color(0xFFFF7A00),
                      size: 18,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "SUGGESTED FOR WORKSPACE\nOffice Ready - Tap to apply",
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                    Icon(Icons.arrow_forward_ios, size: 14),
                  ],
                ),
              ),

              SizedBox(height: size.height * 0.02),

              /// Tabs
              Container(
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFFF7A00)),
                  borderRadius: BorderRadius.circular(8),
                ),

                child: Row(
                  children: [
                    Expanded(
                      child: _TabItem(
                        title: "Outfits",
                        selected: selectedTab == 0,
                        onTap: () {
                          setState(() {
                            selectedTab = 0;
                            selectedItem = -1;
                          });
                        },
                      ),
                    ),
                    Expanded(
                      child: _TabItem(
                        title: "Head",
                        selected: selectedTab == 1,
                        onTap: () {
                          setState(() {
                            selectedTab = 1;
                            selectedItem = -1;
                          });
                        },
                      ),
                    ),
                    Expanded(
                      child: _TabItem(
                        title: "Props",
                        selected: selectedTab == 2,
                        onTap: () {
                          setState(() {
                            selectedTab = 2;
                            selectedItem = -1;
                          });
                        },
                      ),
                    ),
                  ],
                ),
              ),

              SizedBox(height: size.height * 0.02),

              _buildCards(),

              const Spacer(),

              /// Confirm Button
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1FA463),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (context) => mapsurrounding()),
                    );
                  },
                  child: const Text(
                    "Confirm & Continue →",
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),

              SizedBox(height: size.height * 0.02),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCards() {
    List<Map<String, dynamic>> items = [];

    if (selectedTab == 0) {
      items = [
        {"icon": Icons.auto_awesome, "title": "Original"},
        {"icon": Icons.business_center, "title": "Business"},
        {"icon": Icons.checkroom, "title": "Hoodie"},
      ];
    } else if (selectedTab == 1) {
      items = [
        {"icon": Icons.face, "title": "Natural"},
        {"icon": Icons.sports_baseball, "title": "Cap"},
        {"icon": Icons.psychology, "title": "Stressed"},
        {"icon": Icons.masks, "title": "Mask"},
      ];
    } else {
      items = [
        {"icon": Icons.star, "title": "None"},
        {"icon": Icons.fastfood, "title": "Breakfast"},
        {"icon": Icons.coffee, "title": "Coffee"},
        {"icon": Icons.phone_android, "title": "Phone"},
      ];
    }

    return Row(
      children: List.generate(items.length, (index) {
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: GestureDetector(
              onTap: () {
                setState(() {
                  selectedItem = index;
                });
              },
              child: _OutfitCard(
                title: items[index]["title"],
                icon: items[index]["icon"],
                selected: selectedItem == index,
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _smallOptionCard(Size size) {
    return Container(
      width: size.width * 0.18,
      height: size.height * 0.10,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(width: 2, color: const Color(0xFFFF7A00)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ModelViewer(
          src: selectedModel,
          alt: "3D Model",
          autoRotate: true,
          cameraControls: true,
          backgroundColor: Colors.transparent,
        ),
      ),
    );
  }
}

/// Tab Widget
class _TabItem extends StatelessWidget {
  final String title;
  final bool selected;
  final VoidCallback? onTap;

  const _TabItem({required this.title, this.selected = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: selected
            ? BoxDecoration(
                color: AppColors.tertiary200,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Color(0xFFFF7A00)),
              )
            : null,
        child: Text(
          title,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            color: selected ? Color(0xFFFF7A00) : Colors.black87,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

/// Outfit Card
class _OutfitCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool selected;

  const _OutfitCard({
    required this.title,
    required this.icon,
    required this.selected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 70,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFFF7A00),
          width: selected ? 2 : 1,
        ),
      ),
      alignment: Alignment.bottomCenter,
      padding: const EdgeInsets.only(bottom: 10),

      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 20, color: const Color(0xFFFF7A00)),
          const SizedBox(height: 6),
          Text(title, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }
}
