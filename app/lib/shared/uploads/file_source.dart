import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/platform/capabilities.dart';
import '../../features/exam/monitor_signals.dart';

/// A file the user picked. [file] can be re-read (`openRead`) for every attempt, so a failed upload is
/// retried without picking again.
class PickedFile {
  const PickedFile({required this.file, required this.name, required this.size});

  final XFile file;
  final String name;
  final int size;

  static Future<PickedFile> of(XFile f, {String? name}) async =>
      PickedFile(file: f, name: name ?? (f.name.isEmpty ? 'file' : f.name), size: await f.length());
}

/// Where to pick from: any file (documents) or the photo library / camera for images.
enum PickSource { file, gallery, camera }

/// Opens the platform picker; null when cancelled. Overridden in tests.
typedef FilePickFn = Future<PickedFile?> Function(PickSource source, {bool imagesOnly});

/// JPEG quality for photos. Passing a quality makes `image_picker` re-encode on iOS / Android, which
/// turns HEIC into JPEG (SDD §13.2, A-14); the web picker only yields what the browser has (jpg / png).
const imageQuality = 90;

Future<PickedFile?> _pick(PickSource source, {bool imagesOnly = false}) async {
  switch (source) {
    case PickSource.gallery:
    case PickSource.camera:
      final x = await ImagePicker().pickImage(
        source: source == PickSource.camera ? ImageSource.camera : ImageSource.gallery,
        imageQuality: imageQuality,
        requestFullMetadata: false,
      );
      return x == null ? null : PickedFile.of(x);
    case PickSource.file:
      final f = await FilePicker.pickFile(type: imagesOnly ? FileType.image : FileType.any);
      return f == null ? null : _picked(f);
  }
}

Future<PickedFile> _picked(PlatformFile f) async =>
    PickedFile(file: f.xFile, name: f.name, size: (await f.length()) ?? await f.xFile.length());

/// Several files in one go (homework); empty when cancelled. Overridden in tests.
final filesPickerFnProvider = Provider<Future<List<PickedFile>> Function()>(
  (ref) =>
      () => whileOwnPicker(() async => [for (final f in await FilePicker.pickFiles()) await _picked(f)]),
);

/// UniCou's own picker: the exam monitor does not take it for leaving the paper (SDD §22.68, capped at two minutes).
final filePickerFnProvider = Provider<FilePickFn>(
  (ref) =>
      (source, {imagesOnly = false}) => whileOwnPicker(() => _pick(source, imagesOnly: imagesOnly)),
);

/// Camera only where there is one (not on web or desktop).
bool get cameraAvailable => PlatformCapabilities.current().cameraScan;
