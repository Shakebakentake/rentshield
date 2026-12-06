// Web implementation: image OCR unavailable -> UI offers PDF text extraction and paste.
import 'dart:typed_data';

import 'ocr_service.dart';

OcrService createPlatformOcrService() => WebOcrService();

class WebOcrService extends OcrService {
  @override
  bool get supportsImageOcr => false;

  @override
  Future<String> recognizeImage({Uint8List? bytes, String? filePath}) =>
      throw UnsupportedError('Image OCR runs on Android/iOS. On web, upload a PDF or paste the text.');
}
