import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/activity_models.dart';
import 'exam_models.dart';
import 'explanation_field.dart';

/// Exam part of one item in the editor (T-EXAM-01): points (decimals allowed) and the explanation file
/// (S-EXAM-02). [serverError] is a backend field error for this item.
class ExamItemFields extends StatelessWidget {
  const ExamItemFields({
    super.key,
    required this.courseId,
    required this.keyPrefix,
    required this.points,
    required this.explanationFileId,
    required this.onExplanationChanged,
    required this.onPointsChanged,
    required this.enabled,
    this.pointsError,
    this.explanationError,
  });

  final String courseId;

  /// `''` for the first item, `item{i}-` after (same scheme as the rest of the editor).
  final String keyPrefix;
  final TextEditingController points;
  final String? explanationFileId;
  final ValueChanged<String?> onExplanationChanged;
  final VoidCallback onPointsChanged;
  final bool enabled;
  final String? pointsError;
  final String? explanationError;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final local = parseScore(points.text).error;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: 200,
              child: UTextField(
                key: ValueKey('${keyPrefix}exam-points'),
                controller: points,
                enabled: enabled,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                label: l10n.examPoints,
                suffixText: l10n.examPointsUnit,
                dense: true,
                error: local != null ? ErrorCodeMapper.field(l10n, local) : pointsError,
                onChanged: (_) => onPointsChanged(),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ExplanationField(
            key: ValueKey('${keyPrefix}explanation-$explanationFileId'),
            courseId: courseId,
            fileId: explanationFileId,
            enabled: enabled,
            keyPrefix: '${keyPrefix}explanation',
            onChanged: onExplanationChanged,
          ),
          if (explanationError != null) Text(explanationError!, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
    );
  }
}

/// Exam settings (T-EXAM-02 / T-EXAM-04, D-06; T-EXAM-11 proctoring) and the running total of points.
class ExamSettingsFields extends StatelessWidget {
  const ExamSettingsFields({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.enabled,
    required this.total,
    this.locked = false,
    this.itemsPerStudent,
    this.pageSizeError,
  });

  final ExamSettings settings;
  final ValueChanged<ExamSettings> onChanged;
  final bool enabled;

  /// Played (open, scheduled, closed): the settings are fixed until the exam is reset to a new run.
  final bool locked;

  /// Each student's full marks; with draw groups also how many items each student gets (T-EXAM-13).
  final double total;
  final int? itemsPerStudent;

