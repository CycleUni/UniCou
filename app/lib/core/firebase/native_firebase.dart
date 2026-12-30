import 'package:firebase_core/firebase_core.dart';

Future<FirebaseApp>? _app;

/// The Firebase app on iOS / Android, set up once for everything that uses it (push, analytics). Its options come from
/// the native config files (`google-services.json`, `GoogleService-Info.plist`); without them it throws, and the next
/// caller tries again.
Future<FirebaseApp> nativeFirebaseApp() => _app ??= () async {
  try {
    return await Firebase.initializeApp();
  } on Object {
    _app = null;
    rethrow;
  }
}();
