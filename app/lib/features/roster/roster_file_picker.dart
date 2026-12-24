import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A roster file as it is on disk: the API works out the format and the text encoding (SDD §22.82).
class PickedRoster {
  const PickedRoster(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// Opens the platform picker for one roster file; null when cancelled. Overridden in tests.
/// `xls` is offered because some school systems give that name to a page the API can read.
final rosterFilePickerProvider = Provider<Future<PickedRoster?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['xlsx', 'xls', 'csv', 'txt']);
    if (files.isEmpty) return null;
    final f = files.first;
    return PickedRoster(f.name, await f.readAsBytes());
  },
);
