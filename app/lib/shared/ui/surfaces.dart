import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import '../paper/rule_divider.dart';
import 'button.dart';
import 'inset_ground.dart';
import 'page_width.dart';
import 'progress.dart';
import 'tappable.dart';

/// A card under a title, with the title's actions at its end. The title stands as far from the card's edge as in a card
/// without actions: a button is taller than the line, and reaches into the padding instead of pushing the title down.
class UHeadedCard extends StatelessWidget {
  const UHeadedCard({super.key, required this.title, this.actions = const [], required this.child});

  final String title;
  final List<Widget> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) => UCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: context.ui.minTarget),
            child: Row(
              children: [
                Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                ...actions,
              ],
            ),
          ),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: child),
      ],
    ),
  );
}

/// A sheet of card stock on the page: card ground, 1px line, 8px corners. With [onTap] the frame turns
/// interactive (lineStrong; hover / press deepen the ground, focus draws the ring — no accent frame). With [tint] the ground is the accent-soft tint
/// instead of the card face, so a group reads by ground and spacing rather than by ruled lines (D37).
/// An explicit [color] takes precedence over [tint].
class UCard extends StatelessWidget {
  const UCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.color,
    this.tint = false,
    this.semanticLabel,
    this.excludeFromSelection = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? color;
  final bool tint;
  final String? semanticLabel;

  /// A tappable card's text is control text (no selection, click cursor). Set false when the card
  /// body is real content the reader may copy. A card without [onTap] is a content container and
  /// always stays selectable.
  final bool excludeFromSelection;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    Widget face(Color border, Color ground) => DecoratedBox(
      decoration: BoxDecoration(
        color: ground,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: border, width: lw),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Padding(padding: padding, child: child),
      ),
    );
    final ground = color ?? (tint ? c.accentSoft : c.card);
    final body = onTap == null
        ? face(c.line, ground)
        : UTappable(
            onTap: onTap,
            semanticLabel: semanticLabel,
            excludeFromSelection: excludeFromSelection,
            builder: (context, s) {
              final pressed = s.contains(WidgetState.pressed);
              final card = face(c.lineStrong, pressed ? uPressedGround(ground, c.ink) : ground);
              return s.contains(WidgetState.focused) ? UFocusRing(radius: AppRadius.card, child: card) : card;
            },
          );
    return Padding(padding: margin, child: body);
  }
}

