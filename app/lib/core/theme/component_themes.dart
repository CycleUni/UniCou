import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'tokens.dart';
import 'ui_metrics.dart';

/// Keeps a page out of the root SelectionArea until its transition settles. The selection delegate
/// sorts newly registered selectables by screen position in a microtask, before a transitioning
/// page has been laid out; reading the slide's fractional translation then asserts (and the failed
/// registration later asserts again on removal). Disabling selection during the transition and
/// enabling it once settled registers the page only after layout. The wrapper type never changes,
/// so the page below keeps its state across the switch.
class _SelectionGate extends StatefulWidget {
  const _SelectionGate({required this.animation, required this.secondaryAnimation, required this.child});

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  State<_SelectionGate> createState() => _SelectionGateState();
}

class _SelectionGateState extends State<_SelectionGate> {
  // MultiSelectableSelectionContainerDelegate is abstract (ensureChildUpdated is left to
  // subclasses); the SDK's concrete StaticSelectionContainerDelegate provides it.
  final _delegate = StaticSelectionContainerDelegate();

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    builder: (context, child) => AnimatedBuilder(
      animation: widget.secondaryAnimation,
      builder: (context, _) {
        final settled =
            widget.animation.status == AnimationStatus.completed && widget.secondaryAnimation.status == AnimationStatus.dismissed;
        return settled ? SelectionContainer(delegate: _delegate, child: child!) : SelectionContainer.disabled(child: child!);
      },
    ),
    child: widget.child,
  );
}

/// The native Cupertino transition, with the same selection gate as the paper slide.
class _CupertinoPageTransitionsBuilder extends PageTransitionsBuilder {
  const _CupertinoPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => const CupertinoPageTransitionsBuilder().buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    _SelectionGate(animation: animation, secondaryAnimation: secondaryAnimation, child: child),
  );
}

/// "Paper slide": the new page slides in from the right like the next sheet laid on the pile, while the page
/// under it drifts a little to the left (parallax). Replaces Material's zoom / fade-upwards transitions.
/// iOS and macOS use the native Cupertino transition instead, which keeps the edge swipe-back gesture.
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  static final _in = Tween<Offset>(begin: const Offset(0.18, 0), end: Offset.zero);
  static final _under = Tween<Offset>(begin: Offset.zero, end: const Offset(-0.06, 0));

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return _SelectionGate(animation: animation, secondaryAnimation: secondaryAnimation, child: child);
    }
    final curved = CurvedAnimation(parent: animation, curve: AppMotion.curve, reverseCurve: Curves.easeInCubic);
    final fade = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, 0.6, curve: Curves.easeOut),
    );
    final under = CurvedAnimation(parent: secondaryAnimation, curve: AppMotion.curve, reverseCurve: Curves.easeInCubic);
    return SlideTransition(
      position: under.drive(_under),
      child: FadeTransition(
        opacity: fade,
        child: SlideTransition(
          position: curved.drive(_in),
          child: _SelectionGate(animation: animation, secondaryAnimation: secondaryAnimation, child: child),
        ),
      ),
    );
  }
}

const appPageTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: AppPageTransitionsBuilder(),
    TargetPlatform.iOS: _CupertinoPageTransitionsBuilder(),
    TargetPlatform.macOS: _CupertinoPageTransitionsBuilder(),
    TargetPlatform.windows: AppPageTransitionsBuilder(),
    TargetPlatform.linux: AppPageTransitionsBuilder(),
    TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
  },
);

/// Boundary shape of a card: 1px [AppColors.lineStrong] when the card can be tapped, else the quiet
/// [AppColors.line]. Used by the theme (quiet default) and by tappable paper widgets.
RoundedRectangleBorder appCardShape(AppColors c, {bool interactive = false, double lineWidth = 1, double radius = AppRadius.card}) =>
    RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(color: interactive ? c.lineStrong : c.line, width: lineWidth),
    );

