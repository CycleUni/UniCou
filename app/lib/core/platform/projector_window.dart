import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/providers.dart';
import 'capabilities.dart';
import 'projector_window_base.dart';
import 'projector_window_stub.dart' if (dart.library.js_interop) 'projector_window_web.dart';

export 'projector_window_base.dart';

/// The browser side of the projector window; tests override it with a fake.
final projectorWindowProvider = Provider<ProjectorWindow>((ref) => createProjectorWindow());

/// Whether to offer projecting in a new window: a browser on a computer, where the new window has the session too. With
/// tokens in memory only (`WEB_AUTH_MODE=bearer`, the demo) it would open on the sign-in page.
final projectorWindowAvailableProvider = Provider<bool>((ref) {
  final caps = ref.watch(platformCapabilitiesProvider);
  const computers = {TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux};
  return caps.isWeb && computers.contains(caps.platform) && ref.watch(webAuthModeProvider) == 'cookie';
});
