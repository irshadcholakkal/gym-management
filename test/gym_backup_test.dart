import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_saas/features/backup/gym_backup.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('Backup preserves the snapshot and includes gym media in a monthly ZIP',
      () async {
    const gym = '19be4c92-560a-4c87-ad7d-cae7d79decfb';
    const photoPath = '$gym/member/user/photo.jpg';
    const snapshot = '{"format_version":1,"amount_minor":9007199254740993}';
    const photo = [255, 216, 255, 217];
    var requestedGym = '';
    var mediaRequests = 0;
    var returnedPath = photoPath;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/rest/v1/rpc/get_gym_backup') {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        requestedGym = body['p_gym'] as String;
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({
          'gym_id': gym,
          'exported_at': '2026-10-31T20:05:00Z',
          'snapshot': snapshot,
          'files': [
            {'bucket': 'member-photos', 'path': returnedPath},
          ],
        }));
      } else if (request.uri.path ==
          '/storage/v1/object/member-photos/$photoPath') {
        mediaRequests++;
        response.headers.contentType = ContentType('image', 'jpeg');
        response.add(photo);
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });
    final client = SupabaseClient(
      'http://127.0.0.1:${server.port}',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(() async {
      await client.dispose();
      await server.close(force: true);
    });

    final result = await GymBackup(client, gym).download();

    expect(requestedGym, gym);
    expect(result.name, 'gympro-backup-2026-11');
    final zip = ZipDecoder().decodeBytes(result.bytes, verify: true);
    expect(zip.files.map((file) => file.name),
        ['gym-backup.json', 'files/member-photos/$photoPath']);
    expect(utf8.decode(zip.files.first.content), snapshot);
    expect(zip.files.last.content, photo);
    expect(mediaRequests, 1);

    returnedPath = 'another-gym/photo.jpg';
    await expectLater(
        GymBackup(client, gym).download(), throwsA(isA<FormatException>()));
    expect(mediaRequests, 1);
  });
}
