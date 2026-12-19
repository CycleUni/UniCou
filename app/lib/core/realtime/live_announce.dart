import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/gen/app_localizations.dart';

/// Tells a screen reader that a list changed under it after a live hint (docs/02-SDD.md 9.4.6): a list that is read again on
/// someone else's change is not reordered by a chip first, so this is the way a person who cannot see it learns of it.
void announceListUpdated(BuildContext context) {
  if (!context.mounted) return;
  unawaited(SemanticsService.sendAnnouncement(View.of(context), AppLocalizations.of(context).liveListUpdated, Directionality.of(context)));
}
