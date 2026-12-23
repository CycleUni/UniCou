import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../routing/router.dart';
import 'desktop_shell.dart';

/// Saves bytes the user downloaded: a browser download on Web, a save dialog on native (T-ATT-07); the desktop
/// apps then offer to show it in Finder / Explorer.
typedef FileSaver = Future<void> Function(String fileName, Uint8List bytes, String mimeType);

final fileSaverProvider = Provider<FileSaver>(
  (ref) =>
      (name, bytes, mime) => saveWithDialog(ref, name, bytes, mime),
);

@visibleForTesting
Future<void> saveWithDialog(Ref ref, String name, Uint8List bytes, String mime) async {
  final saved = await FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime);
  final shell = ref.read(desktopShellProvider);
  if (shell == null || saved == null || !saved.isScheme('file')) return;
  // After the caller's own "downloaded" message, so that this one, with the button, is the one left showing.
  unawaited(Future(() => _offerReveal(ref, shell, saved.toFilePath(windows: defaultTargetPlatform == TargetPlatform.windows))));
}

void _offerReveal(Ref ref, DesktopShell shell, String path) {
  final context = ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
  if (context == null || !context.mounted) return;
  final l10n = AppLocalizations.of(context);
  UToaster(ref.read(routerProvider).routerDelegate.navigatorKey.currentState?.overlay).show(
    l10n.uploadSaved(path.split(RegExp(r'[/\\]')).last),
    actionLabel: defaultTargetPlatform == TargetPlatform.macOS ? l10n.showInFinder : l10n.showInExplorer,
    onAction: () => unawaited(shell.reveal(path)),
    key: const ValueKey('saved-file'),
  );
}
