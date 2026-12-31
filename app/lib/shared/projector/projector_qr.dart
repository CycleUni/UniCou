import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/routing/routes.dart';
import '../ui/ui.dart';

/// How long past its rotation the server still takes a check-in code (POLICY.ATT_CODE_GRACE_MS, SDD §10.11); the
/// code endpoint also sends it as `grace_ms`.
const attCodeGraceMs = 5000;

/// `<site>/courses/join?code=<code>`: the join page with the code on the screen filled in. Built with the app's own
/// route ([Routes.joinCourse]) against [site] (the page's `<base href>` on the web, so route mode's `/app/` prefix
/// survives), like the profile share links.
Uri joinCourseLink(Uri site, {String? code}) => _inside(site, code == null ? Routes.joinCourse : '${Routes.joinCourse}?code=$code');

/// `<site>/courses/<course>/attendance/check-in?sheet=<attendance>`: the student's check-in screen for this sheet
/// ([Routes.checkIn], the same link Home's one-tap entry uses). With [code], the rotating code the wall shows right
/// now, and [expiresAt] (server ms), after which the server no longer takes it — so a photo of the QR is worth
/// exactly as much, and as briefly, as a photo of the digits (SDD §22.51.2).
Uri checkInLink(Uri site, String courseId, String attendanceId, {String? code, int? expiresAt}) {
  final route = Routes.checkIn(courseId, sheet: attendanceId);
  return _inside(site, code == null || expiresAt == null ? route : '$route&code=$code&exp=$expiresAt');
}

/// `<site>/guest?code=<code>`: the page answering without an account, with the code filled in ([Routes.guest]).
Uri guestLink(Uri site, {String? code}) => _inside(site, code == null ? Routes.guest : '${Routes.guest}?code=$code');

/// `<site>/shared-questions?key=<token>`: a shared question set (SDD §22.82).
Uri sharedSetLink(Uri site, String token) => _inside(site, Routes.sharedQuestionSet(token));

Uri _inside(Uri site, String route) {
  final base = site.path.endsWith('/') ? site : site.replace(path: '${site.path}/');
  return base.resolve(route.startsWith('/') ? route.substring(1) : route);
}

/// Pure: the side of the QR square for a [box] of room. Beside the content ([wide]) it is as tall as the box
/// leaves after [captionHeight] and at most a third of the width; stacked under it, at most 45 % of the height
/// (after the caption) and 70 % of the width. Never under 96, never over 420.
double projectorQrSize(Size box, {required bool wide, double captionHeight = 0}) {
  final raw = wide ? math.min(box.height - captionHeight, box.width * 0.32) : math.min(box.height * 0.45 - captionHeight, box.width * 0.7);
  return raw.clamp(96.0, 420.0);
}

/// A QR code for the classroom wall: black modules on a white square whatever the theme (a dark projector theme
/// would invert it and many readers fail on that), a quiet zone of 12 % of the side on every edge (over the 4
/// modules the standard asks for at the sizes used here) and medium error correction. Read aloud as [label].
class ProjectorQr extends StatelessWidget {
  /// One QR per page: it keeps the `projector-qr` key.
  const ProjectorQr({required this.data, required this.label, required this.size}) : super(key: const ValueKey('projector-qr'));

  final String data;
  final String label;
  final double size;

  static const ink = Color(0xFF000000);
  static const paper = Color(0xFFFFFFFF);

  /// Quiet zone on each edge for a square of [size].
  static double quietZone(double size) => size * 0.12;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      image: true,
      excludeSemantics: true,
      // Align with factors of 1 lets the square be exactly [size] even inside tight constraints.
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        child: SizedBox.square(
          dimension: size,
          child: QrImageView(
            data: data,
            size: size,
            padding: EdgeInsets.all(quietZone(size)),
            backgroundColor: paper,
            errorCorrectionLevel: QrErrorCorrectLevel.M,
            eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: ink),
            dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: ink),
            semanticsLabel: label,
          ),
        ),
      ),
    );
  }
}

/// A code page's body: [main] (the code and what goes with it) and, when [qrData] is given, a QR with its
/// [caption] beside it on a wide screen (16:9, 4:3) or under it on an upright one. The QR is sized from the room
/// that is left, so neither shape needs scrolling.
class ProjectorCodeLayout extends StatelessWidget {
  const ProjectorCodeLayout({super.key, required this.main, this.qrData, this.qrLabel = '', this.caption = ''});

  final Widget main;
  final String? qrData;
  final String qrLabel;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final data = qrData;
    if (data == null) return main;
    final theme = Theme.of(context);
    final c = context.appColors;
    final style = theme.textTheme.titleMedium?.copyWith(color: c.muted);
    final lineHeight = (style?.fontSize ?? 16) * (style?.height ?? 1.4) * MediaQuery.textScalerOf(context).scale(1);
    final captionHeight = caption.isEmpty ? 0.0 : lineHeight * 3 + 12;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= box.maxHeight * 1.25;
        final side = projectorQrSize(box.biggest, wide: wide, captionHeight: captionHeight);
        final qr = SizedBox(
          width: side,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ProjectorQr(data: data, label: qrLabel, size: side),
              if (caption.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  caption,
                  key: const ValueKey('projector-qr-caption'),
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ],
            ],
          ),
        );
        return wide
            ? Row(
                children: [
                  Expanded(child: main),
                  const SizedBox(width: 32),
                  Center(child: qr),
                ],
              )
            : Column(
                children: [
                  Expanded(child: main),
                  const SizedBox(height: 16),
                  qr,
                ],
              );
      },
    );
  }
}
