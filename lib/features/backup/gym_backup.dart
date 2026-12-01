import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class GymBackup {
  GymBackup(this.client, this.gymId);

  final SupabaseClient client;
  final String gymId;

  Future<({String name, Uint8List bytes})> download() async {
    final result = await client.rpc<Map<String, dynamic>>(
      'get_gym_backup',
      params: {'p_gym': gymId},
    );
    if (result['gym_id'] != gymId) {
      throw const FormatException('Unexpected gym in backup response.');
    }

    final timestamp = DateTime.parse(result['exported_at'] as String);
    final dubai = timestamp.toUtc().add(const Duration(hours: 4));
    final month = dubai.month.toString().padLeft(2, '0');
    final entries = <String, Uint8List>{
      'gym-backup.json': utf8.encode(result['snapshot'] as String),
    };

    for (final file in result['files'] as List) {
      final bucket = file['bucket'] as String;
      final path = file['path'] as String;
      final segments = path.split('/');
      if (!const {'member-photos', 'gym-profiles'}.contains(bucket) ||
          segments.length < 2 ||
          segments.first != gymId ||
          segments.any((segment) =>
              segment.isEmpty ||
              segment == '.' ||
              segment == '..' ||
              segment.contains(r'\') ||
              segment.contains(':'))) {
        throw const FormatException('Invalid file path in backup response.');
      }
      try {
        entries['files/$bucket/$path'] =
            await client.storage.from(bucket).download(path);
      } on StorageException {
        throw const BackupAttachmentException();
      }
    }

    return (
      name: 'gympro-backup-${dubai.year}-$month',
      bytes: await compute(_archive, entries),
    );
  }
}

class BackupAttachmentException implements Exception {
  const BackupAttachmentException();
}

Uint8List _archive(Map<String, Uint8List> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    archive.addFile(ArchiveFile.bytes(entry.key, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}
// Backup need to be checked "
// "