  /// The backend's error for the questions per page, already a message.
  final String? pageSizeError;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          itemsPerStudent == null ? l10n.examTotalPoints(formatScore(total)) : l10n.examPerStudent(itemsPerStudent!, formatScore(total)),
          key: const ValueKey('exam-total'),
          style: theme.textTheme.titleMedium,
        ),
        USwitchRow(
          key: const ValueKey('exam-shuffle-items'),
          padding: EdgeInsets.zero,
          title: Text(l10n.examShuffleItems),
          value: settings.shuffleItems,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(shuffleItems: v)) : null,
        ),
        USwitchRow(
          key: const ValueKey('exam-shuffle-options'),
          padding: EdgeInsets.zero,
          title: Text(l10n.examShuffleOptions),
          value: settings.shuffleOptions,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(shuffleOptions: v)) : null,
        ),
        const SizedBox(height: 8),
        ExamPageSizeField(
          value: settings.pageSize,
          error: pageSizeError,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(pageSize: () => v)) : null,
        ),
        const SizedBox(height: 16),
        Text(l10n.examMultiScoring, style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        USegmented<String>(
          key: const ValueKey('exam-multi-scoring'),
          expand: true,
          segments: [
            for (final r in const ['all_or_nothing', 'per_option']) USegment(value: r, label: examMultiScoringLabel(l10n, r)),
          ],
          selected: settings.multiScoring,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(multiScoring: v)) : null,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            settings.multiScoring == 'per_option' ? l10n.examMultiPerOptionHint : l10n.examMultiAllOrNothingHint,
            style: theme.textTheme.bodyMedium,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(l10n.examNamedNotice, key: const ValueKey('exam-named'), style: theme.textTheme.bodyMedium),
        ),
        const SizedBox(height: 8),
        // T-EXAM-11 proctoring settings (SDD §22.30): off by default; fixed while the exam is played.
        USwitchRow(
          key: const ValueKey('exam-monitor-setting'),
          padding: EdgeInsets.zero,
          title: Text(l10n.examMonitorSetting),
          subtitle: Text(
            locked ? l10n.examMonitorSettingLocked : l10n.examMonitorSettingHint,
            key: const ValueKey('exam-monitor-setting-hint'),
          ),
          value: settings.monitor,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(monitor: v)) : null,
        ),
        if (settings.monitor)
          USwitchRow(
            key: const ValueKey('exam-monitor-fullscreen-setting'),
            padding: EdgeInsets.zero,
            title: Text(l10n.examMonitorFullscreenSetting),
            subtitle: Text(l10n.examMonitorFullscreenSettingHint),
            value: settings.monitorFullscreen,
            onChanged: enabled ? (v) => onChanged(settings.copyWith(monitorFullscreen: v)) : null,
          ),
        const SizedBox(height: 16),
        USelect<String>(
          key: const ValueKey('exam-review'),
          label: l10n.examSetReview,
          value: settings.review,
          options: [
            USelectOption('full', l10n.examSetReviewFull),
            USelectOption('paper', l10n.examSetReviewPaper),
            USelectOption('score', l10n.examSetReviewScore),
          ],
          onChanged: enabled ? (v) => onChanged(settings.copyWith(review: v)) : null,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            switch (settings.review) {
              'paper' => l10n.examSetReviewPaperHint,
              'score' => l10n.examSetReviewScoreHint,
              _ => l10n.examSetReviewFullHint,
            },
            key: const ValueKey('exam-review-hint'),
            style: theme.textTheme.bodyMedium,
          ),
        ),
        const SizedBox(height: 8),
        USwitchRow(
          key: const ValueKey('exam-score-on-submit'),
          padding: EdgeInsets.zero,
          title: Text(l10n.examSetScoreOnSubmit),
          subtitle: Text(l10n.examSetScoreOnSubmitHint),
          value: settings.scoreOnSubmit,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(scoreOnSubmit: v)) : null,
        ),
      ],
    );
  }
}

/// How an exam's time counts: from each student's own start (with an optional latest end), or one end for the class.
/// Shown under the length, which it explains.
class ExamTimingFields extends StatelessWidget {
  const ExamTimingFields({
    super.key,
    required this.settings,
    required this.durationSec,
    required this.zone,
    required this.onChanged,
    required this.enabled,
    this.latestEndError,
  });

  final ExamSettings settings;

  /// The exam's length; null = no limit.
  final int? durationSec;
  final CourseZone zone;
  final ValueChanged<ExamSettings> onChanged;
  final bool enabled;

  /// What is wrong with the latest end, already a message.
  final String? latestEndError;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final personal = settings.isPersonal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.examSetTiming, style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        USegmented<String>(
          key: const ValueKey('exam-timing'),
          expand: true,
          segments: [
            USegment(value: 'personal', label: l10n.examSetTimingPersonal),
            USegment(value: 'class', label: l10n.examSetTimingClass),
          ],
          selected: settings.timing,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(timing: v)) : null,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            switch ((personal, durationSec == null)) {
              (true, false) => l10n.examSetTimingPersonalHint,
              (true, true) => l10n.examSetTimingPersonalNoLimit,
              (false, false) => l10n.examSetTimingClassHint,
              (false, true) => l10n.examSetTimingClassNoLimit,
            },
            key: const ValueKey('exam-timing-hint'),
            style: theme.textTheme.bodyMedium,
          ),
        ),
        if (personal) ...[
          const SizedBox(height: 16),
          ExamLatestEndField(
            value: settings.latestEndAt,
            zone: zone,
            error: latestEndError,
            onChanged: enabled ? (v) => onChanged(settings.copyWith(latestEndAt: () => v)) : null,
          ),
        ],
      ],
    );
  }
}

