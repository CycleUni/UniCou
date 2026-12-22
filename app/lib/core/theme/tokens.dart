import 'package:material_ui/material_ui.dart';

/// Design tokens ("Handout" direction): warm paper, ink-coloured text, structure drawn with 1px lines
/// instead of shadows. No gradients and no pills, with two deliberate exceptions in the owner's
/// preferred object language: the phone bottom navigation is a floating capsule, and list objects
/// (course cards, home rows) are rounded cards — both on the raised surface with a hairline border
/// and a soft shadow (see UNavBar and UObjectCard).
/// One blue-ink accent; brick red is reserved for
/// "what is happening now" (in progress, countdown) and the stamp.
///
/// Sister product: UniBooks (client/src/styles.css) shares the paper / ink / line vocabulary.
class AppRadius {
  const AppRadius._();

  static const card = 8.0;
  static const object = 16.0; // rounded list objects: course cards, home rows (UObjectCard)
  static const dialog = 12.0; // dialogs, sheets, floating surfaces
  static const button = 6.0;
  static const input = 6.0; // boxed inputs; the default input is underline-only
  static const chip = 6.0;
  static const tag = 2.0; // square little labels
  static const cover = 6.0; // course cover (4-8)

  /// Compat alias of the previous batch's "color block" radius; now the same as [dialog].
  static const block = dialog;
}

/// Spacing scale (D38). Every padding and gap uses a step on this scale. Values that are not a multiple
/// of 4 do not appear at call sites. Mainstream steps may stay as numeric literals where a token would
/// add noise; off-scale values move to the nearest step.
class AppSpacing {
  const AppSpacing._();

  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// Motion tokens (D39). Interface animation uses one of these durations and [curve]. Functional timing
/// (countdowns, polling, debounce, exam clocks) is not interface motion and keeps its own duration.
class AppMotion {
  const AppMotion._();

  static const fast = Duration(milliseconds: 120);
  static const base = Duration(milliseconds: 180);
  static const slow = Duration(milliseconds: 250);
  static const curve = Curves.easeOutCubic;
}

/// The icon size scale (D42): every [Icon] in the component library takes one of these five steps.
/// Display-size marks (the back chevron, the wordmark) are the documented exceptions.
class AppIconSize {
  const AppIconSize._();

  /// Inline with small text: chip leads, check ticks, table sort arrows.
  static const xs = 16.0;

  /// Inline with label text: button leads, segmented icons, menu ticks.
  static const sm = 18.0;

  /// Field and row icons: prefix icons, menu items, navigation.
  static const md = 20.0;

  /// List-row leading icons and rail navigation.
  static const lg = 22.0;

  /// Standalone icon buttons.
  static const xl = 24.0;
}

/// One palette (light, dark or projector) of paper / ink / line / accent tokens.
@immutable
class AppPalette {
  const AppPalette({
    required this.paper,
    required this.card,
    required this.raised,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.line,
    required this.lineStrong,
    required this.rule,
    required this.accent,
    required this.accentInk,
    required this.accentSoft,
    required this.onAccent,
    required this.brick,
    required this.brickSoft,
    required this.onBrickSoft,
    required this.inverse,
    required this.onInverse,
  });

  /// Page ground.
  final Color paper;

  /// Card face (anything that sits on the page).
  final Color card;

  /// Floating surfaces (dialogs, menus, sheets).
  final Color raised;

  /// Body text and headings.
  final Color ink;

  /// De-emphasized but still body-legible text.
  final Color inkSoft;

  /// Captions / secondary text (>= 4.5:1 on paper and card).
  final Color muted;

  /// Decorative hairline only (between rows). Never the only cue of an interactive boundary.
  final Color line;

  /// Interactive boundary: inputs, buttons, tappable cards, nav bar edge (>= 3:1).
  final Color lineStrong;

  /// Faint ruled lines (e.g. a progress track); fainter than [line] where line is heavy.
  final Color rule;

  /// Blue ink: primary action, links, selection.
  final Color accent;

  /// Hover / pressed state of [accent].
  final Color accentInk;
  final Color accentSoft;
  final Color onAccent;

