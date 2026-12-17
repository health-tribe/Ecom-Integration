import 'dart:math' as math;

String indianDigits(int number) {
  final digits = number.toString();
  if (digits.length <= 3) return digits;
  final split = digits.length - 3;
  final leading = digits.substring(0, split);
  final groups = <String>[];
  for (var end = leading.length; end > 0; end -= 2) {
    groups.insert(0, leading.substring(math.max(0, end - 2), end));
  }
  return [...groups, digits.substring(split)].join(',');
}

String money(int paise) {
  final absolute = paise.abs();
  final rupees = indianDigits(absolute ~/ 100);
  final cents = absolute % 100;
  final suffix = cents == 0 ? '' : '.${cents.toString().padLeft(2, '0')}';
  return '${paise < 0 ? '−' : ''}₹$rupees$suffix';
}

String displayTime(DateTime value) {
  final local = value.toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.day} ${months[local.month - 1]}, $hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
}
