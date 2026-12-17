import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/meal_reminder_settings.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/meal_reminder_service.dart';
import 'package:permission_handler/permission_handler.dart';

class MealReminderSettingsPage extends StatefulWidget {
  const MealReminderSettingsPage({super.key});

  @override
  State<MealReminderSettingsPage> createState() => _MealReminderSettingsPageState();
}

class _MealReminderSettingsPageState extends State<MealReminderSettingsPage>
    with WidgetsBindingObserver {
  MealReminderSettings _settings = MealReminderSettings.defaults();
  PermissionStatus _permissionStatus = PermissionStatus.denied;
  bool _isLoading = true;
  bool _isSendingTest = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPermission();
    }
  }

  Future<void> _loadState() async {
    final settings = await MealReminderService.instance.getSettings();
    final status = await MealReminderService.instance.checkPermissionStatus();
    if (mounted) {
      setState(() {
        _settings = settings;
        _permissionStatus = status;
        _isLoading = false;
      });
    }
  }

  Future<void> _checkPermission() async {
    final status = await MealReminderService.instance.checkPermissionStatus();
    if (mounted && status != _permissionStatus) {
      setState(() {
        _permissionStatus = status;
      });
    }
  }

  Future<void> _toggleMaster(bool value) async {
    if (value) {
      var status = await MealReminderService.instance.checkPermissionStatus();
      if (!status.isGranted) {
        status = await MealReminderService.instance.requestPermission();
        setState(() => _permissionStatus = status);
      }

      if (!status.isGranted) {
        if (!mounted) return;
        _showPermissionRecoveryDialog();
        return;
      }
    }

    final newSettings = _settings.copyWith(masterEnabled: value);
    setState(() => _settings = newSettings);
    await MealReminderService.instance.updateSettings(newSettings);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value
                ? 'Meal reminders scheduled for the next 7 days.'
                : 'Meal reminders turned off.',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _setMode(MealReminderMode mode) async {
    final newSettings = _settings.copyWith(mode: mode);
    setState(() => _settings = newSettings);
    await MealReminderService.instance.updateSettings(newSettings);
  }

  Future<void> _toggleBreakfast(bool value) async {
    final newSettings = _settings.copyWith(breakfastEnabled: value);
    setState(() => _settings = newSettings);
    await MealReminderService.instance.updateSettings(newSettings);
  }

  Future<void> _pickBreakfastTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _settings.breakfastFallbackTime,
    );
    if (picked != null) {
      final newSettings = _settings.copyWith(
        breakfastHour: picked.hour,
        breakfastMinute: picked.minute,
      );
      setState(() => _settings = newSettings);
      await MealReminderService.instance.updateSettings(newSettings);
    }
  }

  Future<void> _toggleLunch(bool value) async {
    final newSettings = _settings.copyWith(lunchEnabled: value);
    setState(() => _settings = newSettings);
    await MealReminderService.instance.updateSettings(newSettings);
  }

  Future<void> _pickLunchTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _settings.lunchFallbackTime,
    );
    if (picked != null) {
      final newSettings = _settings.copyWith(
        lunchHour: picked.hour,
        lunchMinute: picked.minute,
      );
      setState(() => _settings = newSettings);
      await MealReminderService.instance.updateSettings(newSettings);
    }
  }

  Future<void> _toggleDinner(bool value) async {
    final newSettings = _settings.copyWith(dinnerEnabled: value);
    setState(() => _settings = newSettings);
    await MealReminderService.instance.updateSettings(newSettings);
  }

  Future<void> _pickDinnerTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _settings.dinnerFallbackTime,
    );
    if (picked != null) {
      final newSettings = _settings.copyWith(
        dinnerHour: picked.hour,
        dinnerMinute: picked.minute,
      );
      setState(() => _settings = newSettings);
      await MealReminderService.instance.updateSettings(newSettings);
    }
  }

  void _showPermissionRecoveryDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Notifications Permission Required',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        content: const Text(
          'Health Tribe needs permission to send meal reminders. Please allow notifications in device settings to receive timely meal prompts.',
          style: TextStyle(fontSize: 14, color: Color(0xFF4A5568)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF14AE5C),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              openAppSettings();
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF14AE5C)),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF242424),
            size: 20,
          ),
        ),
        title: const Text(
          'Meal Reminders',
          style: TextStyle(
            color: Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          children: [
            // Permission Banner (if denied)
            if (!_permissionStatus.isGranted) _buildPermissionWarningBanner(),

            // Master Switch Card
            _buildMasterCard(),

            const SizedBox(height: 16),

            // Mode Selector (Adaptive vs Fixed)
            if (_settings.masterEnabled) ...[
              _buildModeSelectorCard(),
              const SizedBox(height: 16),
            ],

            // Information note regarding 7-day rolling window & adaptive timing
            _buildInfoCard(),

            const SizedBox(height: 24),

            // Meal Individual Switches & Time Pickers
            if (_settings.masterEnabled) ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  'SCHEDULED MEALS & TIMING',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
              const SizedBox(height: 8),

              // Breakfast
              _buildMealCard(
                mealType: NutritionMealType.breakfast,
                title: 'Breakfast',
                icon: Icons.wb_sunny_outlined,
                iconColor: const Color(0xFFF59E0B),
                enabled: _settings.breakfastEnabled,
                effectiveTimeString: _settings.formatTime(_settings.effectiveBreakfastTime),
                fallbackTimeString: _settings.formatTime(_settings.breakfastFallbackTime),
                onToggle: _toggleBreakfast,
                onPickTime: _pickBreakfastTime,
              ),

              const SizedBox(height: 12),

              // Lunch
              _buildMealCard(
                mealType: NutritionMealType.lunch,
                title: 'Lunch',
                icon: Icons.restaurant_outlined,
                iconColor: const Color(0xFF10B981),
                enabled: _settings.lunchEnabled,
                effectiveTimeString: _settings.formatTime(_settings.effectiveLunchTime),
                fallbackTimeString: _settings.formatTime(_settings.lunchFallbackTime),
                onToggle: _toggleLunch,
                onPickTime: _pickLunchTime,
              ),

              const SizedBox(height: 12),

              // Dinner
              _buildMealCard(
                mealType: NutritionMealType.dinner,
                title: 'Dinner',
                icon: Icons.nights_stay_outlined,
                iconColor: const Color(0xFF6366F1),
                enabled: _settings.dinnerEnabled,
                effectiveTimeString: _settings.formatTime(_settings.effectiveDinnerTime),
                fallbackTimeString: _settings.formatTime(_settings.dinnerFallbackTime),
                onToggle: _toggleDinner,
                onPickTime: _pickDinnerTime,
              ),

              const SizedBox(height: 20),

              // Test Notification Verification Card
              _buildTestNotificationCard(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTestNotificationCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFF14AE5C).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.notifications_active_outlined,
                  color: Color(0xFF14AE5C),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Test Notification',
                      style: TextStyle(
                        color: Color(0xFF1E293B),
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Send an instant reminder to verify artwork and actions.',
                      style: TextStyle(
                        color: Color(0xFF64748B),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isSendingTest
                  ? null
                  : () async {
                      setState(() => _isSendingTest = true);
                      final ok = await MealReminderService.instance
                          .triggerTestReminder(immediate: true);
                      if (mounted) {
                        setState(() => _isSendingTest = false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              ok
                                  ? 'Test reminder delivered! Check your notification shade.'
                                  : 'Could not send test reminder. Check permissions in device settings.',
                            ),
                            backgroundColor: ok
                                ? const Color(0xFF14AE5C)
                                : Colors.redAccent,
                          ),
                        );
                      }
                    },
              icon: _isSendingTest
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : const Icon(Icons.send_rounded, size: 16),
              label: Text(_isSendingTest ? 'Sending...' : 'Send Test Reminder Now'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF14AE5C),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeSelectorCard() {
    final isAdaptive = _settings.mode == MealReminderMode.adaptive;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFF3B82F6).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  color: Color(0xFF2563EB),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'Timing Mode',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Choose how your meal reminders are timed',
                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _setMode(MealReminderMode.adaptive),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: isAdaptive ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: isAdaptive
                            ? [
                                BoxShadow(
                                  color: Colors.black.withOpacity(0.05),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                )
                              ]
                            : null,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Adaptive (Smart)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isAdaptive ? FontWeight.w700 : FontWeight.w500,
                          color: isAdaptive ? const Color(0xFF14AE5C) : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    onTap: () => _setMode(MealReminderMode.fixed),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: !isAdaptive ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: !isAdaptive
                            ? [
                                BoxShadow(
                                  color: Colors.black.withOpacity(0.05),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                )
                              ]
                            : null,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Fixed Times',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: !isAdaptive ? FontWeight.w700 : FontWeight.w500,
                          color: !isAdaptive ? const Color(0xFF1E293B) : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            isAdaptive
                ? 'Adaptive mode learns from your eating habits (minimum 4 days in last 14 days) and adjusts by at most 15 minutes per day.'
                : 'Fixed mode sends reminders strictly at your chosen static times.',
            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionWarningBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFED7AA)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Icon(Icons.notifications_off_rounded, color: Color(0xFFEA580C), size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text(
                  'Notifications are disabled',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Color(0xFF9A3412),
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Enable notification permission to receive meal reminders.',
                  style: TextStyle(fontSize: 12, color: Color(0xFFC2410C)),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: openAppSettings,
            child: const Text(
              'Settings',
              style: TextStyle(
                color: Color(0xFFEA580C),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMasterCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFF14AE5C).withOpacity(0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.alarm_on_rounded,
              color: Color(0xFF14AE5C),
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text(
                  'Meal Reminders',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1E293B),
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Get daily alerts to photograph or speak meals',
                  style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: _settings.masterEnabled,
            activeColor: const Color(0xFF14AE5C),
            onChanged: _toggleMaster,
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const [
          Icon(Icons.info_outline_rounded, color: Color(0xFF2563EB), size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Reminders are scheduled for a rolling 7-day window. Whenever you log or skip a meal, its matching reminder is automatically cleared.',
              style: TextStyle(
                fontSize: 12,
                color: Color(0xFF1E40AF),
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMealCard({
    required NutritionMealType mealType,
    required String title,
    required IconData icon,
    required Color iconColor,
    required bool enabled,
    required String effectiveTimeString,
    required String fallbackTimeString,
    required ValueChanged<bool> onToggle,
    required VoidCallback onPickTime,
  }) {
    final isAdaptive = _settings.mode == MealReminderMode.adaptive;
    final hasLearned = _settings.hasLearnedTime(mealType);
    final sourceLabel = _settings.sourceLabel(mealType);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: iconColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E293B),
                  ),
                ),
              ),
              Switch.adaptive(
                value: enabled,
                activeColor: const Color(0xFF14AE5C),
                onChanged: onToggle,
              ),
            ],
          ),
          if (enabled) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Divider(height: 1, color: Color(0xFFF1F5F9)),
            ),
            // Effective reminder time row
            Row(
              children: [
                const Icon(
                  Icons.alarm_rounded,
                  size: 16,
                  color: Color(0xFF14AE5C),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Effective Reminder Time',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E293B),
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F8F0),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    effectiveTimeString,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF14AE5C),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Timing Source Badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: hasLearned
                    ? const Color(0xFFEFF6FF)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    hasLearned ? Icons.bolt_rounded : Icons.history_toggle_off_rounded,
                    size: 13,
                    color: hasLearned ? const Color(0xFF2563EB) : const Color(0xFF64748B),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    sourceLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: hasLearned ? const Color(0xFF1D4ED8) : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Editable Fallback / Fixed Time
            InkWell(
              onTap: onPickTime,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFAFAFA),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    Icon(
                      isAdaptive ? Icons.tune_rounded : Icons.schedule_rounded,
                      size: 16,
                      color: const Color(0xFF64748B),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isAdaptive ? 'Fallback Time' : 'Fixed Time',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                      ),
                    ),
                    Text(
                      fallbackTimeString,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF334155),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 11,
                      color: Color(0xFF94A3B8),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
