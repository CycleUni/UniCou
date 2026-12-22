import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import 'reasons_repository.dart';

/// The console's switch for "write one line on why" and, once the question is closed, the way to the grouped
/// reasons (SDD §22.54.3). Reads the server when it appears; give it a new key when the phase changes.
class ReasonsPanel extends ConsumerStatefulWidget {
  const ReasonsPanel({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ReasonsPanel> createState() => _ReasonsPanelState();
}

class _ReasonsPanelState extends ConsumerState<ReasonsPanel> {
  ReasonsReport? _report;
  Object? _error;
  bool _busy = false;

  ReasonsRepository get _repo => ref.read(reasonsRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await _repo.report(widget.activityId);
      if (mounted) setState(() => _report = r);
    } on Object {
      // An extra of the console: without it the panel stays away.
    }
  }

  Future<void> _set(bool on) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _repo.setAsking(widget.activityId, on);
      await _load();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = _report;
    if (r == null || !r.supported) return const SizedBox.shrink();
    final count = r.count ?? 0;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        key: const ValueKey('reasons-panel'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              UChip(key: const ValueKey('ask-reason'), label: l10n.reasonAsk, selected: r.enabled, onSelected: _busy ? null : _set),
              if (r.reasons.isNotEmpty)
                UButton.quiet(
                  key: const ValueKey('open-reasons'),
                  onPressed: () => context.push('/courses/${widget.courseId}/activities/${widget.activityId}/clusters?source=reasons'),
                  label: Text(l10n.reasonOpen(count)),
                ),
            ],
          ),
          if (count > 0 && count < r.minimum) Text(l10n.reasonTooFew(count, r.minimum), style: theme.textTheme.bodyMedium),
          if (r.enabled && r.count == null) Text(l10n.reasonAfterClose, style: theme.textTheme.bodyMedium),
          ErrorBanner(error: _error),
        ],
      ),
    );
  }
}
