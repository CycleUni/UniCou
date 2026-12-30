import 'package:material_ui/material_ui.dart';

import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// The text box pinned under a topic's replies or a message thread: grows to four lines, sends on the button or
/// the keyboard's send key. [onSend] gets the trimmed text and the composer's idempotency key (D30: held here,
/// reused on a manual retry, rotated only after a send succeeds) and returns true when it went through (the box clears).
class DiscussionComposer extends StatefulWidget {
  const DiscussionComposer({
    super.key,
    required this.hint,
    required this.maxLength,
    required this.onSend,
    this.fieldKey,
    this.sendKey,
    this.maxWidth = double.infinity,
  });

  final String hint;
  final int maxLength;
  final Future<bool> Function(String text, String idempotencyKey) onSend;
  final Key? fieldKey;
  final Key? sendKey;

  /// Widest the field and its button get, centred on the band.
  final double maxWidth;

  @override
  State<DiscussionComposer> createState() => _DiscussionComposerState();
}

class _DiscussionComposerState extends State<DiscussionComposer> {
  final _text = TextEditingController();
  bool _sending = false;

  /// D30: held for the composer's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await widget.onSend(text, _createKey.value);
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      _createKey.rotate();
      _text.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return UKeepClear(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.card,
          border: Border(
            top: BorderSide(color: c.line, width: context.ui.lineWidth),
          ),
        ),
        child: SafeArea(
          top: false,
          child: _Column(
            maxWidth: widget.maxWidth,
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: UTextField(
                    key: widget.fieldKey,
                    controller: _text,
                    hint: widget.hint,
                    maxLength: widget.maxLength,
                    showCounter: false,
                    maxLines: 4,
                    minLines: 1,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                  ),
                ),
                const SizedBox(width: 4),
                UIconButton(
                  key: widget.sendKey,
                  tooltip: AppLocalizations.of(context).discSend,
                  icon: AppIcons.send,
                  onPressed: _sending ? null : _send,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Column extends StatelessWidget {
  const _Column({required this.maxWidth, required this.padding, required this.child});
  final double maxWidth;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// A one-line notice in place of the composer (replies closed, messages off).
class DiscussionNotice extends StatelessWidget {
  const DiscussionNotice(this.message, {super.key, this.maxWidth = double.infinity});
  final String message;

  /// See [DiscussionComposer.maxWidth].
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: c.line, width: context.ui.lineWidth),
        ),
      ),
      child: SafeArea(
        top: false,
        child: _Column(
          maxWidth: maxWidth,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(AppIcons.lock, size: 16, color: c.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: c.muted)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
