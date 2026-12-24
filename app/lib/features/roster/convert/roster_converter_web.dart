import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../../core/errors/app_error.dart';
import 'roster_converter.dart';

RosterConverter? createRosterConverter() => _convert;

/// Built from api/src/services/roster/convert by scripts/build-site.sh.
extension type _Converter(JSObject _) implements JSObject {
  external String convert(JSUint8Array file);
}

const _global = 'UniCouRoster';
Future<void>? _loading;

Future<String> _convert(Uint8List file) async {
  if (globalContext[_global] == null) {
    try {
      await (_loading ??= _load());
    } finally {
      _loading = null;
    }
  }
  return _Converter(globalContext[_global]! as JSObject).convert(file.toJS);
}

Future<void> _load() {
  final c = Completer<void>();
  final script = web.HTMLScriptElement()
    ..src = '/roster/convert.js'
    ..async = true;
  // A missing file is answered with the App's own page, which "loads" and defines nothing.
  script.onload = ((web.Event _) => globalContext[_global] == null ? c.completeError(const AppError.network()) : c.complete()).toJS;
  script.onerror = ((web.Event _) => c.completeError(const AppError.network())).toJS;
  web.document.head!.append(script);
  return c.future.whenComplete(() => script.remove());
}
