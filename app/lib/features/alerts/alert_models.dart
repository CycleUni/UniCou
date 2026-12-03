/// Learning alerts 學習預警 (T-ALT-01～05, SDD §22.23). Staff only: students never see alerts.
library;

/// Rules in display order (the API's ALERT_RULES).
const alertRules = ['consecutive_absence', 'absence_rate', 'answer_rate', 'grade', 'overdue_homework'];

/// Alert handling states (the API's ALERT_STATUSES).
const alertStatuses = ['open', 'cared', 'resolved'];

int _int(Object? v, int fallback) => v is num ? v.toInt() : fallback;

/// One rule's switch and thresholds; [values] holds the rule's numeric fields (count, percent, min_sheets, recent, below).
class AlertRuleConfig {
  const AlertRuleConfig({required this.enabled, required this.values});

  final bool enabled;
  final Map<String, int> values;

  AlertRuleConfig copyWith({bool? enabled, Map<String, int>? values}) =>
      AlertRuleConfig(enabled: enabled ?? this.enabled, values: values ?? this.values);

  Map<String, Object?> toJson() => {'enabled': enabled, ...values};
}

/// The numeric fields of each rule with their defaults (the API's DEFAULT_ALERT_CONFIG) and allowed range.
const alertRuleFields = <String, Map<String, (int, int, int)>>{
  'consecutive_absence': {'count': (2, 2, 20)},
  'absence_rate': {'percent': (20, 1, 100), 'min_sheets': (3, 1, 50)},
  'answer_rate': {'recent': (5, 1, 100), 'percent': (50, 1, 100)},
  'grade': {'below': (60, 1, 100)},
  'overdue_homework': {'count': (1, 1, 20)},
};

/// `GET|PUT /courses/{cid}/alert-settings`.
class AlertSettings {
  const AlertSettings({required this.enabled, required this.rules, this.department, this.rev = 0});

  factory AlertSettings.fromJson(Map<String, dynamic> j) => AlertSettings(
    enabled: j['enabled'] != false,
    rules: {
      for (final r in alertRules)
        r: () {
          final m = Map<String, dynamic>.from(j[r] as Map? ?? const {});
          return AlertRuleConfig(
            enabled: m['enabled'] != false,
            values: {for (final f in alertRuleFields[r]!.entries) f.key: _int(m[f.key], f.value.$1)},
          );
        }(),
    },
    department: j['department'] as String?,
    rev: _int(j['rev'], 0),
  );

  final bool enabled;
  final Map<String, AlertRuleConfig> rules;
  final String? department;
  final int rev;

  Map<String, Object?> toJson() => {
    'rev': rev,
    'enabled': enabled,
    for (final r in alertRules) r: rules[r]!.toJson(),
    'department': department,
  };
}

/// `GET /courses/{cid}/alerts` row.
class LearningAlert {
  const LearningAlert({
    required this.id,
    required this.userId,
    required this.displayName,
    required this.rule,
    required this.value,
    required this.threshold,
    required this.status,
    required this.triggeredAt,
    required this.rev,
    this.studentNo,
    this.seatNo,
    this.note,
    this.clearedAt,
    this.handledAt,
    this.handledByName,
    this.careSentAt,
  });

  factory LearningAlert.fromJson(Map<String, dynamic> j) => LearningAlert(
    id: j['id'] as String,
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    studentNo: j['student_no'] as String?,
    seatNo: (j['seat_no'] as num?)?.toInt(),
    rule: j['rule'] as String,
    value: (j['value'] as num?)?.toDouble() ?? 0,
    threshold: (j['threshold'] as num?)?.toDouble() ?? 0,
    status: j['status'] as String? ?? 'open',
    note: j['note'] as String?,
    triggeredAt: _int(j['triggered_at'], 0),
    clearedAt: (j['cleared_at'] as num?)?.toInt(),
    handledAt: (j['handled_at'] as num?)?.toInt(),
    handledByName: j['handled_by_name'] as String?,
    careSentAt: (j['care_sent_at'] as num?)?.toInt(),
    rev: _int(j['rev'], 0),
  );

  final String id;
  final String userId;
  final String displayName;
  final String? studentNo;
  final int? seatNo;
  final String rule;
  final double value;
  final double threshold;
  final String status;
  final String? note;
  final int triggeredAt;
  final int? clearedAt;
  final int? handledAt;
  final String? handledByName;
  final int? careSentAt;
  final int rev;

  String get studentLabel => [?studentNo, displayName].join(' ');
}

class AlertList {
  const AlertList({required this.results, required this.counts});

  factory AlertList.fromJson(Map<String, dynamic> j) {
    final c = Map<String, dynamic>.from(j['counts'] as Map? ?? const {});
    return AlertList(
      results: [for (final r in j['results'] as List<dynamic>? ?? const []) LearningAlert.fromJson(Map<String, dynamic>.from(r as Map))],
      counts: {for (final s in alertStatuses) s: _int(c[s], 0)},
    );
  }

  final List<LearningAlert> results;
  final Map<String, int> counts;
}
