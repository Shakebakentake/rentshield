// Android/iOS implementation (selected via `if (dart.library.io)`). Fully offline ML Kit.
import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'ocr_service.dart';

OcrService createPlatformOcrService() => MobileOcrService();

class MobileOcrService extends OcrService {
  @override
  bool get supportsImageOcr => true;

  @override
  Future<String> recognizeImage({Uint8List? bytes, String? filePath}) async {
    var path = filePath;
    File? temp;
    if (path == null) {
      if (bytes == null) throw ArgumentError('bytes or filePath required');
      final dir = Directory.systemTemp; // app-private cache dir on Android/iOS
      temp = File('${dir.path}/rs_ocr_${DateTime.now().microsecondsSinceEpoch}.jpg');
      await temp.writeAsBytes(bytes, flush: true);
      path = temp.path;
    }
    final input = InputImage.fromFilePath(path);
    final latin = TextRecognizer(script: TextRecognitionScript.latin);
    final devanagari = TextRecognizer(script: TextRecognitionScript.devanagiri);
    try {
      final a = await latin.processImage(input);
      final b = await devanagari.processImage(input);
      // Merge: Latin first (names/numbers), then Devanagari-only lines.
      final seen = <String>{};
      final lines = <String>[];
      for (final block in [...a.blocks, ...b.blocks]) {
        for (final line in block.lines) {
          final t = line.text.trim();
          if (t.isNotEmpty && seen.add(t)) lines.add(t);
        }
      }
      return lines.join('\n');
    } finally {
      await latin.close();
      await devanagari.close();
      if (temp != null && await temp.exists()) await temp.delete(); // never leave ID scans on disk
    }
  }
}
