import '../core/config.dart';
import '../models/models.dart';
import '../models/snapshots.dart';
import '../storage/profile.dart';

class RuleContext {
  final Profile profile;
  final DateTime now;
  final EngagementConfig config;
  final CalendarPolicy calendar;
  final DomainSnapshots snapshots;
  const RuleContext(
      this.profile, this.now, this.config, this.calendar, this.snapshots);
  T? fresh<T>(Snapshot<T>? s) =>
      s != null && s.fresh(profile.accountId, now, config.freshness)
          ? s.value
          : null;
  Candidate candidate(String rule, String instance, Domain domain, int priority,
          DateTime due, DateTime expires, RouteTarget route,
          {String? entityId, String? messageId}) =>
      Candidate(
          key: '$rule:$instance',
          messageId: messageId ?? rule,
          domain: domain,
          priority: config.priority(rule, priority),
          due: due,
          expires: expires,
          route: route,
          entityId: entityId);
}

abstract interface class EngagementRule {
  List<Candidate> evaluate(RuleContext context);
}
