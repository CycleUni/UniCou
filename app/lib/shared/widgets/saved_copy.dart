import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/date_text.dart';
import '../../core/network/retry_policy.dart' show isTransient;
import '../../core/storage/page_cache.dart' show CachedPage;
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// What a page draws: the server's answer, else the copy kept on this device. [savedAt] is when the copy was written, null for
/// the server's answer; [offline]: the server could not be reached, so the copy is all there is for now ([SavedCopyNote]).
///
/// For drawing only. Whatever acts on data (reminders, tickets, "done" marks, edits) reads the provider of the server's answer.
typedef Shown<T> = ({AsyncValue<T> value, DateTime? savedAt, bool offline});

/// [server]'s value if it has one, however old; else [copy] while the first answer is on its way or could not be had for now
/// ([isTransient]). Any other refusal is about the page itself and shows, not the copy. A copy [parse] cannot read counts as none.
Shown<T> shownOf<T>(AsyncValue<T> server, CachedPage? copy, T Function(Map<String, dynamic>) parse) {
  final fromServer = (value: server, savedAt: null, offline: false);
  final error = server.error;
  if (copy == null || server.hasValue || (error != null && !isTransient(error))) return fromServer;
  try {
    // While a failed read is tried again the error stays in [server]: the note does not come and go with every try.
    return (value: AsyncData(parse(copy.data)), savedAt: copy.savedAt, offline: error != null);
  } on Object {
    return fromServer;
  }
}

/// Above a copy while the server cannot be reached: when it was written, with the date unless that is today.
class SavedCopyNote extends ConsumerWidget {
  const SavedCopyNote(
    this.savedAt, {
    super.key,
    this.padding = const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
  });

  final DateTime savedAt;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final at = deviceTime(savedAt.millisecondsSinceEpoch);
    final now = deviceTime(ref.watch(clockProvider)().millisecondsSinceEpoch);
    final today = at.year == now.year && at.month == now.month && at.day == now.day;
    final time = today ? DateFormat.Hm(l10n.localeName).format(at) : dateTimeText(l10n, at);
    return Padding(
      key: const ValueKey('saved-copy-note'),
      padding: padding,
      child: Row(
        children: [
          Icon(AppIcons.cloudOff, size: 16, color: c.muted),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(l10n.savedCopyAt(time), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: c.muted)),
          ),
        ],
      ),
    );
  }
}
