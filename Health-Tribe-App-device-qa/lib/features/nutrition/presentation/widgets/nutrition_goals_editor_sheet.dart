import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/utils/calorie_plan_calculator.dart';

/// Shared bottom sheet for customizing daily nutrition calories & macros.
/// Used by Nutrition Diary, Onboarding Step 12, and Settings → Goals.
class NutritionGoalsEditorSheet extends StatefulWidget {
  final NutritionGoals initialGoals;
  final NutritionGoals? recommendedGoals;
  final String title;
  final String subtitle;
  final bool persistImmediately;
  final Future<void> Function(NutritionGoals saved)? onSaved;

  const NutritionGoalsEditorSheet({
    super.key,
    required this.initialGoals,
    this.recommendedGoals,
    this.title = 'Daily Nutrition Goals',
    this.subtitle =
        'Customize your daily calorie and macro targets used across Home, Klik, and Nutrition.',
    this.persistImmediately = true,
    this.onSaved,
  });

  static Future<NutritionGoals?> show(
    BuildContext context, {
    required NutritionGoals initialGoals,
    NutritionGoals? recommendedGoals,
    String title = 'Daily Nutrition Goals',
    String subtitle =
        'Customize your daily calorie and macro targets used across Home, Klik, and Nutrition.',
    bool persistImmediately = true,
    Future<void> Function(NutritionGoals saved)? onSaved,
  }) {
    return showModalBottomSheet<NutritionGoals>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => NutritionGoalsEditorSheet(
        initialGoals: initialGoals,
        recommendedGoals: recommendedGoals,
        title: title,
        subtitle: subtitle,
        persistImmediately: persistImmediately,
        onSaved: onSaved,
      ),
    );
  }

  @override
  State<NutritionGoalsEditorSheet> createState() =>
      _NutritionGoalsEditorSheetState();
}

class _NutritionGoalsEditorSheetState extends State<NutritionGoalsEditorSheet> {
  late final TextEditingController _caloriesCtrl;
  late final TextEditingController _proteinCtrl;
  late final TextEditingController _carbsCtrl;
  late final TextEditingController _fatCtrl;
  late final TextEditingController _fiberCtrl;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final g = widget.initialGoals;
    _caloriesCtrl = TextEditingController(
      text: g.dailyCalories?.round().toString() ?? '',
    );
    _proteinCtrl = TextEditingController(
      text: g.dailyProtein?.round().toString() ?? '',
    );
    _carbsCtrl = TextEditingController(
      text: g.dailyCarbs?.round().toString() ?? '',
    );
    _fatCtrl = TextEditingController(
      text: g.dailyFat?.round().toString() ?? '',
    );
    _fiberCtrl = TextEditingController(
      text: g.dailyFiber?.round().toString() ?? '',
    );
  }

  @override
  void dispose() {
    _caloriesCtrl.dispose();
    _proteinCtrl.dispose();
    _carbsCtrl.dispose();
    _fatCtrl.dispose();
    _fiberCtrl.dispose();
    super.dispose();
  }

  double? _parsePositive(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed < 0) return null;
    return parsed;
  }

  void _applyRecommended() {
    final rec = widget.recommendedGoals;
    if (rec == null) return;
    setState(() {
      _errorText = null;
      _caloriesCtrl.text = rec.dailyCalories?.round().toString() ?? '';
      _proteinCtrl.text = rec.dailyProtein?.round().toString() ?? '';
      _carbsCtrl.text = rec.dailyCarbs?.round().toString() ?? '';
      _fatCtrl.text = rec.dailyFat?.round().toString() ?? '';
      _fiberCtrl.text = rec.dailyFiber?.round().toString() ?? '';
    });
  }

  void _autoSplitMacrosFromCalories() {
    final cal = _parsePositive(_caloriesCtrl.text)?.round();
    if (cal == null || cal < 500 || cal > 10000) {
      setState(() {
        _errorText = 'Enter calories between 500 and 10,000 kcal first.';
      });
      return;
    }
    final split = CaloriePlanCalculator.macrosForCalories(cal);
    setState(() {
      _errorText = null;
      _proteinCtrl.text = split.dailyProtein?.round().toString() ?? '';
      _carbsCtrl.text = split.dailyCarbs?.round().toString() ?? '';
      _fatCtrl.text = split.dailyFat?.round().toString() ?? '';
      _fiberCtrl.text = split.dailyFiber?.round().toString() ?? '';
    });
  }

  Future<void> _save() async {
    final calories = _parsePositive(_caloriesCtrl.text);
    if (calories == null || calories < 500 || calories > 10000) {
      setState(() {
        _errorText = 'Please enter a daily calorie target (500–10,000 kcal).';
      });
      return;
    }

    final updated = NutritionGoals(
      dailyCalories: calories,
      dailyProtein: _parsePositive(_proteinCtrl.text),
      dailyCarbs: _parsePositive(_carbsCtrl.text),
      dailyFat: _parsePositive(_fatCtrl.text),
      dailyFiber: _parsePositive(_fiberCtrl.text),
    );

    setState(() {
      _saving = true;
      _errorText = null;
    });

    try {
      final result = widget.persistImmediately
          ? await NutritionService.updateGoals(updated)
          : updated;
      if (widget.onSaved != null) {
        await widget.onSaved!(result);
      }
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText = error.toString();
      });
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Widget _buildField(
    String label,
    String suffix,
    TextEditingController controller,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.dmSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: const Color(0xFF0F172A),
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: GoogleFonts.dmSans(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF0F172A),
          ),
          decoration: InputDecoration(
            hintText: '0',
            suffixText: suffix,
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(
                color: Color(0xFF14AE5C),
                width: 1.5,
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: GoogleFonts.dmSans(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                ),
                if (widget.recommendedGoals != null)
                  TextButton(
                    onPressed: _saving ? null : _applyRecommended,
                    child: Text(
                      'Reset Plan',
                      style: GoogleFonts.dmSans(
                        color: const Color(0xFF14AE5C),
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              widget.subtitle,
              style: GoogleFonts.dmSans(
                fontSize: 13,
                color: const Color(0xFF64748B),
                height: 1.45,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _buildField('Calories', 'kcal', _caloriesCtrl)),
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: TextButton(
                    onPressed: _saving ? null : _autoSplitMacrosFromCalories,
                    style: TextButton.styleFrom(
                      backgroundColor: const Color(0xFFE8F5E9),
                      foregroundColor: const Color(0xFF14AE5C),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      'Auto Macros',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _buildField('Protein', 'g', _proteinCtrl)),
                const SizedBox(width: 12),
                Expanded(child: _buildField('Carbs', 'g', _carbsCtrl)),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _buildField('Fat', 'g', _fatCtrl)),
                const SizedBox(width: 12),
                Expanded(child: _buildField('Fiber', 'g', _fiberCtrl)),
              ],
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorText!,
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.red.shade700,
                ),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF14AE5C),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        'Save Goals',
                        style: GoogleFonts.dmSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