  /// Brick red: in progress, deadline / countdown, the stamp. Nothing else.
  final Color brick;
  final Color brickSoft;
  final Color onBrickSoft;

  /// Snack bar ground.
  final Color inverse;
  final Color onInverse;

  static AppPalette lerp(AppPalette a, AppPalette b, double t) {
    Color l(Color x, Color y) => Color.lerp(x, y, t)!;
    return AppPalette(
      paper: l(a.paper, b.paper),
      card: l(a.card, b.card),
      raised: l(a.raised, b.raised),
      ink: l(a.ink, b.ink),
      inkSoft: l(a.inkSoft, b.inkSoft),
      muted: l(a.muted, b.muted),
      line: l(a.line, b.line),
      lineStrong: l(a.lineStrong, b.lineStrong),
      rule: l(a.rule, b.rule),
      accent: l(a.accent, b.accent),
      accentInk: l(a.accentInk, b.accentInk),
      accentSoft: l(a.accentSoft, b.accentSoft),
      onAccent: l(a.onAccent, b.onAccent),
      brick: l(a.brick, b.brick),
      brickSoft: l(a.brickSoft, b.brickSoft),
      onBrickSoft: l(a.onBrickSoft, b.onBrickSoft),
      inverse: l(a.inverse, b.inverse),
      onInverse: l(a.onInverse, b.onInverse),
    );
  }
}

class AppTokens {
  const AppTokens._();

  static const light = AppPalette(
    paper: Color(0xFFF7F5F0),
    card: Color(0xFFFFFFFF),
    raised: Color(0xFFFFFFFF),
    ink: Color(0xFF1F2933),
    inkSoft: Color(0xFF4A555F),
    // >= 4.5:1 on accentSoft and brickSoft too: captions inside a selected row or an in-progress card.
    muted: Color(0xFF5C6770),
    line: Color(0xFFD9D4CB),
    lineStrong: Color(0xFF948A76),
    rule: Color(0xFFD9D4CB),
    accent: Color(0xFF264A7A),
    accentInk: Color(0xFF1B3659),
    accentSoft: Color(0xFFE6ECF4),
    onAccent: Color(0xFFFFFFFF),
    brick: Color(0xFFA34A2A),
    brickSoft: Color(0xFFFBEFE4),
    onBrickSoft: Color(0xFF7E3519),
    inverse: Color(0xFF1F2933),
    onInverse: Color(0xFFF7F5F0),
  );

  static const dark = AppPalette(
    paper: Color(0xFF181716),
    card: Color(0xFF262421),
    raised: Color(0xFF292723),
    ink: Color(0xFFEDE8DE),
    inkSoft: Color(0xFFC4BDB0),
    muted: Color(0xFF9B9488),
    line: Color(0xFF3B382E),
    // Spec was #706A5A (2.9:1 on the card face); lifted a step so interactive edges clear 3:1.
    lineStrong: Color(0xFF787262),
    rule: Color(0xFF3B382E),
    accent: Color(0xFF8FB0E8),
    accentInk: Color(0xFFB5CBF0),
    accentSoft: Color(0xFF1D2735),
    onAccent: Color(0xFF181716),
    brick: Color(0xFFC97A54),
    brickSoft: Color(0xFF2E211A),
    onBrickSoft: Color(0xFFE8B79C),
    inverse: Color(0xFF262421),
    onInverse: Color(0xFFEDE8DE),
  );

