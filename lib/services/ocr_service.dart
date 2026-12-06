// Platform-safe OCR abstraction. Shared UI imports ONLY this file.
// Android/iOS: offline Google ML Kit (Latin + Devanagari) on images.
// Web: PDF text extraction + paste fallback (no image OCR). No dart:io here.
import 'dart:typed_data';

import '../core/common/pdf_text_extractor.dart' as pdf_text;
import 'ocr_service_web.dart' if (dart.library.io) 'ocr_service_mobile.dart' as platform;

abstract class OcrService {
  /// True on Android/iOS where on-device ML Kit is available.
  bool get supportsImageOcr;

  /// Recognises text in a photo/scan. [filePath] is preferred on mobile (image_picker gives one).
  /// Throws [UnsupportedError] where [supportsImageOcr] is false.
  Future<String> recognizeImage({Uint8List? bytes, String? filePath});

  /// Pure-Dart text extraction for digital (non-scanned) PDFs; works on every platform.
  /// Returns '' when the PDF has no extractable text layer (scanned) -> ask user to OCR/paste.
  Future<String> extractPdfText(Uint8List bytes) async => pdf_text.extractPdfText(bytes);
}

OcrService createOcrService() => platform.createPlatformOcrService();

/// Test/demo double: returns canned text.
class FakeOcrService extends OcrService {
  FakeOcrService([this.text = '']);
  final String text;
  @override
  bool get supportsImageOcr => true;
  @override
  Future<String> recognizeImage({Uint8List? bytes, String? filePath}) async => text;
}