/// The latest end of an exam whose time counts from the start: a date and time, or empty = when the
/// teacher ends it.
class ExamLatestEndField extends StatelessWidget {
  const ExamLatestEndField({super.key, required this.value, required this.zone, required this.onChanged, this.error});

  /// Epoch ms.
  final int? value;
  final CourseZone zone;

  /// Null: fixed.
  final ValueChanged<int?>? onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final change = onChanged;
    final v = value;
    final wall = v == null ? null : zone.wall(v);
    final nowWall = zone.wall(DateTime.now().millisecondsSinceEpoch);
    final today = DateTime(nowWall.year, nowWall.month, nowWall.day);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UDateTimeField(
          key: const ValueKey('exam-latest-end'),
          label: l10n.examSetLatestEnd,
          hint: l10n.examSetLatestEndNone,
          value: wall,
          valueText: v == null ? null : zone.dateTime(v),
          helper: v == null ? null : zone.note(l10n, v),
          // A stored end that is over must still be inside the picker's range.
          firstDate: wall != null && wall.isBefore(today) ? wall : today,
          lastDate: DateTime(today.year + 1, today.month, today.day),
          error: error,
          onChanged: change == null ? null : (d) => change(zone.epoch(d)),
          onClear: change == null ? null : () => change(null),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(l10n.examSetLatestEndHint, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    );
  }
}

/// Questions per page (SDD §22.93): all on one page, a usual number, or one of the teacher's own. [value] that is no
/// `ExamSettings.validPageSize` is what they typed so far; it shows its error.
class ExamPageSizeField extends StatefulWidget {
  const ExamPageSizeField({super.key, required this.value, required this.onChanged, this.error});

  final int? value;

  /// Null: fixed.
  final ValueChanged<int?>? onChanged;
  final String? error;

  @override
  State<ExamPageSizeField> createState() => _ExamPageSizeFieldState();
}

class _ExamPageSizeFieldState extends State<ExamPageSizeField> {
  static const _all = 0;
  static const _own = -1;
  static const _usual = [1, 2, 5, 10];

  late bool _typing = _isOwn(widget.value);
  late final _text = TextEditingController(text: _typing ? '${widget.value}' : '');

  static bool _isOwn(int? v) => v != null && !_usual.contains(v);

  /// What the text stands for; nothing written is no page size (0), not "all".
  int get _typed => int.tryParse(_text.text) ?? 0;

  @override
  void didUpdateWidget(ExamPageSizeField old) {
    super.didUpdateWidget(old);
    // Loaded anew (saved, or someone else's version), not typed here.
    if (widget.value == old.value || (_typing && widget.value == _typed)) return;
    _typing = _isOwn(widget.value);
    if (_typing) _text.text = '${widget.value}';
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _pick(int v) {
    if (v == _own) {
      setState(() {
        _typing = true;
        _text.text = '${widget.value ?? _usual.last}';
      });
      widget.onChanged!(_typed);
    } else {
      setState(() => _typing = false);
      widget.onChanged!(v == _all ? null : v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final change = widget.onChanged;
    final error = ExamSettings.validPageSize(widget.value) ? widget.error : ErrorCodeMapper.field(l10n, 'exam.validation.pageSize');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        USelect<int>(
          key: const ValueKey('exam-page-size'),
          label: l10n.examPageSize,
          value: _typing ? _own : (widget.value ?? _all),
          error: _typing ? null : error,
          options: [
            USelectOption(_all, l10n.examPageSizeAll),
            for (final n in _usual) USelectOption(n, '$n'),
            USelectOption(_own, l10n.examPageSizeOwn),
          ],
          onChanged: change == null ? null : _pick,
        ),
        if (_typing) ...[
          const SizedBox(height: 8),
          UTextField(
            key: const ValueKey('exam-page-size-own'),
            controller: _text,
            enabled: change != null,
            label: l10n.examPageSizeOwnLabel,
            error: error,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 3,
            showCounter: false,
            onChanged: (_) => change?.call(_typed),
          ),
        ],
      ],
    );
  }
}

/// Most draw groups of an exam (POLICY.EXAM_DRAW_GROUPS_MAX).
const examDrawGroupsMax = 20;

/// A group's title is for staff only (≤ 40 characters).
const drawGroupTitleMax = 40;

/// What the draw-group checks need of one item being edited.
typedef DrawItemInfo = ({String? drawGroup, double? points, String type});

/// A free key for a new group: `g1`, `g2`, … (the API's `^[a-z0-9_-]{1,16}$`).
String nextDrawGroupKey(Iterable<DrawGroup> groups) {
  final used = {for (final g in groups) g.key};
  var n = 1;
  while (used.contains('g$n')) {
    n++;
  }
  return 'g$n';
}

/// The group's name in pickers: its title, else the localized default draw-group name.
String drawGroupLabel(AppLocalizations l10n, List<DrawGroup> groups, DrawGroup g) {
  final t = g.title?.trim() ?? '';
  return t.isNotEmpty ? t : l10n.examDrawGroupDefaultName(groups.indexOf(g) + 1);
}

/// One draw group checked against the items in it (SDD §22.32.2, the API's own rules): no items, `pick` out of range,
/// or points that differ — each blocks saving — plus the hints "equals the whole group" and "mixed item types".
class DrawGroupCheck {
  const DrawGroupCheck({required this.count, this.points, this.error, this.wholeGroup = false, this.mixedTypes = false});

