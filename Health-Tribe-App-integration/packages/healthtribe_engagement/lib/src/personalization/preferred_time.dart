import '../storage/profile.dart';

int preferredHour(Profile p, {int fallback = 18}) {
  if (p.activityHours.values.fold<int>(0, (a, b) => a + b) < 3) return fallback;
  final entries = p.activityHours.entries.toList()
    ..sort((a, b) {
      final n = b.value.compareTo(a.value);
      return n != 0 ? n : a.key.compareTo(b.key);
    });
  return int.parse(entries.first.key);
}
