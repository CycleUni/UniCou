import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import 'quick_key_picker.dart';

/// T-QST-07: pick the kind, one tap creates and opens it (fixed A–D options or a text answer). The new question's id, null
/// when the teacher cancelled; throws what the server refused with.
Future<String?> startQuickQuestion(BuildContext context, WidgetRef ref, String courseId) async {
  final l10n = AppLocalizations.of(context);
  final repo = ref.read(activitiesRepositoryProvider);
  final type = await showUSheet<String>(
    context: context,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        URow(title: Text(l10n.liveQuickTitle), subtitle: Text(l10n.liveQuickHint)),
        for (final t in const ['single', 'multi', 'text'])
          URow(
            key: ValueKey('quick-$t'),
            leading: Icon(actTypeIcon(t)),
            title: Text(t == 'text' ? actTypeLabel(l10n, t) : l10n.liveQuickChoice(actTypeLabel(l10n, t))),
            onTap: () => Navigator.of(context).pop(t),
          ),
      ],
    ),
  );
  if (type == null || !context.mounted) return null;
  // Choice: the key now (optional, it can also be set when revealing).
  var correct = const <String>[];
  if (type != 'text') {
    final key = await showQuickKeyPicker(context, multi: type == 'multi', confirmLabel: l10n.liveQuickStart);
    if (key == null || !context.mounted) return null;
    correct = key;
  }
  return (await repo.quick(courseId, type: type, correct: correct, idempotencyKey: const Uuid().v7())).id;
}