/// A rounded list object: one course, one home row. Raised ground, [AppRadius.object] corners, a
/// hairline border and the same soft shadow as the phone navigation capsule, so list objects and
/// the capsule read as one language in both themes. Selection is the accent-soft ground alone, no
/// accent frame; with [onTap] the ground deepens one step while pressed, and focus draws the shared ring at the object
/// radius. [frame] fixes the border color (the class in progress keeps its brick frame). Callers
/// own the page margins and the gap between objects (12 is the list rhythm).
class UObjectCard extends StatelessWidget {
  const UObjectCard({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.frame,
    this.frameWidth,
    this.selected = false,
    this.shadow = true,
    this.semanticLabel,
    this.enabled = true,
    this.excludeFromSelection = true,
    this.ground,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;

  /// Explicit ground instead of the raised / selected face (a pending row's gray). Pressed still
  /// deepens it one step.
  final Color? ground;

  /// Fixed border color; null follows the interaction state.
  final Color? frame;
  final double? frameWidth;

  /// Selected object: accent-soft ground, no accent frame (focus ring aside).
  final bool selected;

  /// Soft drop shadow; false keeps the raised card and border without a shadow.
  final bool shadow;
  final String? semanticLabel;

  /// False keeps the object a (disabled) control: taps ignored, text still excluded from
  /// selection, default cursor. Distinct from having no [onTap] at all, which is a content
  /// container whose text stays selectable.
  final bool enabled;

  /// See [UCard.excludeFromSelection].
  final bool excludeFromSelection;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final radius = BorderRadius.circular(AppRadius.object);
    Widget face(Color border, Color ground) => DecoratedBox(
      decoration: BoxDecoration(
        color: ground,
        borderRadius: radius,
        border: Border.all(color: border, width: frameWidth ?? lw),
        boxShadow: shadow ? [BoxShadow(color: c.ink.withValues(alpha: 0.08), blurRadius: 16, offset: const Offset(0, 4))] : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Padding(padding: padding, child: child),
      ),
    );
    final ground = this.ground ?? (selected ? c.accentSoft : c.raised);
    final body = onTap == null && onLongPress == null
        ? face(frame ?? c.line, ground)
        : UTappable(
            onTap: enabled ? onTap : null,
            onLongPress: enabled ? onLongPress : null,
            selected: selected ? true : null,
            semanticLabel: semanticLabel,
            excludeFromSelection: excludeFromSelection,
            // The ring is drawn here at the object radius, not UTappable's button radius.
            focusRing: false,
            builder: (context, s) {
              final pressed = s.contains(WidgetState.pressed);
              final card = face(frame ?? c.line, pressed ? uPressedGround(ground, c.ink) : ground);
              return s.contains(WidgetState.focused) ? UFocusRing(radius: AppRadius.object, child: card) : card;
            },
          );
    return Padding(padding: margin, child: body);
  }
}

/// One list object as a row: optional [leading], a [title] over a [subtitle], optional [trailing],
/// on the shared rounded object card. For a single object that stands by itself or asks for an action
/// now. Entries of a list the reader looks through (assignments, announcements, roster, notifications)
/// are [UListRow]s; [URow] is for grouped settings and menus. Callers own page margins and the 12 px
/// gap between objects.
class UObjectRow extends StatelessWidget {
  const UObjectRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.dense = false,
    this.enabled = true,
    this.threeLine = false,
    this.semanticLabel,
    this.excludeFromSelection = true,
    this.pendingLabel,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool dense;
  final bool enabled;
  final bool threeLine;
  final String? semanticLabel;

  /// Pending state (e.g. settling): gray ground, muted text, a spinner with this label in place of
  /// [trailing], and no tap / long-press — the row updates itself when the work lands, while the
  /// rows around it stay operable. Null = a normal row.
  final String? pendingLabel;

  /// A tappable (or disabled-but-tappable) row's title/subtitle are control text. Set false only
  /// when the subtitle is a content preview the reader may copy. A row with no [onTap] is an
  /// information row and stays selectable either way.
  final bool excludeFromSelection;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final pending = pendingLabel != null;
    return UObjectCard(
      onTap: pending ? null : onTap,
      onLongPress: pending ? null : onLongPress,
      enabled: enabled && !pending,
      excludeFromSelection: excludeFromSelection,
      selected: selected && !pending,
      ground: pending ? c.paper : null,
      semanticLabel: semanticLabel ?? pendingLabel,
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        dense ? AppSpacing.md : AppSpacing.lg,
        AppSpacing.md,
        dense ? AppSpacing.md : AppSpacing.lg,
      ),
      child: _EntryContent(
        title: title,
        subtitle: subtitle,
        leading: leading,
        trailing: trailing,
        selected: selected,
        dense: dense,
        enabled: enabled,
        threeLine: threeLine,
        pendingLabel: pendingLabel,
      ),
    );
  }
}

/// One entry of a list the reader looks through: the same parts as [UObjectRow] on the page itself, with a hairline
/// under it instead of a card around it, on every window width. Each row draws its own line, so lazy lists stay lazy;
/// the [first] one also draws the line above. Callers own the page margins and leave no gap between rows.
class UListRow extends StatelessWidget {
  const UListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.first = false,
    this.selected = false,
    this.dense = false,
    this.enabled = true,
    this.threeLine = false,
    this.semanticLabel,
    this.excludeFromSelection = true,
    this.pendingLabel,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// The first row under a heading or at the top of the list: a line above it too.
  final bool first;
  final bool selected;
  final bool dense;
  final bool enabled;
  final bool threeLine;
  final String? semanticLabel;

