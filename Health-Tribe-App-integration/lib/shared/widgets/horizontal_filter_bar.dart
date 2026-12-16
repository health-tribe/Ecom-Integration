import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Reusable flat horizontal filter chip bar for categories, difficulties, weeks, etc.
class HorizontalFilterBar<T> extends StatelessWidget {
  final List<T> items;
  final T selectedItem;
  final String Function(T item) labelBuilder;
  final ValueChanged<T> onSelected;
  final Color activeColor;
  final Color inactiveColor;
  final Color activeTextColor;
  final Color inactiveTextColor;
  final EdgeInsetsGeometry padding;
  final double height;
  final bool showClearIconOnActive;

  const HorizontalFilterBar({
    super.key,
    required this.items,
    required this.selectedItem,
    required this.labelBuilder,
    required this.onSelected,
    this.activeColor = const Color(0xFF0FA958),
    this.inactiveColor = const Color(0xFFF1F5F9),
    this.activeTextColor = Colors.white,
    this.inactiveTextColor = const Color(0xFF64748B),
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.height = 38,
    this.showClearIconOnActive = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: padding,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = items[index];
          final isSelected = item == selectedItem;

          return GestureDetector(
            onTap: () => onSelected(item),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: isSelected ? activeColor : inactiveColor,
                borderRadius: BorderRadius.circular(height / 2),
                border: Border.all(
                  color: isSelected ? activeColor : const Color(0xFFE2E8F0),
                  width: 1,
                ),
              ),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    labelBuilder(item),
                    style: GoogleFonts.dmSans(
                      fontSize: 12.5,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: isSelected ? activeTextColor : inactiveTextColor,
                    ),
                  ),
                  if (isSelected && showClearIconOnActive) ...[
                    const SizedBox(width: 6),
                    Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: activeTextColor,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
