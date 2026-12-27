import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTextSelectionToolbarButton;
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';

/// Phones and tablets, in a browser too.
bool get _touch => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// The menu of selected text (cut, copy, paste, select all). Its shape is the platform's; the words are set in the app's own
/// text style, because the toolkit's buttons name no font and a browser has none for Chinese: they came out as boxes.
Widget uSelectionMenu(BuildContext context, {required TextSelectionToolbarAnchors anchors, required List<ContextMenuButtonItem> items}) {
  if (items.isEmpty) return const SizedBox.shrink();
  // An app has the system's fonts.
  if (!kIsWeb && !debugSelectionMenuOnWeb) return AdaptiveTextSelectionToolbar.buttonItems(anchors: anchors, buttonItems: items);
  final style = Theme.of(context).textTheme.bodyMedium;
  final platform = Theme.of(context).platform;
  Widget button(int i, ContextMenuButtonItem item) {
    final label = Text(AdaptiveTextSelectionToolbar.getButtonLabel(context, item), style: style);
    return switch (platform) {
      TargetPlatform.iOS => CupertinoTextSelectionToolbarButton(onPressed: item.onPressed, child: label),
      TargetPlatform.android || TargetPlatform.fuchsia => TextSelectionToolbarTextButton(
        padding: TextSelectionToolbarTextButton.getPadding(i, items.length),
        onPressed: item.onPressed,
        child: label,
      ),
      _ => DesktopTextSelectionToolbarButton(onPressed: item.onPressed ?? () {}, child: label),
    };
  }

  return AdaptiveTextSelectionToolbar(anchors: anchors, children: [for (final (i, item) in items.indexed) button(i, item)]);
}

/// Tests show the browser's menu with this.
@visibleForTesting
bool debugSelectionMenuOnWeb = false;

Widget _areaMenu(BuildContext context, SelectableRegionState region) =>
    uSelectionMenu(context, anchors: region.contextMenuAnchors, items: region.contextMenuButtonItems);

/// Text anywhere on a page can be selected with a mouse. Not by touch: there a finger that rests a moment before it scrolls
/// is a long press, which selected whatever lay under it. What people copy on a phone is a [USelectableText].
class UPageSelection extends StatelessWidget {
  const UPageSelection({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => _touch ? child : SelectionArea(contextMenuBuilder: _areaMenu, child: child);
}

/// Text written to be read and copied (an announcement, a message, a link): a long press selects it on a phone too.
class USelectableText extends StatelessWidget {
  const USelectableText(this.data, {super.key, this.style, this.maxLines, this.textAlign});

  final String data;
  final TextStyle? style;
  final int? maxLines;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) => SelectableText(
    data,
    style: style,
    maxLines: maxLines,
    textAlign: textAlign,
    contextMenuBuilder: (context, text) => uSelectionMenu(context, anchors: text.contextMenuAnchors, items: text.contextMenuButtonItems),
  );
}
