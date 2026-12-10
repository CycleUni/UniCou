import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';

/// `GET /activities/{aid}/item-analysis` (SDD §22.35): how well each question of the settled run worked.
class ItemAnalysis {
  const ItemAnalysis({
    required this.respondentCount,
    required this.items,
    this.minRespondents = 10,
    this.minForDiscrimination = 20,
    this.minItems = 4,
    this.misconceptionStatus = MisconceptionStatus.none,
    this.misconceptions = const [],
  });

  factory ItemAnalysis.fromJson(Map<String, dynamic> j) {
    final t = Map<String, dynamic>.from(j['thresholds'] as Map? ?? const {});
    final items = _list(j['items']);
    return ItemAnalysis(
      respondentCount: _int(j['respondent_count']),
      minRespondents: _int(t['min_respondents'], 10),
      minForDiscrimination: _int(t['min_respondents_discrimination'], 20),
      minItems: _int(t['min_items_discrimination'], 4),
      items: [for (var i = 0; i < items.length; i++) AnalysedItem.fromJson(items[i], i + 1)],
      misconceptionStatus: switch (j['misconception_status']) {
        'ok' => MisconceptionStatus.ok,
        'insufficient_data' => MisconceptionStatus.insufficientData,
        _ => MisconceptionStatus.none,
      },
      misconceptions: [for (final m in _list(j['misconceptions'])) Misconception.fromJson(m)],
    );
  }

  final int respondentCount;
  final int minRespondents;
  final int minForDiscrimination;
  final int minItems;

  /// In the activity's question order.
  final List<AnalysedItem> items;

  final MisconceptionStatus misconceptionStatus;

  /// Most common first (SDD §22.41.1).
  final List<Misconception> misconceptions;

  /// Questions with something to check first (most serious first), then the rest in their own order.
  List<AnalysedItem> get byPriority {
    final flagged =
        [
          for (final i in items)
            if (i.flags.isNotEmpty) i,
        ]..sort((a, b) {
          final s = a.flags.first.index.compareTo(b.flags.first.index);
          return s != 0 ? s : a.number.compareTo(b.number);
        });
    return [
      ...flagged,
      for (final i in items)
        if (i.flags.isEmpty) i,
    ];
  }
}

/// Question flags, most serious first. Unknown ones (a newer server) are ignored.
enum ItemFlag {
  possibleMiskey('possible_miskey'),
  negativeDiscrimination('negative_discrimination'),
  tooHard('too_hard'),
  lowDiscrimination('low_discrimination'),
  unusedDistractor('unused_distractor'),
  tooEasy('too_easy');

  const ItemFlag(this.wire);
  final String wire;
}

enum OptionFlag {
  possibleMiskey('possible_miskey'),
  attractsStrong('attracts_strong'),
  unusedDistractor('unused_distractor');

  const OptionFlag(this.wire);
  final String wire;
}

enum ItemStatus { ok, insufficientData, notScored }

/// `none`: no wrong option is tagged.
enum MisconceptionStatus { none, insufficientData, ok }

/// One tagged misunderstanding: how many chose an answer carrying it, out of those asked.
class Misconception {
  const Misconception({
    required this.label,
    required this.count,
    required this.respondentCount,
    required this.share,
    this.itemIds = const [],
  });

  factory Misconception.fromJson(Map<String, dynamic> j) => Misconception(
    label: j['label'] as String? ?? '',
    count: _int(j['count']),
    respondentCount: _int(j['respondent_count']),
    share: (j['share'] as num?)?.toDouble() ?? 0,
    itemIds: [for (final i in _list(j['items'])) i['item_id'] as String],
  );

  final String label;
  final int count;
  final int respondentCount;
  final double share;

  /// Questions where someone chose it, most often first.
  final List<String> itemIds;
}

class AnalysedItem {
  const AnalysedItem({
    required this.itemId,
    required this.number,
    required this.type,
    required this.prompt,
    required this.status,
    this.respondentCount = 0,
    this.blankCount,
    this.otherCount,
    this.correctCount,
    this.correctRate,
    this.discrimination,
    this.discriminationUnavailable,
    this.groupSize,
    this.options = const [],
    this.flags = const [],
    this.wrongPattern,
  });

