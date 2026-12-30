import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/layout/selection_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// Opens the camera and returns the first QR code's text, or null when closed.
typedef FriendScanner = Future<String?> Function(BuildContext context);

/// The camera scanner (tests override it with a fixed value).
final friendScannerProvider = Provider<FriendScanner>((ref) => _openScanner);

/// Scanning is offered on phones only: on the Web a phone's own camera app opens the pass link directly.
final scanAvailableProvider = Provider<bool>(
  (ref) => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android),
);

Future<String?> _openScanner(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return openQrScanner(context, title: l10n.friendsScan, hint: l10n.friendsScanHint);
}

/// The full-screen camera with an aiming square, [title] on top and [hint] under the square; returns the first QR
/// code's text, or null when closed. Shared by the friend pass and the attendance code scanners.
Future<String?> openQrScanner(BuildContext context, {required String title, required String hint}) =>
    Navigator.of(context, rootNavigator: true).push<String>(
      PageRouteBuilder(
        pageBuilder: (_, animation, secondaryAnimation) => RouteSelectionGate(
          animation: animation,
          secondaryAnimation: secondaryAnimation,
          child: _ScannerPage(title: title, hint: hint),
        ),
      ),
    );

class _ScannerPage extends StatefulWidget {
  const _ScannerPage({required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  State<_ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<_ScannerPage> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    final value = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
    if (value == null || value.isEmpty) return;
    _done = true;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    return UPage(
      title: Text(widget.title),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => ColoredBox(
              color: c.paper,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.camera, size: 40, color: c.muted),
                      const SizedBox(height: 12),
                      Text(l10n.friendsScanNoCamera, textAlign: TextAlign.center),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // The aiming square.
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: c.accent, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 32,
            child: Text(
              widget.hint,
              textAlign: TextAlign.center,
              // Over the camera picture, whatever the theme: the light paper tone with a shadow.
              style: TextStyle(color: AppColors.light.card, shadows: const [Shadow(blurRadius: 4)]),
            ),
          ),
        ],
      ),
    );
  }
}
