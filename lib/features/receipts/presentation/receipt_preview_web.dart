import 'dart:js_interop';

@JS('gymproReceiptPreview')
external void _preview(JSString html, JSString title);

@JS('gymproReceiptSharePdf')
external JSPromise<JSAny?> _sharePdf(
    JSString html, JSString title, JSString message, JSString phone);

/// Renders the PDF and shares it together with [message]. Where the browser
/// cannot share files, it downloads the PDF and opens WhatsApp to [phone]
/// (digits with country code) with the message ready.
Future<bool> shareReceiptHtmlPdf(String html, String title,
    {String message = '', String phone = ''}) async {
  await _sharePdf(html.toJS, title.toJS, message.toJS, phone.toJS).toDart;
  return true;
}

Future<bool> previewReceiptHtml(String html, String title) async {
  _preview(html.toJS, title.toJS);
  return true;
}
