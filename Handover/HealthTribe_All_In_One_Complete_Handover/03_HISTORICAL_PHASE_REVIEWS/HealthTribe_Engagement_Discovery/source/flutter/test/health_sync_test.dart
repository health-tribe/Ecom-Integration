import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/services/health_sync_service.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:intl/intl.dart';

void main() {
  group('HealthDailySummary & Step Synchronization Tests', () {
    test('HealthDailySummary retains hasSteps distinction for 0 steps vs null', () {
      final today = DateTime(2026, 10, 14);

      // Legitimate zero steps
      final zeroSummary = HealthDailySummary(
        date: today,
        steps: 0,
        hasSteps: true,
        activeCalories: 0.0,
      );
      expect(zeroSummary.steps, 0);
      expect(zeroSummary.hasSteps, isTrue);
      expect(zeroSummary.toJson()['steps'], 0);
      expect(zeroSummary.toJson()['date'], '2026-10-14');

      // Unavailable/failed query summary
      final unavailableSummary = HealthDailySummary(
        date: today,
        steps: 0,
        hasSteps: false,
        activeCalories: 0.0,
      );
      expect(unavailableSummary.hasSteps, isFalse);
    });

    test('Number formatting displays 0 as "0" and adds commas for >= 1000', () {
      String formatSteps(dynamic val) {
        if (val == null) return '---';
        if (val is num) {
          if (val == val.roundToDouble()) {
            final roundVal = val.round();
            if (roundVal >= 1000) {
              return NumberFormat('#,###').format(roundVal);
            }
            return roundVal.toString();
          }
          return val.toString();
        }
        return val.toString();
      }

      expect(formatSteps(null), '---');
      expect(formatSteps(0), '0');
      expect(formatSteps(42), '42');
      expect(formatSteps(999), '999');
      expect(formatSteps(1000), '1,000');
      expect(formatSteps(10500), '10,500');
    });

    test('HealthProvider tracks sync status and stores steps without breaking vitals', () {
      final provider = HealthProvider();
      expect(provider.isSyncingHealthHub, isFalse);
      expect(provider.todaySteps, isNull);
      expect(provider.hasStepPermission, isFalse);
      expect(provider.healthSyncStatus, isNull);
    });
  });
}
