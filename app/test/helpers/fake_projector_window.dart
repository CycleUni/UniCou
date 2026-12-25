import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:unicou_app/core/platform/capabilities.dart';
import 'package:unicou_app/core/platform/projector_window.dart';

/// The browser's second window: records what was opened and closed.
class FakeProjectorWindow implements ProjectorWindow {
  FakeProjectorWindow({this.isOwn = false, this.blocked = false});

  @override
  final bool isOwn;

  /// The pop-up blocker is on.
  bool blocked;

  @override
  bool isOpen = false;

  final opened = <String>[];
  int closes = 0;

  @override
  bool open(String location) {
    opened.add(location);
    return isOpen = !blocked;
  }

  @override
  void close() => closes++;
}

/// The App in a browser on [platform], with [window] as its second window.
List<Override> browserWith(ProjectorWindow window, {TargetPlatform platform = TargetPlatform.windows}) => [
  platformCapabilitiesProvider.overrideWithValue(PlatformCapabilities(isWeb: true, platform: platform)),
  projectorWindowProvider.overrideWithValue(window),
];
