import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class PickedCsv {
  const PickedCsv(this.name, this.text);
  final String name;
  final String text;
}

/// UTF-8 (with or without BOM). Big5 exports from older spreadsheets should be re-saved as UTF-8;
/// malformed bytes become U+FFFD so the preview still shows which rows are broken.
String decodeCsv(Uint8List bytes) {
  final text = utf8.decode(bytes, allowMalformed: true);
  return text.startsWith('﻿') ? text.substring(1) : text;
}

const csvFileExtensions = {'csv', 'txt'};

/// Opens the platform picker for one .csv file; null when cancelled. Overridden in tests.
final csvPickerProvider = Provider<Future<PickedCsv?> Function()>(
  (ref) => () async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: csvFileExtensions.toList());
    if (files.isEmpty) return null;
    final f = files.first;
    return PickedCsv(f.name, decodeCsv(await f.readAsBytes()));
  },
);
