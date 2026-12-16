import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:health_tribe_app/core/services/expert_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';
import '../../../shared/widgets/api_error_state.dart';

class ExpertDetailScreen extends StatefulWidget {
  final String expertId;
  const ExpertDetailScreen({super.key, required this.expertId});

  @override
  State<ExpertDetailScreen> createState() => _ExpertDetailScreenState();
}

class _ExpertDetailScreenState extends State<ExpertDetailScreen> {
  static const List<int> _allowedDurations = <int>[15, 30, 45, 60];

  final TextEditingController _notesController = TextEditingController();

  ExpertDetail? _expert;
  List<Map<String, dynamic>> _availability = <Map<String, dynamic>>[];

  bool _loading = true;
  bool _booking = false;
  String? _error;

  DateTime? _selectedDate;
  String? _selectedSlot;
  int _durationMinutes = 30;

  @override
  void initState() {
    super.initState();
    _selectedDate = DateTime.now();
    _load();
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final results = await Future.wait([
        ExpertService.getExpertDetail(widget.expertId),
        ExpertService.getAvailability(widget.expertId),
      ]);

      if (!mounted) return;

      final detail = results[0] as ExpertDetail;
      final availability = (results[1] as List<Map<String, dynamic>>);

      setState(() {
        _expert = detail;
        _availability = availability.isNotEmpty
            ? availability
            : detail.availability;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _formatError(error);
      });
    }
  }

  List<String> _generateSlots() {
    if (_selectedDate == null) return const [];

    final date = DateTime(
      _selectedDate!.year,
      _selectedDate!.month,
      _selectedDate!.day,
    );
    final dayOfWeek = date.weekday % 7; // Sunday = 0
    final now = DateTime.now();
    final isToday = _isSameDate(date, now);
    final slots = <String>{};

    for (final item in _availability) {
      final isRecurring = _boolValue(item['is_recurring']);
      final slotDay = _intValue(item['day_of_week']);

      if (isRecurring || item.containsKey('day_of_week')) {
        if (slotDay != null && slotDay != dayOfWeek) {
          continue;
        }
        final start = _parseTimeValue(item['start_time'] ?? item['start']);
        final end = _parseTimeValue(item['end_time'] ?? item['end']);
        if (start == null || end == null) continue;
        _appendSlots(slots, date, start, end, isToday: isToday, now: now);
        continue;
      }

      final startsAt = _parseDateTimeValue(
        item['starts_at'] ?? item['start_at'] ?? item['scheduled_at'],
      );
      final endsAt = _parseDateTimeValue(item['ends_at'] ?? item['end_at']);

      if (startsAt == null) continue;
      if (!_isSameDate(date, startsAt)) continue;

      if (endsAt == null || endsAt.isBefore(startsAt)) {
        final text = DateFormat('HH:mm').format(startsAt);
        if (!isToday || startsAt.isAfter(now)) {
          slots.add(text);
        }
        continue;
      }

      _appendSlots(
        slots,
        date,
        TimeOfDay(hour: startsAt.hour, minute: startsAt.minute),
        TimeOfDay(hour: endsAt.hour, minute: endsAt.minute),
        isToday: isToday,
        now: now,
      );
    }

    final sorted = slots.toList()
      ..sort((a, b) => _slotMinutes(a).compareTo(_slotMinutes(b)));
    return sorted;
  }

  void _appendSlots(
    Set<String> slots,
    DateTime date,
    TimeOfDay start,
    TimeOfDay end, {
    required bool isToday,
    required DateTime now,
  }) {
    final startMinutes = start.hour * 60 + start.minute;
    final endMinutes = end.hour * 60 + end.minute;
    if (endMinutes <= startMinutes) return;

    for (var minute = startMinutes; minute < endMinutes; minute += 30) {
      final slotTime = DateTime(
        date.year,
        date.month,
        date.day,
        minute ~/ 60,
        minute % 60,
      );
      if (!isToday || slotTime.isAfter(now)) {
        slots.add(DateFormat('HH:mm').format(slotTime));
      }
    }
  }

  Future<void> _bookAppointment() async {
    if (_selectedDate == null || _selectedSlot == null) return;

    final parts = _selectedSlot!.split(':');
    if (parts.length < 2) return;

    final localScheduled = DateTime(
      _selectedDate!.year,
      _selectedDate!.month,
      _selectedDate!.day,
      int.tryParse(parts[0]) ?? 0,
      int.tryParse(parts[1]) ?? 0,
    );

    if (localScheduled.isBefore(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please choose a future slot.')),
      );
      return;
    }

    setState(() => _booking = true);
    try {
      await ExpertService.bookAppointment(
        expertId: widget.expertId,
        scheduledAtUtc: localScheduled.toUtc(),
        durationMinutes: _durationMinutes,
        notes: _notesController.text.trim(),
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Appointment booked successfully!')),
      );
      Navigator.pop(context);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_formatError(error))),
      );
    } finally {
      if (!mounted) return;
      setState(() => _booking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Expert Details')),
        body: ApiErrorState(onRetry: _load),
      );
    }

    if (_expert == null) {
      return const Scaffold(body: ApiErrorState());
    }

    final expert = _expert!;
    final slots = _generateSlots();

    return Scaffold(
      appBar: AppBar(
        title: Text(expert.fullName.isNotEmpty ? expert.fullName : 'Expert'),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: CircleAvatar(
                radius: 50,
                backgroundImage: expert.avatarUrl.isNotEmpty
                    ? CachedNetworkImageProvider(expert.avatarUrl)
                    : null,
                backgroundColor: AppColors.primaryLight.withOpacity(0.2),
                child: expert.avatarUrl.isEmpty
                    ? Text(
                        _initial(expert.fullName),
                        style: TextStyle(
                          fontSize: 36,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                expert.fullName,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
            ),
            if (expert.categoryName.isNotEmpty)
              Center(
                child: Text(
                  expert.categoryName,
                  style: TextStyle(
                    color: AppColors.primaryLight,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            if (expert.bio.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkSurfaceElevated : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isDark ? AppColors.darkBorder : AppColors.border,
                    width: 0.5,
                  ),
                ),
                child: Text(
                  expert.bio,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            if (expert.specializations.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(
                'Specializations',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: expert.specializations
                    .map(
                      (item) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withOpacity(0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          item,
                          style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w500,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
            if (expert.certifications.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(
                'Certifications',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              ...expert.certifications.map(
                (certification) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.verified_outlined,
                        size: 18,
                        color: AppColors.primaryLight,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          certification,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 22),
            Text(
              'Book a Session',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 80,
              child: ListView.builder(
                physics: const BouncingScrollPhysics(),
                scrollDirection: Axis.horizontal,
                itemCount: 30,
                itemBuilder: (_, i) {
                  final date = DateTime.now().add(Duration(days: i));
                  final isSelected = _isSameDate(_selectedDate, date);
                  return GestureDetector(
                    onTap: () => setState(() {
                      _selectedDate = date;
                      _selectedSlot = null;
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 60,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.primary
                            : (isDark
                                  ? AppColors.darkSurfaceElevated
                                  : Colors.white),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected
                              ? AppColors.primary
                              : (isDark
                                    ? AppColors.darkBorder
                                    : AppColors.border),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            DateFormat('EEE').format(date),
                            style: TextStyle(
                              fontSize: 12,
                              color: isSelected
                                  ? Colors.white70
                                  : AppColors.textMuted,
                            ),
                          ),
                          Text(
                            '${date.day}',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: isSelected ? Colors.white : null,
                            ),
                          ),
                          Text(
                            DateFormat('MMM').format(date),
                            style: TextStyle(
                              fontSize: 11,
                              color: isSelected
                                  ? Colors.white70
                                  : AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Duration',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: _allowedDurations
                  .map(
                    (duration) => ChoiceChip(
                      selected: _durationMinutes == duration,
                      onSelected: (_) =>
                          setState(() => _durationMinutes = duration),
                      label: Text('$duration min'),
                      selectedColor: AppColors.primary,
                      labelStyle: TextStyle(
                        color: _durationMinutes == duration
                            ? Colors.white
                            : AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 16),
            Text(
              'Available Slots',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_selectedDate != null)
              slots.isEmpty
                  ? Container(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No available slots for this date',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    )
                  : Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: slots.map((slot) {
                        final isSelected = _selectedSlot == slot;
                        return GestureDetector(
                          onTap: () => setState(() => _selectedSlot = slot),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? AppColors.primary
                                  : (isDark
                                        ? AppColors.darkSurfaceElevated
                                        : Colors.white),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? AppColors.primary
                                    : (isDark
                                          ? AppColors.darkBorder
                                          : AppColors.border),
                              ),
                            ),
                            child: Text(
                              slot,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: isSelected
                                    ? Colors.white
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
            const SizedBox(height: 16),
            TextField(
              controller: _notesController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                hintText: 'Add notes for the expert (optional)',
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _selectedSlot != null && !_booking
                    ? _bookAppointment
                    : null,
                child: _booking
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Confirm Booking'),
              ),
            ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  String _formatError(Object error) {
    final message = error.toString().trim();
    const prefix = 'Exception:';
    if (message.startsWith(prefix)) {
      return message.substring(prefix.length).trim();
    }
    return message.isEmpty ? 'Something went wrong. Please try again.' : message;
  }

  String _initial(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return 'E';
    return trimmed.substring(0, 1).toUpperCase();
  }

  bool _isSameDate(DateTime? a, DateTime? b) {
    if (a == null || b == null) return false;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  bool _boolValue(dynamic value) {
    if (value is bool) return value;
    final text = value?.toString().toLowerCase().trim() ?? '';
    return text == 'true' || text == '1' || text == 'yes';
  }

  int? _intValue(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  DateTime? _parseDateTimeValue(dynamic value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    return DateTime.tryParse(text)?.toLocal();
  }

  TimeOfDay? _parseTimeValue(dynamic value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;

    final dateValue = DateTime.tryParse(text);
    if (dateValue != null) {
      final local = dateValue.toLocal();
      return TimeOfDay(hour: local.hour, minute: local.minute);
    }

    final match = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(text);
    if (match == null) return null;

    final hour = int.tryParse(match.group(1) ?? '');
    final minute = int.tryParse(match.group(2) ?? '');
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return TimeOfDay(hour: hour, minute: minute);
  }

  int _slotMinutes(String slot) {
    final parts = slot.split(':');
    if (parts.length < 2) return 0;
    final hour = int.tryParse(parts[0]) ?? 0;
    final minute = int.tryParse(parts[1]) ?? 0;
    return hour * 60 + minute;
  }
}
