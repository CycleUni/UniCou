import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'button.dart';
import 'surfaces.dart';
import 'tappable.dart';

/// What a [UNotice] is about; it picks the colours and, unless one is given, the icon.
enum UNoticeKind { info, success, warning, caution, danger }

/// Something the page has to say for as long as it holds; a toast ([UToast]) is the same card, gone by itself. A rounded card on the soft ground of
/// its [kind], with the corners and the shadow of the list objects ([UObjectCard]). An icon, the [message] with an optional
/// [detail] under it, [actions] at the end (below the text where both do not fit) and a close button for [onClose]. With
/// [onTap] the text opens something.
///
/// [atPageTop]: above the page's own content, with the page's margins at its sides and a gap above; several simply stack.
class UNotice extends StatelessWidget {
  const UNotice({
    super.key,
    this.kind = UNoticeKind.info,
    this.icon,
    required this.message,
    this.detail,
    this.actions = const [],
    this.onTap,
    this.tapKey,
    this.tapTooltip,
    this.tapLabel,
    this.onClose,
    this.closeKey,
    this.closeTooltip,
    this.atPageTop = false,
    this.liveRegion = false,
  }) : assert(onClose == null || closeTooltip != null, 'the close button needs its words');

  final UNoticeKind kind;
  final IconData? icon;
  final Widget message;
  final Widget? detail;
  final List<Widget> actions;

  final VoidCallback? onTap;
  final Key? tapKey;
  final String? tapTooltip;

  /// Read out in place of the texts.
  final String? tapLabel;

  final VoidCallback? onClose;
  final Key? closeKey;
  final String? closeTooltip;
  final bool atPageTop;

  /// Read out by a screen reader when it appears. Set it here, not with a [Semantics] around the card: the card is its own node.
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final (ground, ink, defaultIcon) = switch (kind) {
      UNoticeKind.info => (c.infoContainer, c.onInfoContainer, AppIcons.info),
      UNoticeKind.success => (c.successContainer, c.onSuccessContainer, AppIcons.circleCheckBig),
      UNoticeKind.warning => (c.warningContainer, c.onWarningContainer, AppIcons.circleAlert),
      UNoticeKind.caution => (c.cautionContainer, c.onCautionContainer, AppIcons.circleAlert),
      UNoticeKind.danger => (c.dangerContainer, c.onDangerContainer, AppIcons.circleAlert),
    };
    // Whole styles, not merged ones: the site's notice sits above the pages, where there is none to inherit.
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DefaultTextStyle(
          style: text.bodyMedium!.copyWith(color: ink),
          child: message,
        ),
        if (detail != null)
          DefaultTextStyle(
            style: text.bodySmall!.copyWith(color: ink),
            child: detail!,
          ),
      ],
    );
    // Two buttons beside a text need more than the width UTextAction asks for.
    final under = actions.length > 1 && MediaQuery.sizeOf(context).width < MediaQuery.textScalerOf(context).scale(380);
    final line = Row(
      children: [
        Icon(icon ?? defaultIcon, size: AppIconSize.md, color: ink),
        const SizedBox(width: 12),
        Expanded(
          child: under
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    words,
                    Wrap(alignment: WrapAlignment.end, children: actions),
                  ],
                )
              : UTextAction(
                  text: words,
                  action: actions.isEmpty ? null : Wrap(alignment: WrapAlignment.end, children: actions),
                ),
        ),
        if (onTap != null) ...[const SizedBox(width: 4), Icon(AppIcons.chevronDown, size: AppIconSize.md, color: ink)],
      ],
    );
    final end = onClose == null ? (actions.isEmpty ? 16.0 : 8.0) : 4.0;
    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: context.ui.minTarget),
      child: Padding(padding: EdgeInsetsDirectional.fromSTEB(16, 8, end, 8), child: line),
    );
    final card = Semantics(
      container: true,
      liveRegion: liveRegion,
      child: UObjectCard(
        ground: ground,
        frame: ink.withValues(alpha: 0.2),
        child: Row(
          children: [
            Expanded(
              child: onTap == null
                  ? content
                  : UTappable(
                      key: tapKey,
                      tooltip: tapTooltip,
                      semanticLabel: tapLabel,
                      excludeChildSemantics: tapLabel != null,
                      onTap: onTap,
                      builder: (_, _) => content,
                    ),
            ),
            if (onClose != null) ...[
              UIconButton(key: closeKey, tooltip: closeTooltip!, icon: AppIcons.x, onPressed: onClose),
              const SizedBox(width: 4),
            ],
          ],
        ),
      ),
    );
    if (!atPageTop) return card;
    final side = WindowSize.of(context).isCompact ? 16.0 : 24.0;
    // A window with little height keeps it for the page.
    final low = MediaQuery.sizeOf(context).height < 480;
    return SafeArea(
      top: false,
      bottom: false,
      child: Padding(padding: EdgeInsets.fromLTRB(side, low ? 4 : 8, side, low ? 2 : 4), child: card),
    );
  }
}
