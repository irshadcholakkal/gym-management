import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

Future<bool> previewReceiptHtml(String html, String title) async => false;

/// Shares the rendered PDF with [message] as the accompanying text, so
/// WhatsApp receives the document details and the PDF in one send.
Future<bool> shareReceiptHtmlPdf(String html, String title,
    {String message = '', String phone = ''}) async {
  final info = await Printing.info();
  if (!info.canConvertHtml || !info.canShare) return false;
  // The platform HTML renderer preserves the saved document's CSS and layout.
  final bytes =
      // ignore: deprecated_member_use
      await Printing.convertHtml(html: html, format: PdfPageFormat.a4);
  return Printing.sharePdf(
      bytes: bytes,
      filename: '$title.pdf',
      subject: title,
      body: message.isEmpty ? null : message);
}
