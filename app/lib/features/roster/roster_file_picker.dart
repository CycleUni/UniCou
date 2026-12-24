import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A roster file as it is on disk; its content, not its name, decides how it is read (SDD §22.87).
class PickedRoster {
  const PickedRoster(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

const rosterFileExtensions = {'xlsx', 'xls', 'csv', 'txt', 'doc', 'rtf', 'xml'};

/// Opens the platform picker for one roster file; null when cancelled. Overridden in tests.
final rosterFilePickerProvider = Provider<Future<PickedRoster?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: rosterFileExtensions.toList());
    if (files.isEmpty) return null;
    final f = files.first;
    return PickedRoster(f.name, await f.readAsBytes());
  },
);