  factory AnalysedItem.fromJson(Map<String, dynamic> j, int number) {
    final wire = [for (final f in j['flags'] as List<dynamic>? ?? const []) '$f'];
    return AnalysedItem(
      wrongPattern: WrongPattern.fromJson(j['wrong_pattern']),
      itemId: j['item_id'] as String,
      number: number,
      type: j['type'] as String? ?? 'single',
      prompt: j['prompt'] as String? ?? '',
      status: switch (j['status']) {
        'insufficient_data' => ItemStatus.insufficientData,
        'not_scored' => ItemStatus.notScored,
        _ => ItemStatus.ok,
      },
      respondentCount: _int(j['respondent_count']),
      blankCount: (j['blank_count'] as num?)?.toInt(),
      otherCount: (j['other_count'] as num?)?.toInt(),
      correctCount: (j['correct_count'] as num?)?.toInt(),
      correctRate: (j['correct_rate'] as num?)?.toDouble(),
      discrimination: (j['discrimination'] as num?)?.toDouble(),
      discriminationUnavailable: j['discrimination_unavailable'] as String?,
      groupSize: (j['group_size'] as num?)?.toInt(),
      options: [for (final o in _list(j['options'])) AnalysedOption.fromJson(o)],
      flags: [
        for (final f in ItemFlag.values)
          if (wire.contains(f.wire)) f,
      ],
    );
  }

  final String itemId;

  /// 1-based position in the activity.
  final int number;
  final String type;
  final String prompt;
  final ItemStatus status;
  final int respondentCount;
  final int? blankCount;
  final int? otherCount;
  final int? correctCount;
  final double? correctRate;

  /// Share correct in the upper group minus that in the lower group.
  final double? discrimination;

  /// `too_few_respondents` | `too_few_items` | `no_spread`.
  final String? discriminationUnavailable;
  final int? groupSize;
  final List<AnalysedOption> options;

  /// Most serious first.
  final List<ItemFlag> flags;

  /// What to do about the wrong answers; null = nothing to suggest.
  final WrongPattern? wrongPattern;
}

/// How the wrong answers spread (SDD §22.41.3). Only the two patterns that come with advice are kept; too little
/// data or an unclear spread is null.
class WrongPattern {
  const WrongPattern.concentrated(String this.optionId, double this.topShare);
  const WrongPattern.scattered() : optionId = null, topShare = null;

  static WrongPattern? fromJson(Object? v) {
    if (v is! Map) return null;
    final id = v['top_option_id'] as String?;
    final share = (v['top_share'] as num?)?.toDouble();
    return switch (v['kind']) {
      'concentrated' when id != null && share != null => WrongPattern.concentrated(id, share),
      'scattered' => const WrongPattern.scattered(),
      _ => null,
    };
  }

  /// The wrong option most of them chose; null = spread out.
  final String? optionId;
  final double? topShare;

  bool get isConcentrated => optionId != null;
}

class AnalysedOption {
  const AnalysedOption({
    required this.optionId,
    required this.label,
    this.isCorrect = false,
    this.count,
    this.share,
    this.upperShare,
    this.lowerShare,
    this.flags = const [],
    this.misconception,
  });

  factory AnalysedOption.fromJson(Map<String, dynamic> j) {
    final wire = [for (final f in j['flags'] as List<dynamic>? ?? const []) '$f'];
    return AnalysedOption(
      optionId: j['option_id'] as String,
      label: j['label'] as String? ?? '',
      isCorrect: j['is_correct'] == true,
      count: (j['count'] as num?)?.toInt(),
      share: (j['share'] as num?)?.toDouble(),
      upperShare: (j['upper_share'] as num?)?.toDouble(),
      lowerShare: (j['lower_share'] as num?)?.toDouble(),
      misconception: j['misconception'] as String?,
      flags: [
        for (final f in OptionFlag.values)
          if (wire.contains(f.wire)) f,
      ],
    );
  }

  final String optionId;
  final String label;
  final bool isCorrect;
  final int? count;
  final double? share;
  final double? upperShare;
  final double? lowerShare;
  final List<OptionFlag> flags;
  final String? misconception;
}

int _int(Object? v, [int fallback = 0]) => (v as num?)?.toInt() ?? fallback;

List<Map<String, dynamic>> _list(Object? v) => [for (final e in v as List<dynamic>? ?? const []) Map<String, dynamic>.from(e as Map)];

final itemAnalysisProvider = FutureProvider.autoDispose.family<ItemAnalysis, String>((ref, aid) {
  final api = ref.watch(apiClientProvider);
  return apiCall(() async {
    final res = await api.dio.get<Map<String, dynamic>>('/activities/$aid/item-analysis');
    return ItemAnalysis.fromJson(res.data!);
  });
}, retry: noRetry);
