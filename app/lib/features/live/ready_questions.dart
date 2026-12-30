import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paper/section_heading.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import '../exam/exam_open.dart';
import '../peer/peer_models.dart';
import '../peer/peer_repository.dart';
import 'class_row.dart';

/// The questions prepared before class, each with its play button: the first [_few], and all of them with the drafts on
/// request, in place. The two first pages are read once, and again on coming back to the page.
class ReadyQuestions extends ConsumerStatefulWidget {
  const ReadyQuestions({super.key, required this.courseId, this.onOpened});
  final String courseId;

  /// Before going to the question just opened.
  final VoidCallback? onOpened;

  @override
  ConsumerState<ReadyQuestions> createState() => _ReadyQuestionsState();
}

const _few = 3;

class _ReadyQuestionsState extends ConsumerState<ReadyQuestions> {
  bool _all = false;

  late final PagedController<Activity> _ready = PagedController(
    (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, status: 'ready', cursor: cursor),
  );

  /// Drafts are listed too, with a way out (D9): a draft used to be invisible here, so a teacher
  /// who saved one as a draft found nothing to play in class.
  late final PagedController<Activity> _drafts = PagedController(
    (cursor) => ref.read(activitiesRepositoryProvider).list(widget.courseId, status: 'draft', cursor: cursor),
  );
  Object? _error;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _ready.loadMore();
    _drafts.loadMore();
  }

  bool? _shown;

  /// The tab stays alive behind the others: a question written on the questions tab is here when the teacher comes back.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown && _shown == false) {
      _ready.refresh((a) => a.id);
      _drafts.refresh((a) => a.id);
    }
    _shown = shown;
  }

  @override
  void dispose() {
    _ready.dispose();
    _drafts.dispose();
    super.dispose();
  }

  void _show(Activity a) {
    final router = GoRouter.of(context);
    widget.onOpened?.call();
    router.go('/courses/${widget.courseId}/live/${a.id}');
  }

  Future<void> _play(Activity a) async {
    setState(() {
      _busy = a.id;
      _error = null;
    });
    try {
      final opened = await openActivityAsking(context, ref, a);
      if (opened != null && mounted) _show(a);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Save a draft as ready, then play it (D9). The full copy is fetched first and only its status
  /// changes: the stored items (or peer criteria) are left out of the update, so nothing the
  /// teacher wrote is rewritten on the way. A draft the server refuses as ready (an unfinished
  /// question) answers with its validation error, shown above the list.
  Future<void> _saveAndPlay(Activity a) async {
    setState(() {
      _busy = a.id;
      _error = null;
    });
    try {
      final repo = ref.read(activitiesRepositoryProvider);
      final full = await repo.get(a.id);
      if (full.status == 'draft') {
        if (full.isPeer) {
          await ref
              .read(peerRepositoryProvider)
              .update(
                full.id,
                rev: full.rev,
                draft: PeerDraft(
                  peer: full.peer ?? const PeerSettings(),
                  title: full.title,
                  folderId: full.folderId,
                  status: 'ready',
                  anonymous: full.anonymous,
                  allowRevise: full.allowRevise,
                  durationSec: full.durationSec,
                ),
                withPeer: false,
              );
        } else {
          await repo.update(
            full.id,
            rev: full.rev,
            draft: ActivityDraft.of(full, status: 'ready'),
            items: false,
          );
        }
      }
      if (!mounted) return;
      final opened = await openActivityAsking(context, ref, full);
      if (opened != null && mounted) _show(a);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: Listenable.merge([_ready, _drafts]), builder: (context, _) => _section(context));

  Widget _section(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Archived: the questions can be looked at, not opened (409 `courses.errArchived`).
    final archived = ref.watch(courseArchivedProvider(widget.courseId));

    Widget readyRow(Activity a) => ClassRow(
      key: ValueKey('ready-${a.id}'),
      icon: actIcon(a),
      title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      hint: actKindLabel(l10n, a),
      action: l10n.actPlay,
      button: archived
          ? null
          : UButton.secondary(
              key: ValueKey('play-${a.id}'),
              onPressed: _busy == null ? () => _play(a) : null,
              busy: _busy == a.id,
              icon: AppIcons.play,
              label: Text(l10n.actPlay),
            ),
    );
    Widget draftRow(Activity a) => ClassRow(
      key: ValueKey('draft-${a.id}'),
      icon: actIcon(a),
      title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      hint: '${actKindLabel(l10n, a)} · ${l10n.actStatusDraft}',
      action: l10n.liveSaveAndPlay,
      button: archived
          ? null
          : UButton.secondary(
              key: ValueKey('save-play-${a.id}'),
              onPressed: _busy == null ? () => _saveAndPlay(a) : null,
              busy: _busy == a.id,
              icon: AppIcons.play,
              label: Text(l10n.liveSaveAndPlay),
            ),
    );
    Widget failed(PagedController<Activity> c, String key) => URow(
      key: ValueKey(key),
      leading: const Icon(AppIcons.circleAlert),
      title: Text(ErrorCodeMapper.describe(context, c.error!)),
      trailing: UIconButton(icon: AppIcons.refreshCw, tooltip: l10n.retry, onPressed: c.items.isEmpty ? c.reload : c.loadMore),
    );
    // The end of an unfolded list: a retry row after a failed page, else the next page until there is none.
    Widget tail(PagedController<Activity> c, String errorKey) {
      if (c.error != null) return failed(c, errorKey);
      if (c.done) return const SizedBox.shrink();
      if (!c.loading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) c.loadMore();
        });
      }
      return const ULoading(padding: EdgeInsets.all(16));
    }

    final ready = _ready.items;
    final drafts = _drafts.items;
    final more = ready.length > _few || (ready.isNotEmpty && !_ready.done) || drafts.isNotEmpty;
    final peerError = ErrorCodeMapper.fieldError(l10n, _error, 'peer');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(
          l10n.liveReadyToPlay,
          padding: const EdgeInsets.fromLTRB(16, 24, 8, 4),
          action: more
              ? UButton.quiet(
                  key: const ValueKey('ready-all'),
                  compact: true,
                  icon: _all ? AppIcons.chevronUp : AppIcons.chevronDown,
                  onPressed: () => setState(() => _all = !_all),
                  label: Text(_all ? l10n.helpLess : l10n.classReadyAll),
                )
              // As high as with the button: in line with the heading beside it.
              : SizedBox(height: context.ui.minTarget),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ErrorBanner(error: _error),
          ),
        // M5-F05: playing a peer review needs course groups (`fields.peer`).
        if (peerError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              peerError,
              key: const ValueKey('play-peer-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (ready.isEmpty && _ready.error != null)
          failed(_ready, 'page-error')
        else if (_ready.isInitialLoad)
          const ULoading(padding: EdgeInsets.all(16))
        else if (ready.isEmpty && drafts.isEmpty && _drafts.done)
          Padding(
            key: const ValueKey('no-ready'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: UTextAction(
              text: Text(archived ? l10n.liveNoReadyArchived : l10n.liveNoReady, style: Theme.of(context).textTheme.bodyMedium),
              action: archived
                  ? null
                  : UButton.secondary(
                      key: const ValueKey('no-ready-add'),
                      onPressed: () {
                        final router = GoRouter.of(context);
                        widget.onOpened?.call();
                        router.go('/courses/${widget.courseId}/activities');
                      },
                      icon: AppIcons.plus,
                      label: Text(l10n.actNew),
                    ),
            ),
          ),
        for (final a in _all ? ready : ready.take(_few)) readyRow(a),
        if (_all && ready.isNotEmpty) tail(_ready, 'page-error'),
        // Drafts with their way out (D9): a question saved as a draft can still be played in class.
        if (drafts.isEmpty && _drafts.error != null)
          failed(_drafts, 'drafts-error')
        else if (_all && drafts.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(l10n.liveDraftToPlay, style: Theme.of(context).textTheme.labelLarge),
          ),
          for (final a in drafts) draftRow(a),
          tail(_drafts, 'drafts-page-error'),
        ],
      ],
    );
  }
}
