import 'dart:js_interop';

@JS('Intl.DateTimeFormat')
external _DateTimeFormat _dateTimeFormat();

extension type _DateTimeFormat(JSObject _) implements JSObject {
  external _ResolvedOptions resolvedOptions();
}

extension type _ResolvedOptions(JSObject _) implements JSObject {
  external String get locale;
}

/// The language of the browser's own menus, as a tag ("zh-TW"): what Intl formats in when no language is given.
String? browserUiLanguage() => _dateTimeFormat().resolvedOptions().locale;
