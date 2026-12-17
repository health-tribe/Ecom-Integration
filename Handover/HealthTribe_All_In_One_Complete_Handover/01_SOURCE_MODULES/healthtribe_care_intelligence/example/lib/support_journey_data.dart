import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';

enum JourneyStep {
  helpCentre,
  supportChat,
  reportProblem,
  safetyEscalation,
  callbackBooking,
  myRequests,
}

class JourneyCategoryOption {
  const JourneyCategoryOption({
    required this.code,
    required this.title,
    required this.subtitle,
    this.isSafetyCritical = false,
  });

  final String code;
  final String title;
  final String subtitle;
  final bool isSafetyCritical;
}

class JourneySampleScenario {
  const JourneySampleScenario({
    required this.label,
    required this.message,
  });

  final String label;
  final String message;
}

class SubmittedSupportRequest {
  const SubmittedSupportRequest({
    required this.id,
    required this.type,
    required this.title,
    required this.summary,
    required this.statusLabel,
    required this.createdAtLabel,
    this.contextLabel,
    this.categoryCode,
    this.callbackWindow,
    this.isUrgentP0 = false,
    this.mlPayload,
  });

  final String id;
  final String type;
  final String title;
  final String summary;
  final String statusLabel;
  final String createdAtLabel;
  final String? contextLabel;
  final String? categoryCode;
  final String? callbackWindow;
  final bool isUrgentP0;
  final Map<String, dynamic>? mlPayload;
}

class SupportJourneyCatalog {
  const SupportJourneyCatalog._();

  static const String demoAccountId = 'example-demo-user';
  static const String verifiedContactMasked = '•••• 7842';

  static const List<AuthorizedContextRecord> demoRecords = [
    AuthorizedContextRecord(
      entityType: 'ORDER',
      entityId: 'HT10248',
      accountId: demoAccountId,
      displayLabel: 'Order #HT10248 · Whey Isolate + Shaker',
      externalRef: 'HT10248',
      awbNumber: 'AWB99881234',
      paymentRef: '435019283746',
      sku: 'HT-WHEY-1KG',
      statusLabel: 'Delivered · Dec 14',
    ),
    AuthorizedContextRecord(
      entityType: 'ORDER',
      entityId: 'HT10249',
      accountId: demoAccountId,
      displayLabel: 'Order #HT10249 · Multivitamin Pack',
      externalRef: 'HT10249',
      awbNumber: 'AWB99884567',
      sku: 'HT-MULTI-60',
      statusLabel: 'Out for Delivery',
    ),
    AuthorizedContextRecord(
      entityType: 'PAYMENT',
      entityId: 'PAY-8821',
      accountId: demoAccountId,
      displayLabel: 'UPI Payment · UTR 435019283746 (₹1,899)',
      paymentRef: '435019283746',
      statusLabel: 'Pending Reconciliation',
    ),
  ];

  static const List<JourneyCategoryOption> categories = [
    JourneyCategoryOption(
      code: 'ORDER_DELAY',
      title: 'Order & Delivery',
      subtitle: 'Late delivery, tracking, or shipment update',
    ),
    JourneyCategoryOption(
      code: 'PAYMENT_BILLING',
      title: 'Payment & Refund',
      subtitle: 'Amount debited, UTR check, or refund status',
    ),
    JourneyCategoryOption(
      code: 'DAMAGED_MISSING',
      title: 'Damaged or Missing Item',
      subtitle: 'Wrong SKU, broken seal, or missing unit',
    ),
    JourneyCategoryOption(
      code: 'WALLET_REWARDS',
      title: 'Wallet & Rewards',
      subtitle: 'Health Tribe coins (1000:1) or promo credit',
    ),
    JourneyCategoryOption(
      code: 'FOOD_SAFETY_ALERT',
      title: 'Urgent Product Safety (P0)',
      subtitle: 'Adverse reaction, contamination, or expiry issue',
      isSafetyCritical: true,
    ),
  ];

  static const List<JourneySampleScenario> sampleScenarios = [
    JourneySampleScenario(
      label: 'Payment / UTR (Hinglish)',
      message:
          'Payment cut gaya but order HT10248 confirm nahi hua UTR 435019283746',
    ),
    JourneySampleScenario(
      label: 'Missing / Damaged Item',
      message:
          'Order HT10249 received with broken seal and missing shaker bottle',
    ),
    JourneySampleScenario(
      label: 'Multi-Order Ambiguity',
      message:
          'Please check refund and delivery status for HT10248 and HT10249',
    ),
    JourneySampleScenario(
      label: 'Safety Escalation (P0)',
      message:
          'Having severe stomach pain and allergic rash after taking product from HT10248',
    ),
  ];

  static const List<String> istCallbackWindows = [
    'Morning · 09:00–12:00 IST',
    'Afternoon · 12:00–15:00 IST',
    'Evening · 15:00–18:00 IST',
    'Any available window (Advisory)',
  ];
}
