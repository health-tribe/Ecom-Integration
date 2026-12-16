# Customer Support & Service Recovery

- **Contact Support (`ContactSupportPage`, `lib/features/settings/presentation/screens/contact_support_page.dart`):** Static contact screen (`support@healthtribe.co.in`, `+919326645053`, `https://healthtribe.co.in/programs`). No ticket API.
- **Bug / Issue Reporting (`BugReportService`, `lib/core/services/bug_report_service.dart`):**
  - User endpoints: `POST /api/bug-reports/`, `GET /api/bug-reports/my`, `GET /api/bug-reports/my/{id}`, `PUT /api/bug-reports/my/{id}`, `DELETE /api/bug-reports/my/{id}`.
- **Gap for Engagement Suppression:** `BugReport` has **no `order_id` or commerce complaint linkage**, and there is no customer support / refund / return case API integrated in Flutter. Suppression of abandoned-cart nudges based on open order complaints is **NOT_AVAILABLE** without backend support-case endpoints.
