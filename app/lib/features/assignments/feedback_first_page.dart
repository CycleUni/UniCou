import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/file_download.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import 'assignment_models.dart';
import 'assignments_repository.dart';

/// The teacher's Feedback first page for one assignment (P1-26, SDD §22.61): switch it on with a response deadline, see who
/// opened and who answered, remind, accept or reject a response, switch it off.
class FeedbackFirstPage extends ConsumerStatefulWidget {
  const FeedbackFirstPage({super.key, required this.courseId, required this.assignmentId});
  final String courseId;
  final String assignmentId;

  @override
  ConsumerState<FeedbackFirstPage> createState() => _FeedbackFirstPageState();
}

class _FeedbackFirstPageState extends ConsumerState<FeedbackFirstPage> {
  RevealOverview? _overview;
  bool _busy = false;
  Object? _error;

  AssignmentsRepository get _repo => ref.read(assignmentsRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _act(() => _repo.revealOverview(widget.assignmentId));
  }

  /// Runs [f]; an overview it answers replaces the shown one, otherwise the overview is read again.
  Future<bool> _act(Future<Object?> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await f();
      final o = r is RevealOverview ? r : await _repo.revealOverview(widget.assignmentId);
      if (mounted) setState(() => _overview = o);
      return true;
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
      return false;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        // The assignment list shows whether it is on.
        ref.invalidate(assignmentsProvider(widget.courseId));
      }
    }
  }

  Future<void> _readQuietly() async {
    if (_busy) return;
    try {
      final o = await _repo.revealOverview(widget.assignmentId);
      if (mounted && !_busy) setState(() => _overview = o);
    } on Object {
      // Kept as it was.
    }
  }

  Future<void> _enable(RevealOverview o) async {
    final picked = await showUDialog<({int days, bool allowRevision})>(
      context: context,
      builder: (_) => _EnableDialog(allowRevision: o.allowRevision, editing: o.enabled),
    );
    if (picked == null || !mounted) return;
    final until = DateTime.now().add(Duration(days: picked.days)).millisecondsSinceEpoch;
    await _act(() => _repo.setReveal(widget.assignmentId, until: until, allowRevision: picked.allowRevision));
  }

  Future<void> _remind() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    var n = 0;
    if (await _act(() async => n = await _repo.remindReveal(widget.assignmentId))) {
      toast.show(n == 0 ? l10n.hwFfRemindNone : l10n.hwFfReminded(n));
    }
  }

  Future<void> _turnOff() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.hwFfTurnOff, message: l10n.hwFfTurnOffConfirm, confirmLabel: l10n.hwFfTurnOff)) return;
    await _act(() => _repo.removeReveal(widget.assignmentId));
  }

  @override
  Widget build(BuildContext context) {
    // Another teacher switched it on or off, or a student answered: read the overview once, without the busy flicker.
    listenCourseChanged(
      ref,
      widget.courseId,
      'feedback_first',
      _readQuietly,
      active: () => mounted,
      onlyId: widget.assignmentId,
      readKey: 'overview',
    );
    listenCourseChanged(
      ref,
      widget.courseId,
      'assignments',
      _readQuietly,
      active: () => mounted,
      onlyId: widget.assignmentId,
      readKey: 'overview',
    );
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final o = _overview;
    return UPage(
      title: Text(l10n.hwFfTitle),
      body: o == null
          ? (_error == null
                ? const ULoading()
                : Padding(
                    padding: const EdgeInsets.all(16),
                    child: ErrorBanner(error: _error),
                  ))
          : PageInsets(
              width: PageWidth.list,
              padding: const EdgeInsets.all(16).clearOfBottom(context),
              builder: (context, padding) => ListView(
                padding: padding,
                children: [
                  Text(l10n.hwFfIntro, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 24),
                  if (!o.enabled) ...[
                    Text(l10n.hwFfOff, key: const ValueKey('hw-ff-off-state'), style: theme.textTheme.titleSmall),
                    if (o.ungraded > 0) ...[
                      const SizedBox(height: 4),
                      Text(l10n.hwFfUngraded(o.ungraded), key: const ValueKey('hw-ff-ungraded'), style: theme.textTheme.bodyMedium),
                    ],
                    const SizedBox(height: 12),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: UButton(
                        key: const ValueKey('hw-ff-enable'),
                        onPressed: _busy ? null : () => _enable(o),
                        icon: AppIcons.messageSquareText,
                        label: Text(l10n.hwFfEnable),
                      ),
                    ),
                  ] else ...[
                    Text(
                      [
                        if (o.until != null) l10n.hwFfUntil(zone.text(l10n, o.until!)),
                        o.allowRevision ? l10n.hwFfRevisionOn : l10n.hwFfRevisionOff,
                      ].join(' · '),
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.hwFfCounts(o.students, o.notOpened, o.opened, o.responded, o.toReview),
                      key: const ValueKey('hw-ff-counts'),
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        UButton.secondary(
                          key: const ValueKey('hw-ff-remind'),
                          onPressed: _busy ? null : _remind,
                          icon: AppIcons.bell,
                          label: Text(l10n.hwFfRemind),
                        ),
                        UButton.secondary(
                          key: const ValueKey('hw-ff-edit'),
                          onPressed: _busy ? null : () => _enable(o),
                          icon: AppIcons.clock,
                          label: Text(l10n.hwFfEdit),
                        ),
                        UButton.secondary(
                          key: const ValueKey('hw-ff-off'),
                          onPressed: _busy ? null : _turnOff,
                          icon: AppIcons.x,
                          label: Text(l10n.hwFfTurnOff),
                        ),
                      ],
                    ),
                  ],
                  if (_error != null) ...[const SizedBox(height: 12), ErrorBanner(error: _error)],
                  if (o.results.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    for (final r in o.results) _ReplyTile(row: r, assignmentId: widget.assignmentId, busy: _busy, act: _act),
                  ],
                ],
              ),
            ),
    );
  }
}

