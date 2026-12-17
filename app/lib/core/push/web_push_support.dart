// What the browser side of web push needs, behind one conditional import (dart:js_interop does not exist on the
// phone builds): feature checks, the notification permission, and loading the self-hosted Firebase SDK.
export 'web_push_support_stub.dart' if (dart.library.js_interop) 'web_push_support_web.dart';