/// Boxed (rectangular, filled) text-field theme, for forms that sit inside dialogs. The default theme is
/// underline-only; wrap a subtree in [BoxedFields] to switch it to boxed fields.
InputDecorationThemeData boxedInputDecorationTheme(BuildContext context) {
  final theme = Theme.of(context);
  final c = context.appColors;
  final lw = context.ruleWidth;
  final text = theme.textTheme;
  OutlineInputBorder b(Color color, double w) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(AppRadius.input),
    borderSide: BorderSide(color: color, width: w),
  );
  return theme.inputDecorationTheme.copyWith(
    filled: true,
    fillColor: c.card,
    contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
    border: b(c.lineStrong, lw),
    enabledBorder: b(c.lineStrong, lw),
    focusedBorder: b(c.accent, lw * 2),
    errorBorder: b(c.danger, lw * 2),
    focusedErrorBorder: b(c.danger, lw * 2),
    disabledBorder: b(c.line, lw),
    labelStyle: text.bodyMedium!.copyWith(color: c.inkSoft),
  );
}

/// Switches text fields below it from the default underline style to boxed fields.
class BoxedFields extends StatelessWidget {
  const BoxedFields({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(inputDecorationTheme: boxedInputDecorationTheme(context)),
    child: child,
  );
}

/// Component themes on top of one palette. `lineWidth` is 1 normally, 2 in projector mode; `minTarget`
/// raises the button / tile minimum size (projector 56 dp). Flat throughout: no elevation, no tint, no
/// pills; structure comes from 1px lines (`line` decorative, `lineStrong` interactive).
ThemeData applyComponentThemes(ThemeData base, AppPalette p, AppColors c, TextTheme text, {double lineWidth = 1, double? minTarget}) {
  final scheme = base.colorScheme;
  final line = BorderSide(color: p.line, width: lineWidth);
  final strong = BorderSide(color: p.lineStrong, width: lineWidth);
  final lw = lineWidth;
  RoundedRectangleBorder shape(double r, [BorderSide side = BorderSide.none]) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(r), side: side);
  UnderlineInputBorder underline(Color color, double w) => UnderlineInputBorder(
    borderSide: BorderSide(color: color, width: w),
  );
  const clear = Colors.transparent;
  bool has(Set<WidgetState> s, WidgetState x) => s.contains(x);
  bool active(Set<WidgetState> s) => has(s, WidgetState.pressed) || has(s, WidgetState.hovered) || has(s, WidgetState.focused);

  final buttonText = text.labelLarge!.copyWith(fontSize: 15);
  final targetHeight = minTarget ?? 48.0;
  final buttonMin = Size(minTarget ?? 64, targetHeight);
  const buttonPadding = EdgeInsets.symmetric(horizontal: 20);
  final buttonShape = shape(AppRadius.button);
  const flat = WidgetStatePropertyAll<Color>(clear);
  final softOverlay = WidgetStateProperty.resolveWith<Color?>((s) => active(s) ? p.accentSoft : null);

  final menuStyle = MenuStyle(
    backgroundColor: WidgetStatePropertyAll(p.raised),
    surfaceTintColor: flat,
    shadowColor: flat,
    elevation: const WidgetStatePropertyAll(0),
    shape: WidgetStatePropertyAll(shape(AppRadius.button, strong)),
  );

