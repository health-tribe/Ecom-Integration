import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/wellness/reset/buildavatar.dart';

class AvatarSelectScreen extends StatefulWidget {
  const AvatarSelectScreen({super.key});

  @override
  State<AvatarSelectScreen> createState() => _AvatarSelectScreenState();
}

class _AvatarSelectScreenState extends State<AvatarSelectScreen> {
  String selected = "";

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final width = size.width;

    return Scaffold(
      backgroundColor: AppColors.neutral100,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: width * 0.06),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              /// Top Bar
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_ios_new),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                  ),
                  const Spacer(),
                  const Text(
                    "Reset",
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w500),
                  ),
                  const Spacer(),
                  const SizedBox(width: 40),
                ],
              ),

              SizedBox(height: size.height * 0.04),

              /// Title
              Text(
                "Choose your avatar",
                style: TextStyle(
                  fontSize: width * 0.07,
                  fontWeight: FontWeight.w600,
                ),
              ),

              SizedBox(height: size.height * 0.05),

              /// Avatar Options
              Row(
                children: [
                  Expanded(
                    child: avatarCard(
                      label: "Male",
                      imagePath: "assets/images/boyavatar.gif",
                      isSelected: selected == "Male",
                      onTap: () {
                        setState(() {
                          selected = "Male";
                        });
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => buildavatar(gender: "Male"),
                          ),
                        );
                      },
                    ),
                  ),

                  SizedBox(width: width * 0.03),

                  Expanded(
                    child: avatarCard(
                      label: "Female",
                      imagePath: "assets/images/girlavatar.gif",
                      isSelected: selected == "Female",
                      onTap: () {
                        setState(() {
                          selected = "Male";
                        });
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => buildavatar(gender: "Female"),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget avatarCard({
    required String label,
    required String imagePath,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 50),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.orange, width: isSelected ? 3 : 2),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.asset(
              imagePath,
              width: 150,
              height: 150,
              fit: BoxFit.contain,
            ),
            const SizedBox(height: 20),
            Text(
              label,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}
