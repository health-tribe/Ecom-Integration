import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';

class VitalLogSheet extends StatefulWidget {
  final VoidCallback onSaved;
  final String? initialMetric;
  const VitalLogSheet({super.key, required this.onSaved, this.initialMetric});

  @override
  State<VitalLogSheet> createState() => _VitalLogSheetState();
}

class _VitalLogSheetState extends State<VitalLogSheet> {
  late String _metricType;
  final _valueCtrl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _metricType = widget.initialMetric ?? 'weight';
  }

  static const _metrics = {
    'weight': {'unit': 'kg', 'icon': Icons.monitor_weight_outlined},
    'blood_pressure': {'unit': 'mmHg', 'icon': Icons.favorite_outline},
    'blood_sugar': {'unit': 'mg/dL', 'icon': Icons.water_drop_outlined},
    'heart_rate': {'unit': 'bpm', 'icon': Icons.favorite_border},
    'sleep': {'unit': 'hrs', 'icon': Icons.bedtime_outlined},
    'steps': {'unit': 'steps', 'icon': Icons.directions_walk},
    'vitamins': {'unit': 'ng/mL', 'icon': Icons.medication_outlined},
    'cholesterol': {'unit': 'mg/dL', 'icon': Icons.analytics_outlined},
    'iron': {'unit': 'µg/dL', 'icon': Icons.bloodtype_outlined},
  };

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(
                color: AppColors.textMuted.withOpacity(0.3),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Log Vital',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 20),

            // Metric picker
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _metrics.entries.map((e) {
                final selected = _metricType == e.key;
                return GestureDetector(
                  onTap: () => setState(() => _metricType = e.key),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: selected ? AppColors.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected
                            ? AppColors.primary
                            : AppColors.textMuted.withOpacity(0.3),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          e.value['icon'] as IconData,
                          size: 18,
                          color: selected
                              ? Colors.white
                              : AppColors.textSecondary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          e.key
                              .replaceAll('_', ' ')
                              .split(' ')
                              .map(
                                (w) => '${w[0].toUpperCase()}${w.substring(1)}',
                              )
                              .join(' '),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? Colors.white
                                : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),

            const SizedBox(height: 20),
            TextField(
              controller: _valueCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Value',
                suffixText: _metrics[_metricType]!['unit'] as String,
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Save'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (_valueCtrl.text.isEmpty) return;
    setState(() => _saving = true);
    await ApiService.authPost(
      'api/health/vitals',
      body: {
        'metric_type': _metricType,
        'value': double.tryParse(_valueCtrl.text) ?? 0,
        'unit': _metrics[_metricType]!['unit'],
        'source': 'manual',
      },
    );
    setState(() => _saving = false);
    widget.onSaved();
  }
}