  return base.copyWith(
    scaffoldBackgroundColor: p.paper,
    canvasColor: p.paper,
    splashFactory: NoSplash.splashFactory, // flat, no ripple; state shown by fill instead
    splashColor: clear,
    highlightColor: clear,
    hoverColor: p.accentSoft,
    focusColor: p.accentSoft,
    dividerColor: p.line,
    textTheme: text,
    primaryTextTheme: text,
    pageTransitionsTheme: appPageTransitions,
    // D54: the selection wash is the accent at 32% — accentSoft alone is only 1.09-1.35:1 against
    // paper/card, too faint to see what is selected; at 32% it clears 1.5:1 on both grounds in
    // every palette while ink on the wash stays above 6.5:1 (on_colour_contrast_test).
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.accent,
      selectionColor: p.accent.withValues(alpha: 0.32),
      selectionHandleColor: p.accent,
    ),
    extensions: [
      c,
      UiMetrics(lineWidth: lineWidth, minTarget: minTarget ?? 48),
    ],
    cardTheme: CardThemeData(
      color: p.card,
      surfaceTintColor: clear,
      shadowColor: clear,
      elevation: 0,
      shape: shape(AppRadius.card, line),
      clipBehavior: Clip.antiAlias,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.paper,
      foregroundColor: p.ink,
      surfaceTintColor: clear,
      shadowColor: clear,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      // The bottom hairline is the shape's border, so the bar keeps one line at rest and while scrolled.
      shape: Border(
        bottom: BorderSide(color: p.line, width: lw),
      ),
      titleTextStyle: text.titleLarge!.copyWith(fontSize: 20),
      iconTheme: IconThemeData(color: p.ink),
      actionsIconTheme: IconThemeData(color: p.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(buttonMin),
        padding: const WidgetStatePropertyAll(buttonPadding),
        shape: WidgetStatePropertyAll(buttonShape),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: flat,
        surfaceTintColor: flat,
        overlayColor: flat,
        textStyle: WidgetStatePropertyAll(buttonText),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => has(s, WidgetState.disabled) ? p.line : (active(s) ? p.accentInk : p.accent),
        ),
        foregroundColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.disabled) ? p.muted : p.onAccent),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: buttonMin,
        padding: buttonPadding,
        shape: buttonShape,
        elevation: 0,
        shadowColor: clear,
        surfaceTintColor: clear,
        textStyle: buttonText,
        backgroundColor: p.card,
        foregroundColor: p.ink,
      ).copyWith(side: WidgetStatePropertyAll(strong)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(buttonMin),
        padding: const WidgetStatePropertyAll(buttonPadding),
        shape: WidgetStatePropertyAll(buttonShape),
        elevation: const WidgetStatePropertyAll(0),
        textStyle: WidgetStatePropertyAll(buttonText),
        overlayColor: softOverlay,
        foregroundColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.disabled) ? p.muted : p.ink),
        side: WidgetStateProperty.resolveWith(
          (s) => has(s, WidgetState.disabled)
              ? line
              : active(s)
              ? BorderSide(color: p.accent, width: lw)
              : strong,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(Size(minTarget ?? 48, targetHeight)),
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: AppSpacing.md)),
        shape: WidgetStatePropertyAll(buttonShape),
        textStyle: WidgetStatePropertyAll(buttonText),
        overlayColor: softOverlay,
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => has(s, WidgetState.disabled) ? p.muted : (active(s) ? p.accentInk : p.accent),
        ),
      ),
    ),
    iconButtonTheme: minTarget == null ? null : IconButtonThemeData(style: IconButton.styleFrom(minimumSize: Size(minTarget, minTarget))),
    // Default: underline-only fields (1px lineStrong, focus 2px accent, error 2px danger). Boxed fields for
    // dialogs: wrap in [BoxedFields].
    inputDecorationTheme: InputDecorationThemeData(
      filled: false,
      isDense: false,
      contentPadding: const EdgeInsets.symmetric(vertical: 12),
      border: underline(p.lineStrong, lw),
      enabledBorder: underline(p.lineStrong, lw),
      focusedBorder: underline(p.accent, lw * 2),
      errorBorder: underline(c.danger, lw * 2),
      focusedErrorBorder: underline(c.danger, lw * 2),
      disabledBorder: underline(p.line, lw),
      labelStyle: text.bodyMedium!.copyWith(color: p.inkSoft),
      floatingLabelStyle: text.bodyMedium!.copyWith(color: p.accent),
      hintStyle: text.bodyMedium!.copyWith(color: p.muted),
      helperStyle: text.bodyMedium!.copyWith(color: p.inkSoft),
      errorStyle: text.bodyMedium!.copyWith(color: c.danger),
      prefixIconColor: p.inkSoft,
      suffixIconColor: p.inkSoft,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.card,
      selectedColor: p.accentSoft,
      disabledColor: p.paper,
      // Selection is the accent-soft ground plus accent label/check, no accent frame.
      side: WidgetStateBorderSide.resolveWith((_) => strong),
      shape: shape(AppRadius.chip),
      labelStyle: StatefulTextStyle(
        text.labelLarge!.copyWith(color: p.ink),
        (s) => text.labelLarge!.copyWith(color: has(s, WidgetState.selected) ? p.accent : p.ink),
      ),
      secondaryLabelStyle: text.labelLarge!.copyWith(color: p.accent),
      checkmarkColor: p.accent,
      elevation: 0,
      pressElevation: 0,
      shadowColor: clear,
      surfaceTintColor: clear,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(shape(AppRadius.button)),
        side: WidgetStatePropertyAll(strong),
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        minimumSize: minTarget == null ? null : WidgetStatePropertyAll(Size(minTarget, minTarget)),
        overlayColor: flat,
        backgroundColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.selected) ? p.accentSoft : p.card),
        foregroundColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.selected) ? p.accent : p.ink),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.accent,
      foregroundColor: p.onAccent,
      hoverColor: p.accentInk,
      focusColor: p.accentInk,
      splashColor: clear,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      disabledElevation: 0,
      shape: shape(AppRadius.button),
      extendedTextStyle: buttonText,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.inverse,
      contentTextStyle: text.bodyMedium!.copyWith(color: p.onInverse),
      actionTextColor: p.onInverse,
      disabledActionTextColor: p.onInverse,
      elevation: 0,
      shape: shape(AppRadius.button, p.inverse == p.card ? strong : BorderSide.none),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.raised,
      surfaceTintColor: clear,
      shadowColor: clear,
      elevation: 0,
      shape: shape(AppRadius.dialog, strong),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.raised,
      surfaceTintColor: clear,
      shadowColor: clear,
      modalBackgroundColor: p.raised,
      elevation: 0,
      modalElevation: 0,
      showDragHandle: false,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.dialog)),
        side: strong,
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: p.raised,
      surfaceTintColor: clear,
      shadowColor: clear,
      elevation: 0,
      shape: shape(AppRadius.dialog, strong),
    ),
    timePickerTheme: TimePickerThemeData(backgroundColor: p.raised, shape: shape(AppRadius.dialog, strong)),
    // The nav bar's top edge is drawn by AdaptiveScaffold (a lineStrong Divider above the bar): the
    // NavigationBar theme has no border property.
    navigationBarTheme: NavigationBarThemeData(
      // Phones: Material's 80 dp bar plus the home-indicator inset read as a thick slab; 54 dp keeps the targets
      // (each item spans the full height) and gives the page back about a third of the bar (iOS tab bars are 49 pt).
      height: 54,
      backgroundColor: p.paper,
      surfaceTintColor: clear,
      shadowColor: clear,
      elevation: 0,
      // D54: the selected destination carries the accent-soft ground, like other selected states.
      indicatorColor: p.accentSoft,
      indicatorShape: shape(AppRadius.button),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => text.labelSmall!.copyWith(
          height: 1.1,
          color: has(s, WidgetState.selected) ? p.accent : p.inkSoft,
          fontWeight: has(s, WidgetState.selected) ? FontWeight.w800 : FontWeight.w500,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(size: 22, color: has(s, WidgetState.selected) ? p.accent : p.inkSoft),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: p.paper,
      elevation: 0,
      // D54: accent-soft ground for the selected destination, as in the bottom bar.
      indicatorColor: p.accentSoft,
      indicatorShape: shape(AppRadius.button),
      labelType: NavigationRailLabelType.all,
      selectedIconTheme: IconThemeData(color: p.accent),
      unselectedIconTheme: IconThemeData(color: p.inkSoft),
      selectedLabelTextStyle: text.labelMedium!.copyWith(color: p.accent, fontWeight: FontWeight.w800),
      unselectedLabelTextStyle: text.labelMedium!.copyWith(color: p.inkSoft, fontWeight: FontWeight.w500),
    ),
    listTileTheme: ListTileThemeData(
      shape: shape(AppRadius.button),
      iconColor: p.inkSoft,
      textColor: p.ink,
      selectedColor: p.accent,
      selectedTileColor: p.accentSoft,
      minVerticalPadding: 8,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      titleTextStyle: text.labelLarge!.copyWith(fontSize: 15),
      subtitleTextStyle: text.bodyMedium!.copyWith(color: p.inkSoft),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: p.accent,
      unselectedLabelColor: p.inkSoft,
      labelStyle: text.labelLarge,
      unselectedLabelStyle: text.labelLarge!.copyWith(fontWeight: FontWeight.w500),
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(color: p.accent, width: lw * 2),
      ),
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: p.line,
      dividerHeight: lw,
      overlayColor: const WidgetStatePropertyAll(clear),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.selected) ? p.onAccent : p.inkSoft),
      trackColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.selected) ? p.accent : p.paper),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.selected) ? clear : p.lineStrong),
      trackOutlineWidth: WidgetStatePropertyAll(lw),
      overlayColor: flat,
    ),
    checkboxTheme: CheckboxThemeData(
      shape: shape(AppRadius.tag),
      checkColor: WidgetStatePropertyAll(p.onAccent),
      fillColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.selected) ? p.accent : clear),
      side: WidgetStateBorderSide.resolveWith(
        (s) => BorderSide(color: has(s, WidgetState.selected) ? p.accent : p.lineStrong, width: lw * 1.5),
      ),
      overlayColor: flat,
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => has(s, WidgetState.selected) ? p.accent : p.lineStrong),
      overlayColor: flat,
    ),
    dividerTheme: DividerThemeData(color: p.line, thickness: lw, space: lw),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent, linearTrackColor: p.line),
    menuTheme: MenuThemeData(style: menuStyle),
    dropdownMenuTheme: DropdownMenuThemeData(menuStyle: menuStyle),
    popupMenuTheme: PopupMenuThemeData(
      color: p.raised,
      surfaceTintColor: clear,
      shadowColor: clear,
      elevation: 0,
      shape: shape(AppRadius.button, strong),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: p.inverse, borderRadius: BorderRadius.circular(AppRadius.button)),
      textStyle: text.bodySmall!.copyWith(color: p.onInverse),
    ),
    colorScheme: scheme,
  );
}

/// A per-state text style that is also a complete [TextStyle] ([base]). Chips only resolve the theme's
/// `labelStyle` by state in some cases (a selected chip); a plain `Chip`, an `ActionChip` or an unselected
/// choice chip use it as is. [WidgetStateTextStyle.resolveWith] is an empty style there (no color, size
/// or height: black, clipped labels on dark), so the unresolved use falls back to [base] instead.
class StatefulTextStyle extends TextStyle implements WidgetStateProperty<TextStyle> {
  StatefulTextStyle(TextStyle base, this._resolve)
    : super(
        inherit: base.inherit,
        color: base.color,
        fontSize: base.fontSize,
        fontWeight: base.fontWeight,
        fontStyle: base.fontStyle,
        letterSpacing: base.letterSpacing,
        wordSpacing: base.wordSpacing,
        height: base.height,
        leadingDistribution: base.leadingDistribution,
        fontFamily: base.fontFamily,
        fontFamilyFallback: base.fontFamilyFallback,
        fontFeatures: base.fontFeatures,
        decoration: base.decoration,
      );

  final TextStyle Function(Set<WidgetState> states) _resolve;

  @override
  TextStyle resolve(Set<WidgetState> states) => _resolve(states);
}
