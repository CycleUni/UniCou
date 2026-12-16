import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pdf_slides_base.dart';
import 'pdf_slides_stub.dart' if (dart.library.js_interop) 'pdf_slides_web.dart';

export 'pdf_slides_base.dart';

/// Null where PDFs cannot be converted (the native apps); tests override it with a fake.
final pdfSlidesConverterProvider = Provider<PdfSlidesConverter?>((ref) => createPdfSlidesConverter());
