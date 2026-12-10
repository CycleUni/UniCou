import 'package:unicou_app/shared/projector/projector_platform.dart';

/// A projector platform that only records what it was asked to do.
class FakePlatform implements ProjectorPlatform {
  FakePlatform({this.fullscreen = true, this.mobile = false});

  final bool fullscreen;
  final bool mobile;
  final calls = <String>[];

  @override
  bool get canFullscreen => fullscreen;

  @override
  bool get isMobile => mobile;

  @override
  Future<void> enter() async => calls.add('enter');

  @override
  Future<void> exit() async => calls.add('exit');

  @override
  Future<void> toggleFullscreen() async => calls.add('toggle');
}
