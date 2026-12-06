import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Stores a rendered invoice or receipt PDF so it can be sent to a member as
/// a link where WhatsApp cannot take the file itself (web browsers, iOS).
class SharedDocumentStorage {
  SharedDocumentStorage(this.client, this.gymId);

  final SupabaseClient client;
  final String gymId;

  static const bucket = 'shared-documents';
  static const linkLifetime = Duration(days: 30);

  /// Uploads the PDF (replacing an earlier copy of the same document) and
  /// returns a private link that works for [linkLifetime].
  Future<String> link(String kind, String id, Uint8List bytes) async {
    final path = '$gymId/$kind/$id.pdf';
    final storage = client.storage.from(bucket);
    await storage.uploadBinary(path, bytes,
        fileOptions:
            const FileOptions(contentType: 'application/pdf', upsert: true));
    return storage.createSignedUrl(path, linkLifetime.inSeconds);
  }
}
