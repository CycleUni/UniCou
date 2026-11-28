import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Saves bytes the user downloaded: a browser download on Web, a save dialog on native (T-ATT-07).
typedef FileSaver = Future<void> Function(String fileName, Uint8List bytes, String mimeType);

final fileSaverProvider = Provider<FileSaver>(
  (ref) => (name, bytes, mime) async {
    await FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime);
  },
);
