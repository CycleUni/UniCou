import 'package:flutter_web_plugins/flutter_web_plugins.dart';

/// The web implementation of google_sign_in that does nothing: UniCou's web build never calls the plugin (see this
/// package's pubspec). `GoogleSignIn.instance` is therefore unusable on the web.
class GoogleSignInWebOff {
  static void registerWith(Registrar registrar) {}
}