  final int count;

  /// The group's one point value (null: none set yet, or they differ).
  final double? points;

  /// `exam.validation.drawPick` / `exam.validation.drawPoints`, or [drawGroupEmpty] (no items yet).
  final String? error;
  final bool wholeGroup;
  final bool mixedTypes;
}

DrawGroupCheck checkDrawGroup(DrawGroup g, List<DrawItemInfo> items) {
  final members = [
    for (final i in items)
      if (i.drawGroup == g.key) i,
  ];
  if (members.isEmpty) return const DrawGroupCheck(count: 0, error: drawGroupEmpty);
  final points = {for (final m in members) m.points};
  final mixed = {for (final m in members) m.type}.length > 1;
  final error = g.pick < 1 || g.pick > members.length
      ? 'exam.validation.drawPick'
      : (points.length > 1 ? 'exam.validation.drawPoints' : null);
  return DrawGroupCheck(
    count: members.length,
    points: points.length == 1 ? points.first : null,
    error: error,
    wholeGroup: g.pick == members.length,
    mixedTypes: mixed,
  );
}

/// A group without items (the API answers `exam.validation.drawPick` for it; the editor says why).
const drawGroupEmpty = 'empty';

/// Whether every group passes (saving is blocked otherwise).
bool drawGroupsValid(List<DrawGroup> groups, List<DrawItemInfo> items) => groups.every((g) => checkDrawGroup(g, items).error == null);

/// T-EXAM-13 draw groups (SDD §22.32.7): each group's title, how many items every student draws, the draw summary, and
/// what blocks saving (no items, pick out of range, points that differ). Items join a group from their own card.
/// Fixed once the exam is played.
class ExamDrawGroupsFields extends StatelessWidget {
  const ExamDrawGroupsFields({
    super.key,
    required this.groups,
    required this.items,
    required this.titles,
    required this.onChanged,
    required this.enabled,
    this.serverError,
  });

  final List<DrawGroup> groups;
  final List<DrawItemInfo> items;

  /// Title fields by group (kept by the editor so typing keeps its place).
  final TextEditingController Function(DrawGroup g) titles;
  final ValueChanged<List<DrawGroup>> onChanged;
  final bool enabled;

