import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Theme extension holding the whole "Handout" palette ([palette]: paper, card, ink, lines, accent, brick)
/// plus the semantic colours: success / warning (late) / caution (suspicious, GPS anomaly) / danger / info.
///
/// Each semantic colour is a triple: `color`, the soft ground (`*Container`, also `*Soft`) and the text on
/// that ground (`on*Container`, also `on*Soft`). Rules:
///  * `on*Container` on `*Container`: >= 4.5:1 (use it for text).
///  * `color` on its soft ground and on paper: >= 3:1 only, so use it for icons, borders, bars and
///    large marks; do not rely on it for small body text (warning and caution in light mode are below 4.5).
///  * `caution` is a more orange brick sibling (#B4541A vs the UI brick #A34A2A); always pair it with a
///    text label so the two are never told apart by colour alone.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.palette,
    required this.success,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.caution,
    required this.cautionContainer,
    required this.onCautionContainer,
    required this.danger,
    required this.dangerContainer,
    required this.onDangerContainer,
    required this.info,
    required this.infoContainer,
    required this.onInfoContainer,
  });

  final AppPalette palette;
  final Color success, successContainer, onSuccessContainer;
  final Color warning, warningContainer, onWarningContainer;
  final Color caution, cautionContainer, onCautionContainer;
  final Color danger, dangerContainer, onDangerContainer;
  final Color info, infoContainer, onInfoContainer;

  // Palette shortcuts.
  Color get paper => palette.paper;
  Color get card => palette.card;
  Color get raised => palette.raised;
  Color get ink => palette.ink;
  Color get inkSoft => palette.inkSoft;
  Color get muted => palette.muted;
  Color get line => palette.line;
  Color get lineStrong => palette.lineStrong;
  Color get rule => palette.rule;
  Color get accent => palette.accent;
  Color get accentInk => palette.accentInk;
  Color get accentSoft => palette.accentSoft;
  Color get onAccent => palette.onAccent;
  Color get brick => palette.brick;
  Color get brickSoft => palette.brickSoft;
  Color get onBrickSoft => palette.onBrickSoft;
  Color get you => palette.you;

  // "Soft" naming of the container triples.
  Color get cautionSoft => cautionContainer;
  Color get onCautionSoft => onCautionContainer;
  Color get dangerSoft => dangerContainer;
  Color get onDangerSoft => onDangerContainer;

  static const light = AppColors(
    palette: AppTokens.light,
    success: Color(0xFF2E7D57),
    successContainer: Color(0xFFEBF5F0),
    onSuccessContainer: Color(0xFF1F5C3F),
    warning: Color(0xFF8C6B3F),
    warningContainer: Color(0xFFF5EEDF),
    onWarningContainer: Color(0xFF6B4F26),
    caution: Color(0xFFB4541A),
    cautionContainer: Color(0xFFFBEADB),
    onCautionContainer: Color(0xFF7A3A10),
    danger: Color(0xFFB3261E),
    dangerContainer: Color(0xFFFBEAE8),
    onDangerContainer: Color(0xFF8C1C16),
    info: Color(0xFF3F5F8F),
    infoContainer: Color(0xFFE8EEF6),
    onInfoContainer: Color(0xFF2F4A73),
  );

  static const dark = AppColors(
    palette: AppTokens.dark,
    success: Color(0xFF5FB08C),
    successContainer: Color(0xFF1E2D26),
    onSuccessContainer: Color(0xFF8FD0B2),
    warning: Color(0xFFC49A6C),
    warningContainer: Color(0xFF2B2419),
    onWarningContainer: Color(0xFFDDBB93),
    caution: Color(0xFFE0904F),
    cautionContainer: Color(0xFF2E2013),
    onCautionContainer: Color(0xFFF0B07E),
    danger: Color(0xFFE8776F),
    dangerContainer: Color(0xFF2E1C1A),
    onDangerContainer: Color(0xFFF2A29C),
    info: Color(0xFF93B0DC),
    infoContainer: Color(0xFF1E2633),
    onInfoContainer: Color(0xFFB8CDEB),
  );

  // Class time: light values that sit with the white on blue; the soft grounds are steps of the blue itself.
  static const classTime = AppColors(
    palette: AppTokens.classTime,
    success: Color(0xFFA9DDBE),
    successContainer: Color(0xFF1F4A66),
    onSuccessContainer: Color(0xFFC4EBD3),
    warning: Color(0xFFFFD59A),
    warningContainer: Color(0xFF33497A),
    onWarningContainer: Color(0xFFFFE3BC),
    caution: Color(0xFFFFC9A3),
    cautionContainer: Color(0xFF33497A),
    onCautionContainer: Color(0xFFFFDCC4),
    danger: Color(0xFFFFB3A8),
    dangerContainer: Color(0xFF3B4171),
    onDangerContainer: Color(0xFFFFCFC8),
    info: Color(0xFFBCCAE2),
    infoContainer: Color(0xFF2A4A7D),
    onInfoContainer: Color(0xFFDCE5F3),
  );

  // Projector: high-lit accents; text and colour are the same lit value.
  static const projector = AppColors(
    palette: AppTokens.projector,
    success: Color(0xFFA6E3BD),
    successContainer: Color(0xFF12322F),
    onSuccessContainer: Color(0xFFA6E3BD),
    warning: Color(0xFFF2CF86),
    warningContainer: Color(0xFF2B2E2C),
    onWarningContainer: Color(0xFFF2CF86),
    caution: Color(0xFFF6C894),
    cautionContainer: Color(0xFF2F2E2F),
    onCautionContainer: Color(0xFFF6C894),
    danger: Color(0xFFFFA9A0),
    dangerContainer: Color(0xFF38272F),
    onDangerContainer: Color(0xFFFFA9A0),
    info: Color(0xFFA8C8F0),
    infoContainer: Color(0xFF14202F),
    onInfoContainer: Color(0xFFA8C8F0),
  );

  static AppColors forPalette(AppPalette p) => identical(p, AppTokens.projector)
      ? projector
      : identical(p, AppTokens.classTime)
      ? classTime
      : identical(p, AppTokens.dark)
      ? dark
      : light;

  @override
  AppColors copyWith({AppPalette? palette}) => AppColors(
    palette: palette ?? this.palette,
    success: success,
    successContainer: successContainer,
    onSuccessContainer: onSuccessContainer,
    warning: warning,
    warningContainer: warningContainer,
    onWarningContainer: onWarningContainer,
    caution: caution,
    cautionContainer: cautionContainer,
    onCautionContainer: onCautionContainer,
    danger: danger,
    dangerContainer: dangerContainer,
    onDangerContainer: onDangerContainer,
    info: info,
    infoContainer: infoContainer,
    onInfoContainer: onInfoContainer,
  );

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      palette: AppPalette.lerp(palette, other.palette, t),
      success: l(success, other.success),
      successContainer: l(successContainer, other.successContainer),
      onSuccessContainer: l(onSuccessContainer, other.onSuccessContainer),
      warning: l(warning, other.warning),
      warningContainer: l(warningContainer, other.warningContainer),
      onWarningContainer: l(onWarningContainer, other.onWarningContainer),
      caution: l(caution, other.caution),
      cautionContainer: l(cautionContainer, other.cautionContainer),
      onCautionContainer: l(onCautionContainer, other.onCautionContainer),
      danger: l(danger, other.danger),
      dangerContainer: l(dangerContainer, other.dangerContainer),
      onDangerContainer: l(onDangerContainer, other.onDangerContainer),
      info: l(info, other.info),
      infoContainer: l(infoContainer, other.infoContainer),
      onInfoContainer: l(onInfoContainer, other.onInfoContainer),
    );
  }
}

extension AppColorsContext on BuildContext {
  AppColors get appColors => Theme.of(this).extension<AppColors>() ?? AppColors.light;

  /// Width of the structural line: 1 normally, 2 in projector mode (carried by the divider theme).
  double get ruleWidth => Theme.of(this).dividerTheme.thickness ?? 1;
}
