import 'package:intl/intl.dart';

import '../../l10n/gen/app_localizations.dart';

/// A date in the order and separators of the UI language (ICU skeleton `yMd`: 2026/12/9 in Chinese, 12/9/2026 in
/// English), instead of a fixed `yyyy-MM-dd`.
String dateText(AppLocalizations l10n, DateTime t) => DateFormat.yMd(l10n.localeName).format(t);

/// [dateText] plus the time of day (skeleton `yMd` + `Hm`).
String dateTimeText(AppLocalizations l10n, DateTime t) => DateFormat.yMd(l10n.localeName).add_Hm().format(t);
