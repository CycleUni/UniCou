import 'dart:typed_data';

/// One page of a PDF as an image the server accepts.
class SlidePageImage {
  const SlidePageImage(this.bytes, this.contentType);
  final Uint8List bytes;

  /// `image/webp`, or `image/jpeg` where the browser cannot write WebP (Safari).
  final String contentType;
}

/// Why a PDF could not be turned into slides.
enum PdfSlidesProblem { unreadable, tooManyPages, pageTooLarge }

class PdfSlidesException implements Exception {
  const PdfSlidesException(this.problem);
  final PdfSlidesProblem problem;

  @override
  String toString() => 'PdfSlidesException(${problem.name})';
}

/// Renders every page of [pdf]; no image is larger than [maxPageBytes], nor all of them together than [maxTotalBytes].
typedef PdfSlidesConverter = Future<List<SlidePageImage>> Function(
  Uint8List pdf, {
  required int maxPages,
  required int maxPageBytes,
  required int maxTotalBytes,
  required void Function(int done, int total) onProgress,
});
