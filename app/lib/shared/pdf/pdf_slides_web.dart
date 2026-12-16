import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'pdf_slides_base.dart';

PdfSlidesConverter? createPdfSlidesConverter() => _convert;

/// web/slides_pdf.mjs, which loads pdf.js (served from /pdfjs/, see scripts/build-site.sh) the first time it is used.
extension type _Module(JSObject _) implements JSObject {
  external JSPromise<_Document> openPdf(JSUint8Array data);
}

extension type _Document(JSObject _) implements JSObject {
  external int get pageCount;
  external JSPromise<_Page?> renderPage(int page, int maxBytes);
  external JSPromise<JSAny?> close();
}

extension type _Page(JSObject _) implements JSObject {
  external JSUint8Array get bytes;
  external String get type;
}

Future<List<SlidePageImage>> _convert(
  Uint8List pdf, {
  required int maxPages,
  required int maxPageBytes,
  required int maxTotalBytes,
  required void Function(int done, int total) onProgress,
}) async {
  final _Document doc;
  try {
    final module = _Module(await importModule(Uri.base.resolve('/slides_pdf.mjs').toString().toJS).toDart);
    // A copy: pdf.js transfers the buffer to its worker.
    doc = await module.openPdf(pdf.sublist(0).toJS).toDart;
  } on Object {
    throw const PdfSlidesException(PdfSlidesProblem.unreadable);
  }
  try {
    final total = doc.pageCount;
    if (total > maxPages) throw const PdfSlidesException(PdfSlidesProblem.tooManyPages);
    final perPage = math.min(maxPageBytes, maxTotalBytes ~/ math.max(1, total));
    final out = <SlidePageImage>[];
    for (var i = 1; i <= total; i++) {
      onProgress(i - 1, total);
      final _Page? page;
      try {
        page = await doc.renderPage(i, perPage).toDart;
      } on Object {
        throw const PdfSlidesException(PdfSlidesProblem.unreadable);
      }
      if (page == null) throw const PdfSlidesException(PdfSlidesProblem.pageTooLarge);
      out.add(SlidePageImage(page.bytes.toDart, page.type));
    }
    onProgress(total, total);
    return out;
  } finally {
    await doc.close().toDart;
  }
}
