import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';

import '../../core/platform/desktop_shell.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// macOS and Windows: while [child]'s page is in front and [onFile] is set, a file dropped anywhere on the window goes
/// to [onFile], under the same checks as a picked one. Of several files the first is taken. With [extensions], other
/// files are refused with a message. On phones and the web this is just [child].
class FileDropArea extends ConsumerStatefulWidget {
  const FileDropArea({super.key, required this.child, required this.onFile, this.extensions});

  final Widget child;
  final void Function(XFile file, String name)? onFile;
  final Set<String>? extensions;

  @override
  ConsumerState<FileDropArea> createState() => _FileDropAreaState();
}

class _FileDropAreaState extends ConsumerState<FileDropArea> implements FileDropTarget {
  DesktopShell? _shell;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    _shell = ref.read(desktopShellProvider);
    if (widget.onFile != null) _shell?.addTarget(this);
  }

  /// The system shows that a file can be dropped only while there is a target.
  @override
  void didUpdateWidget(FileDropArea old) {
    super.didUpdateWidget(old);
    if ((old.onFile == null) == (widget.onFile == null)) return;
    if (widget.onFile != null) {
      _shell?.addTarget(this);
    } else {
      _shell?.removeTarget(this);
      _over = false;
    }
  }

  @override
  void dispose() {
    _shell?.removeTarget(this);
    super.dispose();
  }

  @override
  bool accepts() => mounted && widget.onFile != null && (ModalRoute.of(context)?.isCurrent ?? true) && TickerMode.valuesOf(context).enabled;

  @override
  void dragging(bool over) {
    if (mounted && over != _over) setState(() => _over = over);
  }

  @override
  void drop(List<String> paths) {
    final path = paths.first;
    final name = path.split(RegExp(r'[/\\]')).last;
    final allowed = widget.extensions;
    if (allowed != null && !allowed.contains(name.toLowerCase().split('.').last)) {
      UToaster.of(context).show(AppLocalizations.of(context).dropWrongType([for (final e in allowed) '.$e'].join(' ')));
      return;
    }
    widget.onFile?.call(XFile(path), name);
  }

  @override
  Widget build(BuildContext context) {
    if (_shell == null) return widget.child;
    return DecoratedBox(
      key: const ValueKey('file-drop-area'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(border: Border.all(color: _over ? context.appColors.accent : const Color(0x00000000), width: 3)),
      child: widget.child,
    );
  }
}

/// "You can also drop the file here", under a pick button; nothing on phones and the web.
class FileDropHint extends ConsumerWidget {
  const FileDropHint({super.key, this.textAlign = TextAlign.center});

  final TextAlign textAlign;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(desktopShellProvider) == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(AppLocalizations.of(context).dropHint, style: Theme.of(context).textTheme.bodyMedium, textAlign: textAlign),
        );
}
