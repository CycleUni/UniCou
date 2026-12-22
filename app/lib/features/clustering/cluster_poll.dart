import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';

/// Turn into a follow-up poll: a single-choice question whose options start as the groups' representative answers. The teacher
/// edits them first (students will read them), and the question is only created, not opened.
Future<void> showClusterPoll(
  BuildContext context, {
  required String courseId,
  required bool anonymous,
  required List<String> options,
}) async {
  final toast = UToaster.of(context);
  final done = AppLocalizations.of(context).clusterPollCreated;
  final created = await showUDialog<bool>(
    context: context,
    builder: (_) => _PollDialog(courseId: courseId, anonymous: anonymous, options: options),
  );
  if (created == true) toast.show(done);
}

/// Option labels are at most 500 characters (`activities.validation.optionLabelTooLong`).
const _labelMax = 500;

class _PollDialog extends ConsumerStatefulWidget {
  const _PollDialog({required this.courseId, required this.anonymous, required this.options});
  final String courseId;
  final bool anonymous;
  final List<String> options;

  @override
  ConsumerState<_PollDialog> createState() => _PollDialogState();
}

class _PollDialogState extends ConsumerState<_PollDialog> {
  late final _options = [
    for (final o in widget.options.take(6))
      TextEditingController(text: String.fromCharCodes(o.replaceAll('\n', ' ').runes.take(_labelMax ~/ 2))),
  ];
  TextEditingController? _prompt;
  bool _saving = false;
  Object? _error;

  List<String> get _labels => [
    for (final c in _options)
      if (c.text.trim().isNotEmpty) c.text.trim(),
  ];

  @override
  void dispose() {
    _prompt?.dispose();
    for (final c in _options) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(activitiesRepositoryProvider)
          .create(
            widget.courseId,
            ActivityDraft(
              anonymous: widget.anonymous,
              items: [
                ActivityItem(
                  type: 'single',
                  prompt: _prompt!.text.trim(),
                  options: [for (final l in _labels) ActivityOption(label: l)],
                ),
              ],
            ),
          );
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    _prompt ??= TextEditingController(text: l10n.clusterPollPrompt);
    return UDialog(
      title: Text(l10n.clusterPoll),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.clusterPollWarning),
          const SizedBox(height: 8),
          UTextField(key: const ValueKey('cluster-poll-prompt'), controller: _prompt, label: l10n.clusterPollQuestion),
          for (var i = 0; i < _options.length; i++)
            UTextField(
              key: ValueKey('cluster-poll-option-$i'),
              controller: _options[i],
              label: l10n.clusterPollOption(i + 1),
              maxLength: _labelMax,
              showCounter: false,
              maxLines: 3,
              minLines: 1,
              onChanged: (_) => setState(() {}),
            ),
          ErrorBanner(error: _error),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('cluster-poll-create'),
          busy: _saving,
          onPressed: _saving || _labels.length < 2 ? null : _create,
          label: Text(l10n.clusterPollCreate),
        ),
      ],
    );
  }
}
