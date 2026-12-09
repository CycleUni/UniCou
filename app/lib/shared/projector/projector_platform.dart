import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'projector_platform_base.dart';
import 'projector_platform_stub.dart' if (dart.library.js_interop) 'projector_platform_web.dart';

export 'projector_platform_base.dart';

/// The device side of the projector; tests override it with a fake.
final projectorPlatformProvider = Provider<ProjectorPlatform>((ref) => createProjectorPlatform());