  /// See [UObjectRow.pendingLabel].
  final String? pendingLabel;

  /// See [UObjectRow.excludeFromSelection].
  final bool excludeFromSelection;

  @override
  Widget build(BuildContext context) {
    final pending = pendingLabel != null;
    final chosen = selected && !pending;
    final gap = dense ? AppSpacing.sm : AppSpacing.md;
    Widget face(Set<WidgetState> s) => Stack(
      children: [
        Positioned.fill(
          child: UInsetGround(
            states: s,
            selected: chosen,
            inset: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            idleGround: pending ? context.appColors.paper : null,
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: gap),
          child: _EntryContent(
            title: title,
            subtitle: subtitle,
            leading: leading,
            trailing: trailing,
            selected: selected,
            dense: dense,
            enabled: enabled,
            threeLine: threeLine,
            pendingLabel: pendingLabel,
          ),
        ),
      ],
    );
    final label = semanticLabel ?? pendingLabel;
    final body = onTap == null && onLongPress == null
        ? Semantics(container: true, selected: chosen ? true : null, label: label, child: face(const {}))
        : UTappable(
            onTap: enabled && !pending ? onTap : null,
            onLongPress: enabled && !pending ? onLongPress : null,
            selected: chosen ? true : null,
            semanticLabel: label,
            excludeFromSelection: excludeFromSelection,
            // The ring is drawn by the ground, at the ground's radius.
            focusRing: false,
            builder: (context, s) => face(s),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [if (first) const RuleDivider(), body, const RuleDivider()],
    );
  }
}

/// A result to read (a rate, a score, a total) with its label and details: a heavier line above and no frame, so that
/// figures side by side read as one printed summary and not as buttons. Callers own the gap between blocks.
class UFigureBlock extends StatelessWidget {
  const UFigureBlock({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      const RuleDivider(strong: true),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: child,
      ),
    ],
  );
}

