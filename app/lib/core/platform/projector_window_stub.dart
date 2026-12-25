import 'projector_window_base.dart';

ProjectorWindow createProjectorWindow() => const _NoProjectorWindow();

/// The native Apps have one window (SDD §22.83).
class _NoProjectorWindow implements ProjectorWindow {
  const _NoProjectorWindow();

  @override
  bool get isOwn => false;

  @override
  bool get isOpen => false;

  @override
  bool open(String location) => false;

  @override
  void close() {}
}
