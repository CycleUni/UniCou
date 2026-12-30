import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/platform/projector_window.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

export '../../core/platform/projector_window.dart';

/// Opens a projector page from a strip: with its word where there is room, the icon alone on a phone.
class ProjectorButton extends StatelessWidget {
  const ProjectorButton({super.key, required this.location});
  final String location;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    void open() => context.push(location);
    return WindowSize.of(context).isCompact
        ? UIconButton(tooltip: l10n.liveProjector, icon: AppIcons.presentation, onPressed: open)
        : UButton.quiet(compact: true, icon: AppIcons.presentation, onPressed: open, label: Text(l10n.liveProjectShort));
  }
}

/// "Project in a new window", beside a projector button, so the console stays on the teacher's own display. Show it only
/// where [projectorWindowAvailableProvider] says so. [location] is the projector's address in the App.
class ProjectorWindowButton extends ConsumerWidget {
  const ProjectorWindowButton({super.key, required this.location, this.iconOnly = false});

  final String location;

  /// For a row of icon buttons: the words become the tooltip. Such a row has no room for it in a narrow browser window,
  /// so it is left out there.
  final bool iconOnly;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (iconOnly && WindowSize.of(context) == WindowSize.compact) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    // Nothing before `open`: the browser allows the window only within the tap itself.
    void open() {
      if (ref.read(projectorWindowProvider).open(location)) return;
      showToast(context, l10n.liveProjectorNewWindowBlocked, kind: UToastKind.error);
    }

    return iconOnly
        ? UIconButton(tooltip: l10n.liveProjectorNewWindow, icon: AppIcons.appWindow, onPressed: open)
        : UButton.quiet(onPressed: open, icon: AppIcons.appWindow, label: Text(l10n.liveProjectorNewWindow));
  }
}
