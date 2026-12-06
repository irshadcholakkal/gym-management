import 'dart:js_interop';
import 'dart:typed_data';

@JS('gymproReceiptPreview')
external void _preview(JSString html, JSString title);

@JS('gymproRenderPdf')
external JSPromise<JSUint8Array> _renderPdf(JSString html, JSString title);

@JS('gymproWhatsAppOpen')
external JSBoolean _whatsAppOpen();

@JS('gymproWhatsAppGo')
external JSBoolean _whatsAppGo(JSString url);

@JS('gymproWhatsAppCancel')
external void _whatsAppCancel();

Future<bool> previewReceiptHtml(String html, String title) async {
  _preview(html.toJS, title.toJS);
  return true;
}

/// Renders the saved HTML document to an A4 PDF off-screen.
Future<Uint8List?> renderReceiptHtmlPdf(String html, String title) async {
  try {
    return (await _renderPdf(html.toJS, title.toJS).toDart).toDart;
  } catch (_) {
    return null;
  }
}

/// Browsers open new tabs only during the click itself, so the WhatsApp tab
/// is reserved synchronously, before any awaited work.
bool reserveWhatsAppWindow() => _whatsAppOpen().toDart;

/// Sends the reserved tab to [url].
bool openReservedWhatsAppWindow(String url) => _whatsAppGo(url.toJS).toDart;

void cancelReservedWhatsAppWindow() => _whatsAppCancel();

/// Direct file sending into a chat is only possible in the Android app.
Future<bool> sendPdfToWhatsAppChat(Uint8List bytes, String filename,
        {required String phone, required String message}) async =>
    false;
