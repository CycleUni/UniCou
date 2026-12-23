import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'scan_camera.dart';

/// The camera of the check-in screen and of Home's scan page: on for as long as this widget is on screen, let go when it leaves.
class ScanPanel extends StatefulWidget {
  const ScanPanel({
    super.key,
    required this.open,
    required this.onCode,
    required this.onStarted,
    required this.onProblem,
    this.onClose,
    this.height,
    this.hint,
    this.openingHint,
  });

  final ScanCamera Function() open;
  final ValueChanged<String> onCode;
  final VoidCallback onStarted;
  final ValueChanged<CameraProblem> onProblem;

  /// Null: no button; the page has its own way out.
  final VoidCallback? onClose;

  /// Null: small enough that the code cells stay close by, also on a phone held sideways.
  final double? height;

  /// The lines under the picture; null: the check-in screen's.
  final String? hint;
  final String? openingHint;

  @override
  State<ScanPanel> createState() => _ScanPanelState();
}

class _ScanPanelState extends State<ScanPanel> {
  /// Null while the app is in the background.
  ScanCamera? _camera;
  StreamSubscription<String>? _codes;
  late final AppLifecycleListener _lifecycle;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    // Done here and not by a rebuild: a hidden app draws no frames, and the camera would stay on. `inactive` keeps it
    // (a blurred window, or the very dialog that asks for permission).
    _lifecycle = AppLifecycleListener(onHide: _release, onShow: () => setState(_open));
    _open();
  }

  void _open() {
    if (_camera != null) return;
    final camera = _camera = widget.open();
    // One unreadable frame is no reason to stop; the next one may do.
    _codes = camera.codes.listen((v) => mounted ? widget.onCode(v) : null, onError: (Object _) {});
    // The picture must be in the tree before the camera starts.
    WidgetsBinding.instance.addPostFrameCallback((_) => _start(camera));
  }

  Future<void> _start(ScanCamera camera) async {
    if (!mounted || camera != _camera) return;
    final problem = await camera.start();
    if (!mounted || camera != _camera) return;
    if (problem != null) return widget.onProblem(problem);
    setState(() => _running = true);
    widget.onStarted();
  }

  void _release() {
    unawaited(_codes?.cancel());
    unawaited(_camera?.dispose());
    _codes = null;
    _camera = null;
    _running = false;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final height = widget.height ?? (MediaQuery.sizeOf(context).height * 0.35).clamp(120.0, 280.0);
    final aim = math.min(height - 32, widget.height == null ? 200.0 : 260.0);
    return Column(
      key: const ValueKey('att-camera'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          image: true,
          label: l10n.attCameraLabel,
          child: ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.dialog),
              child: SizedBox(
                height: height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: AppColors.dark.paper),
                    if (_camera != null) KeyedSubtree(key: ObjectKey(_camera), child: _camera!.preview()),
                    Center(
                      child: _running
                          ? Container(
                              width: aim,
                              height: aim,
                              decoration: BoxDecoration(
                                border: Border.all(color: AppColors.light.card, width: 3),
                                borderRadius: BorderRadius.circular(16),
                              ),
                            )
                          : const USpinner(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          liveRegion: true,
          child: Text(
            _running ? widget.hint ?? l10n.attCameraHint : widget.openingHint ?? l10n.attCameraOpening,
            key: const ValueKey('att-camera-status'),
            style: theme.textTheme.bodyMedium?.copyWith(color: c.inkSoft),
          ),
        ),
        if (widget.onClose != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: UButton.quiet(
              key: const ValueKey('att-camera-close'),
              onPressed: widget.onClose,
              icon: AppIcons.x,
              label: Text(l10n.attCameraClose),
            ),
          ),
      ],
    );
  }
}
