import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/env.dart';
import 'roster_converter_stub.dart' if (dart.library.js_interop) 'roster_converter_web.dart';

/// Reads a roster file in the browser and returns JSON: `{source, rows}`, or `{error: <validation key>}`.
typedef RosterConverter = Future<String> Function(Uint8List file);

/// The web App converts every file itself, so only student numbers, names, groups and account cells are sent. Null where
/// the script cannot run (the native apps send the file and the API runs the same code) and in the demo, which may load
/// nothing from outside its folder (SDD §22.79).
final rosterConverterProvider = Provider<RosterConverter?>((ref) => Env.demo ? null : createRosterConverter());