class _ReplyTile extends ConsumerWidget {
  const _ReplyTile({required this.row, required this.assignmentId, required this.busy, required this.act});
  final RevealRow row;
  final String assignmentId;
  final bool busy;
  final Future<bool> Function(Future<Object?> Function() f) act;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = row;
    final repo = ref.read(assignmentsRepositoryProvider);
    final state = switch (r.state) {
      'responded' => l10n.hwFfStateResponded,
      'opened' => l10n.hwFfStateOpened,
      _ => l10n.hwFfStateNotOpened,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: UObjectCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(r.displayName, style: theme.textTheme.bodyLarge),
            Text(
              [if (r.studentNo != null) r.studentNo!, state].join(' · '),
              style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.inkSoft),
            ),
            const SizedBox(height: 8),
            if (r.state == 'responded') ...[
              if (r.point != null) Text(l10n.hwFfPoint(r.point!), style: theme.textTheme.bodyMedium),
              if (r.note.isNotEmpty) ...[const SizedBox(height: 4), USelectableText(r.note)],
              const SizedBox(height: 4),
              // One action row: the revision download beside the accept / reject decision, wrapping
              // under it when a long file name or large text leaves no room side by side.
              if (r.revisionFileId != null || r.result == null)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (r.revisionFileId != null)
                      UButton.quiet(
                        key: ValueKey('hw-ff-revision-${r.userId}'),
                        onPressed: () =>
                            downloadFile(context, ref, fileId: r.revisionFileId!, name: r.revisionFileName ?? r.revisionFileId!),
                        icon: AppIcons.download,
                        label: Text(r.revisionFileName ?? l10n.hwFfRevision),
                      ),
                    if (r.result == null) ...[
                      UButton.secondary(
                        key: ValueKey('hw-ff-accept-${r.userId}'),
                        onPressed: busy ? null : () => act(() => repo.resolveReveal(assignmentId, r.userId, 'accepted')),
                        icon: AppIcons.check,
                        label: Text(l10n.hwFfAccept),
                      ),
                      UButton.quiet(
                        key: ValueKey('hw-ff-reject-${r.userId}'),
                        onPressed: busy ? null : () => act(() => repo.resolveReveal(assignmentId, r.userId, 'rejected')),
                        label: Text(l10n.hwFfReject),
                      ),
                    ],
                  ],
                ),
              if (r.result != null) ...[
                const SizedBox(height: 4),
                Text(
                  r.result == 'accepted' ? l10n.hwFfAccepted : l10n.hwFfRejected,
                  key: ValueKey('hw-ff-result-${r.userId}'),
                  style: theme.textTheme.labelLarge,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// How many days students have to answer, and whether one revised file is taken.
class _EnableDialog extends StatefulWidget {
  const _EnableDialog({required this.allowRevision, required this.editing});
  final bool allowRevision;
  final bool editing;

  @override
  State<_EnableDialog> createState() => _EnableDialogState();
}

class _EnableDialogState extends State<_EnableDialog> {
  late bool _allowRevision = widget.allowRevision;
  int _days = 7;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(widget.editing ? l10n.hwFfEdit : l10n.hwFfEnable),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.hwFfDays, style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          USegmented<int>(
            key: const ValueKey('hw-ff-days'),
            segments: [
              for (final d in const [3, 7, 14]) USegment(value: d, label: l10n.hwFfDaysN(d)),
            ],
            selected: _days,
            onChanged: (d) => setState(() => _days = d),
          ),
          const SizedBox(height: 12),
          USwitchRow(
            key: const ValueKey('hw-ff-allow-revision'),
            padding: EdgeInsets.zero,
            title: Text(l10n.hwFfAllowRevision),
            subtitle: Text(l10n.hwFfAllowRevisionHint),
            value: _allowRevision,
            onChanged: (v) => setState(() => _allowRevision = v),
          ),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('hw-ff-enable-confirm'),
          onPressed: () => Navigator.of(context).pop((days: _days, allowRevision: _allowRevision)),
          label: Text(widget.editing ? l10n.save : l10n.hwFfEnable),
        ),
      ],
    );
  }
}
