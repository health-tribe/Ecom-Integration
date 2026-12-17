import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/models/bug_report_model.dart';
import 'package:health_tribe_app/core/services/bug_report_service.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/issue_reporting_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'selected_language_code': 'en',
    });
  });

  group('Settings Bug Report Relocation Tests', () {
    testWidgets('SettingsPage contains "Report a Bug" tile', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: SettingsPage(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Report a Bug'), findsOneWidget);
      expect(find.text('Support'), findsOneWidget);
    });

    testWidgets('Tapping "Report a Bug" opens IssueReportingPage and pops back', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: SettingsPage(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final reportTile = find.text('Report a Bug');
      expect(reportTile, findsOneWidget);

      await tester.ensureVisible(reportTile);
      await tester.pumpAndSettle();
      await tester.tap(reportTile);
      await tester.pumpAndSettle();

      // IssueReportingPage is opened
      expect(find.byType(IssueReportingPage), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && (w.data == 'Issue Reporting' || w.data == 'Report Issue'),
        ),
        findsOneWidget,
      );

      // Back button pops back to SettingsPage
      final backButton = find.byType(IconButton).first;
      await tester.tap(backButton);
      await tester.pumpAndSettle();

      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
    });

    test('Bug report model contract and categories remain intact', () {
      expect(BugReportCategory.bug.apiValue, 'BUG');
      expect(BugReportCategory.crash.apiValue, 'CRASH');
      expect(BugReportCategory.uiIssue.apiValue, 'UI_ISSUE');
      expect(BugReportPriority.high.apiValue, 'HIGH');
      expect(BugReportStatus.open.apiValue, 'OPEN');

      final report = BugReport.fromJson({
        'id': 'rpt_123',
        'title': 'Test Issue',
        'description': 'Description text',
        'category': 'BUG',
        'priority': 'HIGH',
        'status': 'OPEN',
      });

      expect(report.id, 'rpt_123');
      expect(report.title, 'Test Issue');
      expect(report.category, BugReportCategory.bug);
      expect(report.priority, BugReportPriority.high);
      expect(report.status, BugReportStatus.open);
    });
  });
}
