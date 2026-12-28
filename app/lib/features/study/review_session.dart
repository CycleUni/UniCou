import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/date_text.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../activities/media_image.dart';
import 'study_repository.dart';

/// Goes through the due questions one at a time, with the answer shown right after each.
class ReviewSession extends ConsumerStatefulWidget {
  const ReviewSession({super.key, required this.items, required this.onDone});

  final List<ReviewQuestion> items;
  final VoidCallback onDone;

  @override
  ConsumerState<ReviewSession> createState() => _ReviewSessionState();
}

class _ReviewSessionState extends ConsumerState<ReviewSession> {
  int _index = 0;
  final Set<String> _picked = {};
  ReviewFeedback? _feedback;
  Object? _error;
  bool _sending = false;

  Future<void> _submit() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final f = await ref.read(studyRepositoryProvider).answer(widget.items[_index].itemId, _picked.toList());
      if (mounted) setState(() => _feedback = f);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _next() {
    if (_index + 1 >= widget.items.length) return widget.onDone();
    setState(() {
      _index++;
      _picked.clear();
      _feedback = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final q = widget.items[_index];
    final f = _feedback;
    return Column(
      key: ValueKey('review-question-$_index'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${_index + 1} / ${widget.items.length} · ${q.courseTitle} · ${q.activityTitle}', style: text.bodySmall),
        const SizedBox(height: 8),
        Text(q.prompt, style: text.titleMedium),
        if (q.mediaFileId != null) ...[const SizedBox(height: 8), MediaImage(fileId: q.mediaFileId!)],
        const SizedBox(height: 8),
        if (q.multi) Text(l10n.studyPickAll, style: text.bodyMedium),
        for (final o in q.options)
          UObjectCard(
            margin: const EdgeInsets.only(bottom: 12),
            selected: _picked.contains(o.id),
            child: UCheckRow(
              key: ValueKey('review-option-${o.id}'),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(o.label),
                  if (o.mediaFileId != null) MediaImage(fileId: o.mediaFileId!, height: 48),
                ],
              ),
              subtitle: f != null && f.key.contains(o.id) ? Text(l10n.studyCorrectOption) : null,
              value: _picked.contains(o.id),
              onChanged: f != null || _sending
                  ? null
                  : (v) => setState(() {
                      if (!q.multi) _picked.clear();
                      if (v == true) {
                        _picked.add(o.id);
                      } else {
                        _picked.remove(o.id);
                      }
                    }),
            ),
          ),
        const SizedBox(height: 8),
        if (_error != null) ...[ErrorBanner(error: _error), const SizedBox(height: 8)],
        if (f != null) ...[
          Text(f.correct ? l10n.studyRight : l10n.studyWrong, key: const ValueKey('review-feedback'), style: text.titleSmall),
          Text(f.dueAt == null ? l10n.studyLearned : l10n.studyNextOn(dateText(l10n, taipeiTime(f.dueAt!))), style: text.bodyMedium),
          const SizedBox(height: 8),
        ],
        if (f == null && _error == null)
          UWidePrimary(
            child: UButton(
              key: const ValueKey('review-submit'),
              onPressed: _picked.isEmpty ? null : _submit,
              busy: _sending,
              label: Text(l10n.studyCheck),
            ),
          )
        else
          UWidePrimary(
            child: UButton(
              key: const ValueKey('review-next'),
              onPressed: _next,
              label: Text(_index + 1 >= widget.items.length ? l10n.liveDone : l10n.studyNext),
            ),
          ),
      ],
    );
  }
}
