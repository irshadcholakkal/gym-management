import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/receipts/presentation/receipt_preview.dart';

/// Opens a WhatsApp chat with a ready message in one tap.
///
/// Create it synchronously in the tap handler, before any `await`: on the
/// web that reserves the new tab while the browser still counts the click,
/// so the chat can open after the document has been prepared.
class WhatsAppLaunch {
  WhatsAppLaunch._(this._reserved);

  factory WhatsAppLaunch.begin() =>
      WhatsAppLaunch._(kIsWeb && reserveWhatsAppWindow());

  final bool _reserved;
  bool _done = false;

  /// Opens the chat with [phone] (digits with country code), or the contact
  /// picker when [phone] is null, with [text] typed in.
  Future<bool> open(String? phone, String text) async {
    if (_done) return false;
    _done = true;
    final uri = whatsappChatUri(phone, text);
    if (_reserved) return openReservedWhatsAppWindow(uri.toString());
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Closes the reserved tab when nothing will be sent.
  void cancel() {
    if (_done) return;
    _done = true;
    if (_reserved) cancelReservedWhatsAppWindow();
  }
}

/// WhatsApp Web opens the chat directly on desktop browsers; phones and the
/// apps hand wa.me links to the WhatsApp app.
Uri whatsappChatUri(String? phone, String text) {
  final desktop = kIsWeb &&
      const [TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux]
          .contains(defaultTargetPlatform);
  final message = 'text=${Uri.encodeComponent(text)}';
  if (desktop) {
    return Uri.parse('https://web.whatsapp.com/send?'
        '${phone == null ? '' : 'phone=$phone&'}$message');
  }
  return Uri.parse('https://wa.me/${phone ?? ''}?$message');
}
