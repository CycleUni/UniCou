import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'study_repository.dart';

/// 全班錯題熱點 (staff): the questions the class missed most, with the misunderstandings behind them.
Future<void> showHotspots(BuildContext context, WidgetRef ref, String courseId) {
  final load = ref.read(studyRepositoryProvider).hotspots(courseId);
  return showUDialog<void>(
    context: context,
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      final text = Theme.of(context).textTheme;
      return UDialog(
        title: Text(l10n.studyHotspots),
        scrollable: true,
        content: FutureBuilder<List<Hotspot>>(
          future: load,
          builder: (context, s) {
            if (s.hasError) return Text(ErrorCodeMapper.describe(context, s.error!));
            final items = s.data;
            if (items == null) return const ULoading();
            if (items.isEmpty) return Text(l10n.studyHotspotsNone);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, h) in items.indexed)
                  Padding(
                    key: ValueKey('hotspot-$i'),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(h.prompt.isEmpty ? h.title : h.prompt, style: text.bodyLarge),
                        Text([l10n.studyWrongShare(h.percentWrong, h.answered), ...h.misconceptions].join(' · '), style: text.bodySmall),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        actions: [UButton.secondary(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.liveDone))],
      );
    },
  );
}