/// What [UObjectRow] and [UListRow] have in common: the parts of the entry, without its ground.
class _EntryContent extends StatelessWidget {
  const _EntryContent({
    required this.title,
    required this.subtitle,
    required this.leading,
    required this.trailing,
    required this.selected,
    required this.dense,
    required this.enabled,
    required this.threeLine,
    required this.pendingLabel,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool selected;
  final bool dense;
  final bool enabled;
  final bool threeLine;
  final String? pendingLabel;

  /// "Question · Closed · 3 answers" goes on to the next line at a dot, not in the middle of a word (Chinese breaks anywhere).
  static Widget _facts(Widget subtitle) => switch (subtitle) {
    Text(:final data?, maxLines: null, :final style, :final key) when data.contains(_Facts.dot) && !data.contains('\n') => _Facts(
      data,
      key: key,
      style: style,
    ),
    _ => subtitle,
  };

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final pending = pendingLabel != null;
    final fg = pending || !enabled ? c.muted : (selected ? c.accent : c.ink);
    final name = DefaultTextStyle(style: (dense ? text.bodyMedium! : text.bodyLarge!).tinted(fg), child: title);
    final end = pending ? null : trailing;
    // [narrow]: the end of the row stands at the end of the title's line, so that the facts below have the whole width. A button
    // with words would leave the title a strip there and goes under both.
    final under = end is UButton;
    Widget row({required bool narrow, required double endWidth}) => ConstrainedBox(
      constraints: BoxConstraints(minHeight: context.ui.minTarget - AppSpacing.lg),
      child: Row(
        children: [
          if (leading != null) ...[
            IconTheme.merge(
              data: IconThemeData(color: pending || !enabled ? c.muted : (selected ? c.accent : c.inkSoft), size: AppIconSize.lg),
              child: leading!,
            ),
            const SizedBox(width: AppSpacing.md),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (narrow && !under)
                  Row(
                    children: [
                      Expanded(child: name),
                      const SizedBox(width: AppSpacing.sm),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: endWidth),
                        child: end,
                      ),
                    ],
                  )
                else
                  name,
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: DefaultTextStyle(
                      style: text.bodyMedium!.tinted(pending || !enabled ? c.muted : c.inkSoft),
                      maxLines: threeLine ? 12 : 2,
                      overflow: TextOverflow.ellipsis,
                      child: _facts(subtitle!),
                    ),
                  ),
                if (narrow && under)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: end,
                  ),
              ],
            ),
          ),
          if (pending) ...[
            const SizedBox(width: AppSpacing.sm),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                USpinner(size: AppIconSize.sm, color: c.muted, semanticLabel: pendingLabel),
                const SizedBox(width: AppSpacing.sm),
                Text(pendingLabel!, style: text.bodyMedium!.tinted(c.muted)),
              ],
            ),
          ] else if (end != null && !narrow) ...[
            const SizedBox(width: AppSpacing.sm),
            // Large text: the end of the row wraps before it squeezes the title away.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: endWidth),
              child: end,
            ),
          ],
        ],
      ),
    );
    final most = MediaQuery.sizeOf(context).width * 0.45;
    if (end == null || subtitle == null) return row(narrow: false, endWidth: most);
    final room = MediaQuery.textScalerOf(context).scale(under ? _roomForButton : _roomForEnd);
    return LayoutBuilder(
      // Two icon buttons still fit the narrowest pane.
      builder: (context, box) =>
          box.maxWidth < room ? row(narrow: true, endWidth: math.min(most, box.maxWidth * 0.6)) : row(narrow: false, endWidth: most),
    );
  }

  /// A list pane or a small phone is narrower: the end of the row would leave the facts a strip.
  static const _roomForEnd = 330.0;

  /// The same for a button with words: most of a phone's row.
  static const _roomForButton = 420.0;
}

/// Facts of an entry joined by [dot], each kept together while it fits a line. Still a [Text] of the whole string, for a screen
/// reader and for whoever looks for it.
class _Facts extends Text {
  const _Facts(super.data, {super.key, super.style});

  static const dot = ' · ';

  @override
  Widget build(BuildContext context) {
    final facts = data!.split(dot);
    final around = DefaultTextStyle.of(context);
    // What [Text] does by itself: the system's bold text, and selection where the row allows it.
    final own = around.style.merge(style).merge(MediaQuery.boldTextOf(context) ? const TextStyle(fontWeight: FontWeight.bold) : null);
    return Semantics(
      label: data,
      excludeSemantics: true,
      child: Wrap(
        children: [
          // No-break spaces: they count in the width, so that one line looks as if it were a single text.
          for (final (i, f) in facts.indexed)
            RichText(
              text: TextSpan(text: i < facts.length - 1 ? '$f\u00a0·\u00a0' : f, style: own),
              maxLines: around.maxLines,
              overflow: around.overflow,
              textScaler: MediaQuery.textScalerOf(context),
              selectionRegistrar: SelectionContainer.maybeOf(context),
              selectionColor: DefaultSelectionStyle.of(context).selectionColor ?? DefaultSelectionStyle.defaultColor,
            ),
        ],
      ),
    );
  }
}

/// One line of a list (the ListTile of this app): optional [leading], a [title] over a [subtitle], optional
/// [trailing]. Tappable rows tint to accent-soft on hover / press. For settings and menus, which group by
/// spacing and ground, not by ruled lines (D37; a list of entries is [UListRow]s): [ruled] is retained for
/// call-site compatibility and now adds grouping space below the row instead of drawing a hairline. The tint is an inset rounded ground
/// ([AppRadius.dialog] corners, inset from the row's edges; [selected] is the ground alone, no
/// accent frame — the same selected language as [UObjectCard]), never a square full-bleed band, so a settings menu reads in
/// the same object language as the cards beside it. Content position and the full-row touch target
/// are unchanged: only the painted ground is inset.
class URow extends StatelessWidget {
  const URow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.dense = false,
    this.enabled = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.threeLine = false,
    this.ruled = false,
    this.excludeFromSelection = true,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool dense;
  final bool enabled;
  final EdgeInsetsGeometry padding;

