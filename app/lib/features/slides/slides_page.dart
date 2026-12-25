import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/pdf/pdf_slides.dart';
import '../../shared/projector/projector_window_button.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/error_view.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'slides_repository.dart';

class PickedPdf {
  const PickedPdf(this.name, this.size, this.read);
  final String name;
  final int size;
  final Future<Uint8List> Function() read;
}

/// Opens the platform picker for one PDF; null when cancelled. Overridden in tests.
final slidesPdfPickerProvider = Provider<Future<PickedPdf?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf']);
    if (files.isEmpty) return null;
    final f = files.first;
    return PickedPdf(f.name, (await f.length()) ?? await f.xFile.length(), f.readAsBytes);
  },
);

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

/// A course's slide decks (SDD §22.51.3, staff): upload a PDF, present one, delete it.
class SlidesPage extends ConsumerStatefulWidget {
  const SlidesPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<SlidesPage> createState() => _SlidesPageState();
}

class _SlidesPageState extends ConsumerState<SlidesPage> {
  SlideDeckList? _list;
  Object? _loadError;
  Object? _error;
  bool _rights = false;

  /// What the upload is doing right now; null when idle.
  String? _step;
  double? _progress;

  String get _cid => widget.courseId;
  SlidesRepository get _repo => ref.read(slidesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  late final HintLedger _ledger = HintLedger.of(context, _cid);

  Future<void> _load() async {
    try {
      final l = await _ledger.during(() => _repo.list(_cid));
      if (mounted) {
        setState(() {
          _list = l;
          _loadError = null;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  void _say(String step, int done, int total) {
    if (!mounted) return;
    setState(() {
      _step = step;
      _progress = total == 0 ? null : done / total;
    });
  }

  Future<void> _upload(PdfSlidesConverter convert) async {
    final l10n = AppLocalizations.of(context);
    final file = await ref.read(slidesPdfPickerProvider)();
    if (file == null || !mounted) return;
    if (file.size > slidesPdfMaxBytes) {
      setState(() => _error = l10n.slidesTooLarge);
      return;
    }
    setState(() {
      _error = null;
      _step = l10n.slidesConverting(0, 0);
      _progress = null;
    });
    String? created;
    try {
      final pages = await convert(
        await file.read(),
        maxPages: slidesPagesMax,
        maxPageBytes: slidesPageMaxBytes,
        maxTotalBytes: slidesDeckMaxBytes,
        onProgress: (done, total) => _say(l10n.slidesConverting(done, total), done, total),
      );
      var title = file.name.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '').trim();
      if (title.isEmpty) title = 'PDF';
      if (title.length > 200) title = title.substring(0, 200);
      final id = created = await _repo.create(_cid, title, pages);
      for (var i = 0; i < pages.length; i++) {
        _say(l10n.slidesUploading(i, pages.length), i, pages.length);
        await _repo.putPage(_cid, id, i + 1, pages[i]);
      }
    } on Object catch (e) {
      // A half-uploaded deck would only take up quota.
      if (created != null) await _repo.delete(_cid, created).catchError((Object _) {});
      if (mounted) {
        setState(
          () => _error = switch (e) {
            PdfSlidesException(problem: PdfSlidesProblem.tooManyPages) => l10n.slidesTooManyPages,
            PdfSlidesException(problem: PdfSlidesProblem.pageTooLarge) => l10n.slidesPageTooLarge,
            PdfSlidesException() => l10n.slidesBadPdf,
            _ => e,
          },
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _step = null;
      _progress = null;
    });
    await _load();
  }

  Future<void> _delete(SlideDeckSummary d) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.slidesDeleteTitle(d.title),
      message: l10n.slidesDeleteMessage,
      confirmLabel: l10n.slidesDelete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _repo.delete(_cid, d.id);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    // A deck of another teacher became ready or was deleted (docs/02-SDD.md 9.4.6): the list is read once.
    listenCourseChanged(ref, _cid, 'slides', _load, active: () => mounted, ledger: _ledger);
    final l10n = AppLocalizations.of(context);
    return UPage(
      title: Text(l10n.slidesTitle),
      largeTitle: false,
      leading: UBackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/courses/$_cid/live')),
      body: _loadError != null
          ? ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _load)
          : _list == null
          ? const ULoading()
          : _body(context, l10n, _list!),
    );
  }

  Widget _body(BuildContext context, AppLocalizations l10n, SlideDeckList list) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: c.muted);
    final convert = ref.watch(pdfSlidesConverterProvider);
    final archived = ref.watch(courseArchivedProvider(_cid));
    final busy = _step != null;
    final error = _error;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (!archived && convert == null)
              Text(l10n.slidesWebOnly, key: const ValueKey('slides-web-only'))
            else if (!archived) ...[
              Text(l10n.slidesIntro),
              const SizedBox(height: 8),
              UCheckRow(
                key: const ValueKey('slides-rights'),
                title: Text(l10n.slidesRights),
                value: _rights,
                onChanged: busy ? null : (v) => setState(() => _rights = v),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: UButton(
                  key: const ValueKey('slides-upload'),
                  icon: AppIcons.fileText,
                  label: Text(l10n.slidesUpload),
                  onPressed: _rights && !busy ? () => _upload(convert!) : null,
                ),
              ),
              const SizedBox(height: 8),
              Text(l10n.slidesLimits, style: muted),
            ],
            if (busy) ...[
              const SizedBox(height: 12),
              Text(_step!, key: const ValueKey('slides-progress')),
              const SizedBox(height: 6),
              UProgressBar(value: _progress),
            ],
            if (error is String)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  error,
                  key: const ValueKey('slides-error'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              )
            else
              ErrorBanner(error: error),
            const SizedBox(height: 24),
            if (list.decks.isEmpty) Text(l10n.slidesEmpty, key: const ValueKey('slides-empty'), style: muted),
            for (final d in list.decks)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: UObjectRow(
                  key: ValueKey('slides-deck-${d.id}'),
                  title: Text(d.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(d.ready ? l10n.slidesDeckInfo(d.pageCount, _mb(d.bytes)) : l10n.slidesIncomplete),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (d.ready)
                        UButton(
                          key: ValueKey('slides-present-${d.id}'),
                          compact: true,
                          icon: AppIcons.presentation,
                          label: Text(l10n.slidesPresent),
                          onPressed: () => context.push('/courses/$_cid/live/slides/${d.id}'),
                        ),
                      if (d.ready && ref.watch(projectorWindowAvailableProvider))
                        ProjectorWindowButton(
                          key: ValueKey('slides-present-window-${d.id}'),
                          location: '/courses/$_cid/live/slides/${d.id}',
                          iconOnly: true,
                        ),
                      const SizedBox(width: 8),
                      UButton.quiet(
                        key: ValueKey('slides-delete-${d.id}'),
                        compact: true,
                        icon: AppIcons.trash2,
                        label: Text(l10n.slidesDelete),
                        onPressed: busy ? null : () => _delete(d),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Text(l10n.slidesUsage(_mb(list.usedBytes), _mb(list.quotaBytes)), style: muted),
            Text(l10n.slidesRetention, style: muted),
          ],
        ),
      ),
    );
  }
}
