import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'analytics.dart';

/// Talks to `web/analytics.js` (a static file, since the CSP allows no inline scripts), which loads gtag.js and the
/// Clarity tag on first use.
Analytics createAnalytics({required String gaMeasurementId, required String gaGatewayPath, required String clarityProjectId}) {
  final ga = RegExp(r'^G-[A-Z0-9]{4,20}$').hasMatch(gaMeasurementId) ? gaMeasurementId : '';
  final gateway = RegExp(r'^/[a-z0-9]+/$').hasMatch(gaGatewayPath) ? gaGatewayPath : '';
  final clarity = RegExp(r'^[a-z0-9]{4,20}$').hasMatch(clarityProjectId) ? clarityProjectId : '';
  if (ga.isEmpty && clarity.isEmpty) return const NoAnalytics();
  final bridge = globalContext['unicouAnalytics'];
  if (bridge == null) return const NoAnalytics();
  final b = bridge as JSObject;
  b.callMethod('init'.toJS, ga.toJS, clarity.toJS, gateway.toJS);
  return _WebAnalytics(b);
}

class _WebAnalytics implements Analytics {
  _WebAnalytics(this._b);
  final JSObject _b;

  @override
  void pageView(String path) {
    try {
      _b.callMethod('page'.toJS, redactPath(path).toJS);
    } on Object {
      // Analytics never breaks the app.
    }
  }

  @override
  void event(String name, [Map<String, Object?> params = const {}]) {
    try {
      _b.callMethod('event'.toJS, name.toJS, params.jsify());
    } on Object {
      // Analytics never breaks the app.
    }
  }

  @override
  void setUser({required bool signedIn, String? role}) {
    try {
      _b.callMethod('user'.toJS, signedIn.toJS, role?.toJS);
    } on Object {
      // Analytics never breaks the app.
    }
  }

  @override
  void setSensitive({required bool sensitive}) {
    try {
      _b.callMethod('sensitive'.toJS, sensitive.toJS);
    } on Object {
      // Analytics never breaks the app.
    }
  }
}