  /// The backend's field error for a group (`exam.draw_groups.{i}` / `.pick`), already a message.
  final String? Function(int index)? serverError;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    void set(int i, DrawGroup g) => onChanged([...groups]..[i] = g);
    return Column(
      key: const ValueKey('exam-draw-groups'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.examDrawGroups, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(l10n.examDrawGroupsHint, style: theme.textTheme.bodyMedium),
        for (var i = 0; i < groups.length; i++) ...[
          const SizedBox(height: 12),
          Builder(
            builder: (context) {
              final g = groups[i];
              final check = checkDrawGroup(g, items);
              final error = switch (check.error) {
                null => serverError?.call(i),
                drawGroupEmpty => l10n.examDrawGroupEmpty,
                final e => ErrorCodeMapper.field(l10n, e),
              };
              return UObjectCard(
                key: ValueKey('draw-group-$i'),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: UTextField(
                            key: ValueKey('draw-group-$i-title'),
                            controller: titles(g),
                            enabled: enabled,
                            dense: true,
                            maxLength: drawGroupTitleMax,
                            showCounter: false,
                            label: l10n.examDrawGroupTitle,
                            hint: l10n.examDrawGroupDefaultName(i + 1),
                            onChanged: (v) => set(i, g.copyWith(title: v)),
                          ),
                        ),
                        UIconButton(
                          key: ValueKey('draw-group-$i-remove'),
                          tooltip: l10n.examDrawGroupRemove,
                          onPressed: enabled ? () => onChanged([...groups]..removeAt(i)) : null,
                          icon: AppIcons.trash2,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        // Stepper label is chrome, not content: never selectable, never I-beam.
                        SelectionContainer.disabled(child: Text(l10n.examDrawGroupPick, style: theme.textTheme.labelLarge)),
                        UIconButton(
                          key: ValueKey('draw-group-$i-minus'),
                          tooltip: l10n.examDrawGroupFewer,
                          onPressed: enabled && g.pick > 1 ? () => set(i, g.copyWith(pick: g.pick - 1)) : null,
                          icon: AppIcons.minus,
                        ),
                        // Stepper value is chrome, not content: never selectable, never I-beam.
                        SelectionContainer.disabled(
                          child: Text('${g.pick}', key: ValueKey('draw-group-$i-pick'), style: theme.textTheme.titleMedium),
                        ),
                        UIconButton(
                          key: ValueKey('draw-group-$i-plus'),
                          tooltip: l10n.examDrawGroupMore,
                          onPressed: enabled && g.pick < check.count ? () => set(i, g.copyWith(pick: g.pick + 1)) : null,
                          icon: AppIcons.plus,
                        ),
                      ],
                    ),
                    Text(
                      check.points == null
                          ? l10n.examDrawGroupSummaryNoPoints(g.pick, check.count)
                          : l10n.examDrawGroupSummary(g.pick, check.count, formatScore(check.points)),
                      key: ValueKey('draw-group-$i-summary'),
                      style: theme.textTheme.bodyMedium,
                    ),
                    if (error != null)
                      Text(
                        error,
                        key: ValueKey('draw-group-$i-error'),
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                      ),
                    if (check.error == null && check.wholeGroup)
                      Text(l10n.examDrawGroupWhole, key: ValueKey('draw-group-$i-whole'), style: theme.textTheme.bodyMedium),
                    if (check.mixedTypes)
                      Text(
                        l10n.examDrawGroupMixed,
                        key: ValueKey('draw-group-$i-mixed'),
                        style: theme.textTheme.bodyMedium?.copyWith(color: c.caution),
                      ),
                  ],
                ),
              );
            },
          ),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: UButton.quiet(
            key: const ValueKey('draw-group-add'),
            onPressed: enabled && groups.length < examDrawGroupsMax
                ? () => onChanged([...groups, DrawGroup(key: nextDrawGroupKey(groups))])
                : null,
            icon: AppIcons.plus,
            label: Text(l10n.examDrawGroupAdd),
          ),
        ),
      ],
    );
  }
}

/// An item's draw group in the editor: fixed (every student gets it) or one of the groups.
class ExamItemDrawGroupField extends StatelessWidget {
  const ExamItemDrawGroupField({
    super.key,
    required this.groups,
    required this.value,
    required this.onChanged,
    required this.enabled,
    this.error,
  });

  final List<DrawGroup> groups;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool enabled;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return USelect<String?>(
      value: groups.any((g) => g.key == value) ? value : null,
      label: l10n.examItemDrawGroup,
      error: error,
      dense: true,
      options: [USelectOption(null, l10n.examItemFixed), for (final g in groups) USelectOption(g.key, drawGroupLabel(l10n, groups, g))],
      onChanged: enabled ? onChanged : null,
    );
  }
}
