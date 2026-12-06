/// Builds a wa.me deep link. Opens WhatsApp (app or web) with the text pre-filled;
/// nothing is sent until the user taps Send. [phoneDigits] like "919812345678" or null
/// to let the user pick a chat.
Uri whatsAppLink(String message, {String? phoneDigits}) {
  final digits = phoneDigits?.replaceAll(RegExp(r'\D'), '') ?? '';
  return Uri.https('wa.me', digits.isEmpty ? '/' : '/$digits', {'text': message});
}
