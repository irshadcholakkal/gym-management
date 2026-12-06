import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

Future<bool> previewReceiptHtml(String html, String title) async => false;

/// Renders the saved HTML document to an A4 PDF with the platform renderer,
/// which preserves the document's CSS and layout.
Future<Uint8List?> renderReceiptHtmlPdf(String html, String title) async {
  try {
    final info = await Printing.info();
    if (!info.canConvertHtml) return null;
    // ignore: deprecated_member_use
    return await Printing.convertHtml(html: html, format: PdfPageFormat.a4);
  } catch (_) {
    return null;
  }
}

bool reserveWhatsAppWindow() => false;
bool openReservedWhatsAppWindow(String url) => false;
void cancelReservedWhatsAppWindow() {}

const _channel = MethodChannel('gympro/whatsapp');

/// On Android, opens the member's WhatsApp chat directly with the PDF
/// attached and [message] as its caption. Returns false where that is not
/// possible (other platforms, or WhatsApp not installed).
Future<bool> sendPdfToWhatsAppChat(Uint8List bytes, String filename,
    {required String phone, required String message}) async {
  if (!Platform.isAndroid) return false;
  try {
    final folder =
        Directory('${(await getTemporaryDirectory()).path}/shared_documents');
    await folder.create(recursive: true);
    final file = File('${folder.path}/$filename');
    await file.writeAsBytes(bytes, flush: true);
    return await _channel.invokeMethod<bool>('sendFile', {
          'path': file.path,
          'phone': phone,
          'text': message,
        }) ??
        false;
  } catch (_) {
    return false;
  }
}