  /// Let the subtitle run to more lines (otherwise two).
  final bool threeLine;

  /// Grouping space below the row. The name is retained for call-site compatibility; no line is drawn.
  final bool ruled;

  /// A tappable (or disabled-but-tappable) row is a control: its text never joins a selection and
  /// the cursor is the click pointer (default while disabled). A row with no [onTap] is an
  /// information row (label + value) and stays selectable; set false only for a tappable row
  /// whose text is content the reader may copy.
  final bool excludeFromSelection;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    // D37: grouping is spacing, not a ruled line.
    final groupSpace = ruled ? AppSpacing.sm : 0.0;
    Widget content(Set<WidgetState> s) {
      final fg = enabled ? (selected ? c.accent : c.ink) : c.muted;
      final target = context.ui.minTarget;
      // Inset the painted ground up to 8px from each side, but never so far that it crowds the
      // content: a side keeps at least 8px between ground edge and content, so rows nested in a
      // padded card (small or zero horizontal padding) keep a smaller inset instead of shifting
      // their content. The default 16px padding gives the full 8px inset on both sides.
      final resolved = padding.resolve(Directionality.of(context));
      double inset(double side) => (side - AppSpacing.sm).clamp(0.0, AppSpacing.sm);
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: dense ? target : (subtitle == null ? (target > 52 ? target : 52) : 64)),
        child: Stack(
          children: [
            // The shared inset ground, childless behind the content: selected takes the
            // accent-soft ground alone, hover / focus the ground (and ring) alone.
            Positioned.fill(
              child: UInsetGround(
                states: s,
                selected: selected,
                inset: EdgeInsets.fromLTRB(inset(resolved.left), 2, inset(resolved.right), 2),
              ),
            ),
            Padding(
              padding: padding.add(
                EdgeInsets.only(top: dense ? AppSpacing.sm : AppSpacing.md, bottom: (dense ? AppSpacing.sm : AppSpacing.md) + groupSpace),
              ),
              child: IconTheme.merge(
                data: IconThemeData(color: enabled ? (selected ? c.accent : c.inkSoft) : c.muted, size: AppIconSize.lg),
                child: Row(
                  children: [
                    if (leading != null) ...[leading!, const SizedBox(width: 16)],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DefaultTextStyle(style: (dense ? text.bodyMedium! : text.bodyLarge!).tinted(fg), child: title),
                          if (subtitle != null)
                            Padding(
                              padding: const EdgeInsets.only(top: AppSpacing.xs),
                              child: DefaultTextStyle(
                                style: text.bodyMedium!.tinted(enabled ? c.inkSoft : c.muted),
                                maxLines: threeLine ? 12 : 2,
                                overflow: TextOverflow.ellipsis,
                                child: subtitle!,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (trailing != null) ...[const SizedBox(width: 12), trailing!],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (onTap == null && onLongPress == null) {
      // Information row: selectable content, I-beam is correct here.
      return Semantics(container: true, selected: selected ? true : null, child: content(const {}));
    }
    // Control row, enabled or not: UTappable excludes the text from selection; while disabled it
    // reports the disabled state and keeps the default cursor instead of the I-beam.
    // The ring is drawn in content() at the ground's radius, not UTappable's button radius.
    return UTappable(
      onTap: enabled ? onTap : null,
      onLongPress: enabled ? onLongPress : null,
      selected: selected ? true : null,
      focusRing: false,
      excludeFromSelection: excludeFromSelection,
      builder: (_, s) => content(s),
    );
  }
}

/// A row that opens to show [children] below it (the ExpansionTile of this app).
class UExpander extends StatefulWidget {
  const UExpander({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.children = const [],
    this.initiallyExpanded = false,
    this.onExpansionChanged,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final List<Widget> children;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;

  @override
  State<UExpander> createState() => _UExpanderState();
}

class _UExpanderState extends State<UExpander> {
  late bool _open = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final animate = !MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          expanded: _open,
          child: URow(
            title: widget.title,
            subtitle: widget.subtitle,
            leading: widget.leading,
            trailing: AnimatedRotation(
              turns: _open ? 0.5 : 0,
              duration: animate ? AppMotion.base : Duration.zero,
              curve: AppMotion.curve,
              child: const Icon(AppIcons.chevronDown, size: AppIconSize.lg),
            ),
            onTap: () {
              setState(() => _open = !_open);
              widget.onExpansionChanged?.call(_open);
            },
          ),
        ),
        AnimatedSize(
          duration: animate ? AppMotion.base : Duration.zero,
          curve: AppMotion.curve,
          alignment: Alignment.topCenter,
          child: _open
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: widget.children)
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// A count or a dot on top of [child] (navigation icons), or after it when [inline] (text tabs: on top it would
/// cover the label's last character).
class UBadge extends StatelessWidget {
  const UBadge({super.key, required this.child, this.count, this.dot = false, this.inline = false, this.color});

  final Widget child;
  final int? count;
  final bool dot;
  final bool inline;

  /// The mark's ground; brick unless the caller says otherwise (the notification dot is accent:
  /// something is waiting, nothing is wrong).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final n = count ?? 0;
    if (n <= 0 && !dot) return child;
    // Up to 9, then "9+": a tab only needs to say "there is something", and a single digit stays a circle.
    final label = n > 9 ? '9+' : '$n';
    final mark = n > 0
        ? Container(
            height: 16,
            constraints: const BoxConstraints(minWidth: 16),
            padding: EdgeInsets.symmetric(horizontal: label.length > 1 ? 4 : 0),
            decoration: BoxDecoration(color: color ?? c.brick, borderRadius: BorderRadius.circular(AppRadius.card)),
            alignment: Alignment.center,
            // A line exactly one font size tall (height 1, applied to the font's ascent and descent too) and no
            // letter spacing: the digit sits in the circle's center. Noto Sans TC's own ascent + descent is ~1.45em,
            // so letting the font keep them makes the box taller than the text and drops the digit below center.
            child: Text(
              label,
              textAlign: TextAlign.center,
              // onTertiary is the card face: >= 4.7:1 on brick in every palette (white on the dark brick was 3.3).
              style: Theme.of(context).textTheme.labelSmall
                  ?.strong(Theme.of(context).colorScheme.onTertiary)
                  .copyWith(
                    height: 1,
                    letterSpacing: 0,
                    leadingDistribution: TextLeadingDistribution.even,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
            ),
          )
        : Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color ?? c.brick, shape: BoxShape.circle),
          );
    if (inline) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          child,
          const SizedBox(width: 4),
          // Centred: inside a tab the row is as tall as the tab, and the mark keeps its own size.
          // The count is chrome: never selectable, never I-beam over the tab it sits on.
          Center(child: SelectionContainer.disabled(child: mark)),
        ],
      );
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        PositionedDirectional(
          top: n > 0 ? -4 : -1,
          end: n > 0 ? -8 : -1,
          child: SelectionContainer.disabled(child: mark),
        ),
      ],
    );
  }
}

/// True on a narrow window or with large text, where an action beside a text no longer fits.
bool uStacksActions(BuildContext context) => MediaQuery.sizeOf(context).width < MediaQuery.textScalerOf(context).scale(300);

/// A text with its action at the end of the line; the action goes under the text where both do not fit.
class UTextAction extends StatelessWidget {
  const UTextAction({super.key, required this.text, this.action});

  final Widget text;

  /// Null: the text alone, over the whole width.
  final Widget? action;

  @override
  Widget build(BuildContext context) => action == null
      ? text
      : uStacksActions(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            text,
            Align(alignment: AlignmentDirectional.centerEnd, child: action),
          ],
        )
      : Row(
          children: [
            Expanded(child: text),
            const SizedBox(width: AppSpacing.sm),
            action!,
          ],
        );
}

/// The bottom of a page's scroll view.
extension UPagePadding on EdgeInsets {
  /// These insets plus what lies over the bottom of the page ([UNoticeDock], the phone's floating bar, the system's own), so that
  /// the last item can be scrolled clear of it.
  EdgeInsets clearOfBottom(BuildContext context) => copyWith(bottom: bottom + MediaQuery.paddingOf(context).bottom);
}

/// The tools or the summary of a page ([head]) and what they are about ([slivers]) in ONE scroll: a wheel or a finger anywhere
/// moves both, and a short window or large text never squeezes the one into a strip beside the other. What must always be on
/// screen (a Save bar) stands outside. Loading, empty and error views go in a [UFillSliver].
class UHeadBody extends StatelessWidget {
  const UHeadBody({super.key, this.head, required this.slivers, this.width, this.controller, this.physics});

  final Widget? head;
  final List<Widget> slivers;

  /// How wide the content gets; null: all of it. The room beside it scrolls too.
  final PageWidth? width;
  final ScrollController? controller;
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: controller,
    physics: physics,
    slivers: [
      if (head != null) _column(SliverToBoxAdapter(child: head)),
      for (final s in slivers) _column(s),
      SliverPadding(padding: EdgeInsets.zero.clearOfBottom(context)),
    ],
  );

  Widget _column(Widget sliver) => switch (width) {
    null => sliver,
    final width => SliverLayoutBuilder(
      builder: (context, room) => SliverPadding(padding: width.margins(context, room.crossAxisExtent), sliver: sliver),
    ),
  };
}

/// Something that is no list, under the head of a [UHeadBody]: at least as tall as the rest of the window, so that an empty view
/// stands in the middle of it.
class UFillSliver extends StatelessWidget {
  const UFillSliver({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    // The scroll view keeps clear of the bottom already.
    final body = MediaQuery.removePadding(context: context, removeBottom: true, child: child);
    return SliverLayoutBuilder(
      builder: (_, room) => SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(0, room.viewportMainAxisExtent - room.precedingScrollExtent - bottom)),
          child: body,
        ),
      ),
    );
  }
}

