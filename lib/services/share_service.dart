// Outbound actions are always user-initiated: share/download a PDF, open WhatsApp with a
// pre-filled message (user still taps Send), copy text.

import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/common/whatsapp.dart';

class ShareService {
  /// Native share sheet on Android/iOS; browser download on Web.
  Future<void> sharePdf(Uint8List bytes, String filename) => Printing.sharePdf(bytes: bytes, filename: filename);

  Future<bool> openWhatsApp(String message, {String? phoneDigits}) =>
      launchUrl(whatsAppLink(message, phoneDigits: phoneDigits), mode: LaunchMode.externalApplication);

  Future<void> copy(String text) => Clipboard.setData(ClipboardData(text: text));
}

/// Test double: records what would have been shared.
class RecordingShareService extends ShareService {
  final pdfs = <String, Uint8List>{};
  final whatsApps = <String>[];
  final copied = <String>[];

  @override
  Future<void> sharePdf(Uint8List bytes, String filename) async => pdfs[filename] = bytes;
  @override
  Future<bool> openWhatsApp(String message, {String? phoneDigits}) async {
    whatsApps.add(message);
    return true;
  }

  @override
  Future<void> copy(String text) async => copied.add(text);
}