  /// Projector: pure black / white, 2px white lines, high-lit accents.
  static const projector = AppPalette(
    paper: Color(0xFF000000),
    card: Color(0xFF000000),
    raised: Color(0xFF000000),
    ink: Color(0xFFFFFFFF),
    inkSoft: Color(0xFFE6E6E6),
    muted: Color(0xFFCCCCCC),
    line: Color(0xFFFFFFFF),
    lineStrong: Color(0xFFFFFFFF),
    rule: Color(0xFF3A3A3A),
    accent: Color(0xFF8DB8FF),
    accentInk: Color(0xFFB5D0FF),
    accentSoft: Color(0xFF16233F),
    onAccent: Color(0xFF000000),
    brick: Color(0xFFFF9A6B),
    brickSoft: Color(0xFF2E1A10),
    onBrickSoft: Color(0xFFFFB391),
    inverse: Color(0xFFFFFFFF),
    onInverse: Color(0xFF000000),
  );
}

/// A "book-spine pigment" course color (low chroma). `spine` is for light surfaces (>= 3:1 against white
/// and paper: it is only ever a color strip or small accent); text on a spine ground takes [CourseHue.onSpineOf].
/// `spineDark` is the lifted variant for dark surfaces; `tint*` are the barely-there backgrounds.
@immutable
class CourseHue {
  const CourseHue({required this.spine, required this.spineDark, required this.tint, required this.tintDark});

  final Color spine;
  final Color spineDark;
  final Color tint;
  final Color tintDark;

  Color spineOf(Brightness b) => b == Brightness.dark ? spineDark : spine;

  /// Text on a [spineOf] ground, for the tiny badges that sit on the pigment. White holds 4.5:1 on most
  /// pigments, but not on the lighter ocher and brick orange (3.8:1 and 4.1:1), so those take a near-black
  /// ink instead (5.0:1 and 4.7:1). The lifted dark pigments all take the dark paper ink.
  Color onSpineOf(Brightness b) {
    if (b == Brightness.dark) return AppTokens.dark.paper;
    return spine.computeLuminance() > 0.19 ? const Color(0xFF140E04) : Colors.white;
  }

  Color tintOf(Brightness b) => b == Brightness.dark ? tintDark : tint;

  /// Compat alias of the previous batch's `solid` (now [spine]); next batch migrates call sites.
  Color get solid => spine;

  /// Compat alias of the previous batch's `solidDark` (now [spineDark]).
  Color get solidDark => spineDark;
}

/// Ten pigments: ink green, crimson, indigo, ocher, tea brown, slate teal, lotus purple, olive, brick orange,
/// graphite. Brick orange sits well away from the UI [AppPalette.brick] (more orange, lighter).
const courseHues = <CourseHue>[
  CourseHue(spine: Color(0xFF2F6B4F), spineDark: Color(0xFF598972), tint: Color(0xFFECF2EF), tintDark: Color(0xFF2F3630)), // ink green
  CourseHue(spine: Color(0xFF9B3B3B), spineDark: Color(0xFFB36A6A), tint: Color(0xFFF6EDED), tintDark: Color(0xFF3F312E)), // crimson
  CourseHue(spine: Color(0xFF3C5A8C), spineDark: Color(0xFF6B82A8), tint: Color(0xFFEDF0F5), tintDark: Color(0xFF323539)), // indigo
  CourseHue(spine: Color(0xFFA87A2A), spineDark: Color(0xFFAF853B), tint: Color(0xFFF7F3EC), tintDark: Color(0xFF3D3323)), // ocher
  CourseHue(spine: Color(0xFF7A5236), spineDark: Color(0xFF977862), tint: Color(0xFFF3EFED), tintDark: Color(0xFF3A332D)), // tea brown
  CourseHue(spine: Color(0xFF4A7A80), spineDark: Color(0xFF5C878D), tint: Color(0xFFEFF3F4), tintDark: Color(0xFF303634)), // slate teal
  CourseHue(spine: Color(0xFF7A5A7E), spineDark: Color(0xFF927895), tint: Color(0xFFF3F0F3), tintDark: Color(0xFF393336)), // lotus purple
  CourseHue(spine: Color(0xFF6B7A2E), spineDark: Color(0xFF77853F), tint: Color(0xFFF2F3EC), tintDark: Color(0xFF353526)), // olive
  CourseHue(spine: Color(0xFFB66A2E), spineDark: Color(0xFFB76D32), tint: Color(0xFFF8F2EC), tintDark: Color(0xFF403124)), // brick orange
  CourseHue(spine: Color(0xFF4A5560), spineDark: Color(0xFF798189), tint: Color(0xFFEFF0F1), tintDark: Color(0xFF353534)), // graphite
];
