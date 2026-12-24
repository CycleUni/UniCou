import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'convert/roster_converter.dart';

/// A roster file as it is on disk.
class PickedRoster {
  const PickedRoster(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

/// What can be picked or dropped here. School files need the converter, which only runs in a browser (SDD §22.87).
final rosterFileExtensionsProvider = Provider<Set<String>>(
  (ref) => ref.watch(rosterConverterProvider) == null ? const {'csv', 'txt'} : const {'xlsx', 'xls', 'csv', 'txt', 'doc', 'rtf', 'xml'},
);

/// Opens the platform picker for one roster file; null when cancelled. Overridden in tests.
final rosterFilePickerProvider = Provider<Future<PickedRoster?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ref.read(rosterFileExtensionsProvider).toList());
    if (files.isEmpty) return null;
    final f = files.first;
    return PickedRoster(f.name, await f.readAsBytes());
  },
);