/// Padding whose content scrolls where the place for it is too short (large text, an open keyboard). Inside a list it is
/// plain padding: the list already scrolls, and a second scroll view would take its pull to refresh.
class UFitScroll extends StatelessWidget {
  const UFitScroll({super.key, required this.padding, required this.child}) : _at = null;

  /// The child in the middle of the place, which scrolls as a whole: up to its edges, not only where the child is.
  const UFitScroll.middle({super.key, required this.padding, required this.child}) : _at = Alignment.center;

  /// The same at the top: a question starts where the eye does.
  const UFitScroll.top({super.key, required this.padding, required this.child}) : _at = Alignment.topCenter;

  final EdgeInsets padding;
  final Widget child;
  final Alignment? _at;

  @override
  Widget build(BuildContext context) {
    final at = _at;
    if (Scrollable.maybeOf(context, axis: Axis.vertical) != null) {
      final inset = Padding(padding: padding, child: child);
      return at == null ? inset : Align(alignment: at, child: inset);
    }
    final inset = padding.clearOfBottom(context);
    if (at == null) return SingleChildScrollView(primary: false, padding: inset, child: child);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        primary: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.hasBoundedHeight ? box.maxHeight : 0),
          child: Align(
            alignment: at,
            child: Padding(padding: inset, child: child),
          ),
        ),
      ),
    );
  }
}
