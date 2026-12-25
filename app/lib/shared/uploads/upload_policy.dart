import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';

/// `files.purpose` (SDD §13.2): who may upload, which types, how big. Mirrors the backend's
/// `PURPOSES` table so the app refuses a file before it spends the upload.
enum UploadPurpose {
  itemMedia('item_media'),
  optionMedia('option_media'),
  answerImage('answer_image'),
  explanation('explanation'),
  announcement('announcement'),
  assignmentBrief('assignment_brief'),
  assignmentSubmission('assignment_submission'),

  /// Pictures of a personal question set: the person's own, in no course (SDD §22.95).
  setMedia('set_media');

  const UploadPurpose(this.wire);
  final String wire;

  bool get imagesOnly => this == itemMedia || this == optionMedia || this == answerImage || this == setMedia;
  bool get imagesOrPdf => this == explanation || this == announcement;

  /// Any type, never sniffed, always downloaded as an attachment.
  bool get anyType => this == assignmentBrief || this == assignmentSubmission;
}

const pdfType = 'application/pdf';
const octetStream = 'application/octet-stream';
const _mb = 1024 * 1024;

/// Policy values (SDD §12.5, D-15). Image types and the image / homework limits come from `GET /config`;
/// the PDF limit is not published there, so it is the backend default.
class UploadPolicy {
  const UploadPolicy({
    this.imageTypes = const ['image/jpeg', 'image/png', 'image/webp', 'image/heic'],
    this.imageMaxBytes = 10 * _mb,
    this.docMaxBytes = 20 * _mb,
    this.homeworkMaxBytes = 95 * _mb,
  });

  factory UploadPolicy.of(AppConfig c) =>
      UploadPolicy(imageTypes: c.imageTypes, imageMaxBytes: c.imageMaxBytes, homeworkMaxBytes: c.homeworkMaxBytes);

  final List<String> imageTypes;
  final int imageMaxBytes;
  final int docMaxBytes;
  final int homeworkMaxBytes;

  /// null = any type.
  List<String>? typesFor(UploadPurpose p) => p.anyType ? null : [...imageTypes, if (p.imagesOrPdf) pdfType];

  int maxBytesFor(UploadPurpose p, String contentType) {
    if (p.anyType) return homeworkMaxBytes;
    return contentType == pdfType ? docMaxBytes : imageMaxBytes;
  }
}

final uploadPolicyProvider = Provider<UploadPolicy>((ref) => UploadPolicy.of(ref.watch(appConfigProvider)));

/// Bytes [sniff] needs (the backend reads the same 16).
const sniffBytes = 16;

const _heicBrands = {'heic', 'heix', 'hevc', 'hevx', 'heim', 'heis', 'mif1', 'msf1'};

/// Magic-byte type (same rules as the backend's `lib/media.ts`), or null when unknown.
String? sniff(Uint8List head) {
  bool at(int from, List<int> v) =>
      head.length >= from + v.length && [for (var i = 0; i < v.length; i++) head[from + i] == v[i]].every((b) => b);
  String ascii(int from, int len) => head.length < from + len ? '' : String.fromCharCodes(head.sublist(from, from + len));
  if (at(0, const [0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (at(0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) return 'image/png';
  if (ascii(0, 4) == 'RIFF' && ascii(8, 4) == 'WEBP') return 'image/webp';
  if (ascii(4, 4) == 'ftyp' && _heicBrands.contains(ascii(8, 4))) return 'image/heic';
  if (ascii(0, 5) == '%PDF-') return pdfType;
  return null;
}

const _byExtension = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heic',
  'gif': 'image/gif',
  'bmp': 'image/bmp',
  'tif': 'image/tiff',
  'tiff': 'image/tiff',
  'pdf': pdfType,
  'txt': 'text/plain',
  'csv': 'text/csv',
  'md': 'text/markdown',
  'zip': 'application/zip',
  'rar': 'application/vnd.rar',
  '7z': 'application/x-7z-compressed',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'odt': 'application/vnd.oasis.opendocument.text',
  'mp3': 'audio/mpeg',
  'wav': 'audio/wav',
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
};

/// Content type from the file name (assignment files are not sniffed); unknown → octet-stream.
String contentTypeFromName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return octetStream;
  return _byExtension[name.substring(dot + 1).toLowerCase()] ?? octetStream;
}

/// `12.3 MB`, `850 KB`, `120 B`.
String formatBytes(int n) {
  if (n >= _mb) {
    final v = n / _mb;
    return '${v >= 100 || v == v.roundToDouble() ? v.round() : v.toStringAsFixed(1)} MB';
  }
  if (n >= 1024) return '${(n / 1024).round()} KB';
  return '$n B';
}
