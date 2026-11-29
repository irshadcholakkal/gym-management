import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/loading_skeleton.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/database.dart';
import '../../core/sync/workspace_repository.dart';
import 'photo_compression.dart';

Future<Uint8List?> pickMemberPhoto(ImageSource source) async {
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: 1024,
    maxHeight: 1024,
    imageQuality: 90,
    requestFullMetadata: false,
  );
  if (file == null) return null;
  if (await file.length() > 12 * 1024 * 1024) {
    throw const FormatException('Choose a photo smaller than 12 MB.');
  }
  return compute(compressMemberPhoto, await file.readAsBytes());
}

class MemberPhotoSourceButtons extends StatelessWidget {
  const MemberPhotoSourceButtons({super.key, required this.onChoose});

  final ValueChanged<ImageSource>? onChoose;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (kIsWeb ||
              defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)
            OutlinedButton.icon(
              onPressed:
                  onChoose == null ? null : () => onChoose!(ImageSource.camera),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('Camera'),
            ),
          OutlinedButton.icon(
            onPressed:
                onChoose == null ? null : () => onChoose!(ImageSource.gallery),
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Gallery'),
          ),
        ],
      );
}

class MemberPhotos {
  MemberPhotos(this.client, this.repository);
  final SupabaseClient client;
  final WorkspaceRepository repository;
  final Map<String, ({String url, DateTime expires})> _urls = {};

  Future<void> uploadCreatedMember(String id, Uint8List bytes) async {
    final member = await (repository.db.select(repository.db.cachedRecords)
          ..where((row) =>
              row.scope.equals(repository.scope) &
              row.kind.equals('members') &
              row.id.equals(id)))
        .getSingleOrNull();
    if (member == null || member.syncState != 'synced' || member.version == 0) {
      throw StateError('The member has not synced yet. Reconnect and retry.');
    }
    await upload(member, bytes);
  }

  Future<String> url(String path) async {
    final cached = _urls[path];
    if (cached != null && cached.expires.isAfter(DateTime.now())) {
      return cached.url;
    }
    final url =
        await client.storage.from('member-photos').createSignedUrl(path, 300);
    _urls[path] = (
      url: url,
      expires: DateTime.now().add(Duration(minutes: 4)),
    );
    return url;
  }

  Future<void> upload(CachedRecord member, Uint8List bytes) async {
    if (!repository.access.editMembers) throw StateError('Permission denied.');
    if (member.syncState != 'synced' || member.version == 0) {
      throw StateError('Sync this member before uploading a photo.');
    }
    final access = repository.access;
    final path =
        '${access.gymId}/${member.id}/${access.userId}/${Uuid().v4()}.jpg';
    await client.storage.from('member-photos').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: 'image/jpeg',
            cacheControl: '300',
          ),
        );
    // Retry the same operation after an uncertain response, preserving idempotency.
    final operation = Uuid().v4();
    Map<String, dynamic>? result;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        result = Map<String, dynamic>.from(
          await client.rpc(
            'set_member_photo',
            params: {
              'p_gym': access.gymId,
              'p_member': member.id,
              'p_expected': member.version,
              'p_path': path,
              'p_operation': operation,
            },
          ) as Map,
        );
        break;
      } on PostgrestException {
        try {
          await client.storage.from('member-photos').remove([path]);
        } catch (_) {}
        rethrow;
      } catch (_) {
        if (attempt == 1) rethrow;
      }
    }
    final saved = result!;
    await repository.db.transaction(() async {
      final current = await (repository.db.select(repository.db.cachedRecords)
            ..where(
              (r) =>
                  r.scope.equals(repository.scope) &
                  r.kind.equals('members') &
                  r.id.equals(member.id),
            ))
          .getSingleOrNull();
      final pending = current != null && current.syncState != 'synced';
      await repository.db
          .into(repository.db.cachedRecords)
          .insertOnConflictUpdate(
            CachedRecordsCompanion.insert(
              scope: repository.scope,
              kind: 'members',
              id: member.id,
              payload: jsonEncode(
                pending
                    ? {
                        ...jsonDecode(current.payload) as Map<String, dynamic>,
                        'profile_image': path,
                      }
                    : saved,
              ),
              version: Value(
                pending ? current.version : saved['version'] as int,
              ),
              syncState: Value(pending ? current.syncState : 'synced'),
            ),
          );
    });
    final old = (jsonDecode(member.payload) as Map)['profile_image'];
    if (old is String && old.isNotEmpty && old != path) {
      try {
        await client.storage.from('member-photos').remove([old]);
      } catch (_) {}
    }
  }
}

class MemberPhoto extends StatelessWidget {
  const MemberPhoto({
    super.key,
    required this.photos,
    required this.path,
    this.size = 44,
  });
  final MemberPhotos photos;
  final String? path;
  final double size;
  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      color: Theme.of(context).colorScheme.secondaryContainer,
      alignment: Alignment.center,
      child: Icon(Icons.person_outline, size: size * .55),
    );
    final loading = LoadingSkeleton(
      label: 'Loading profile photo',
      child: SkeletonBlock(height: size, width: size, radius: 16),
    );
    final failed = Tooltip(
      message: 'Unable to load profile photo',
      child: ColoredBox(
        color: Theme.of(context).colorScheme.errorContainer,
        child: Center(
          child: Icon(Icons.broken_image_outlined,
              size: size * .55,
              color: Theme.of(context).colorScheme.onErrorContainer),
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: size,
        height: size,
        child: path == null || path!.isEmpty
            ? placeholder
            : FutureBuilder<String>(
                future: photos.url(path!),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return loading;
                  }
                  if (snapshot.hasError) return failed;
                  if (!snapshot.hasData) return placeholder;
                  return Image.network(
                    snapshot.data!,
                    fit: BoxFit.cover,
                    frameBuilder: (_, child, frame, synchronouslyLoaded) =>
                        synchronouslyLoaded || frame != null ? child : loading,
                    errorBuilder: (_, error, stack) => failed,
                  );
                },
              ),
      ),
    );
  }
}

class MemberPhotoEditor extends StatefulWidget {
  const MemberPhotoEditor({
    super.key,
    required this.photos,
    required this.member,
  });
  final MemberPhotos photos;
  final CachedRecord member;
  @override
  State<MemberPhotoEditor> createState() => _MemberPhotoEditorState();
}

class _MemberPhotoEditorState extends State<MemberPhotoEditor> {
  bool busy = false;
  String? message;
  Future<void> choose(CachedRecord member, ImageSource source) async {
    setState(() {
      busy = true;
      message = 'Choose a photo';
    });
    try {
      final bytes = await pickMemberPhoto(source);
      if (!mounted) return;
      if (bytes == null) {
        if (mounted) setState(() => message = null);
        return;
      }
      if (mounted) setState(() => message = 'Uploading photo…');
      await widget.photos.upload(member, bytes);
      if (mounted) {
        setState(
          () => message = 'Photo saved (${(bytes.length / 1024).ceil()} KB)',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => message = switch (error) {
            FormatException e => e.message,
            StateError e => e.message,
            PostgrestException e when e.code == '40001' =>
              'Member changed. Sync, reopen the details and retry.',
            _ =>
              'Photo could not be confirmed. Check your connection, sync and try again.',
          },
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<CachedRecord>>(
        stream: widget.photos.repository.watch('members'),
        builder: (context, snapshot) {
          final member = snapshot.data
                  ?.where((r) => r.id == widget.member.id)
                  .firstOrNull ??
              widget.member;
          final path =
              (jsonDecode(member.payload) as Map)['profile_image'] as String?;
          return Padding(
            padding: EdgeInsets.only(bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MemberPhoto(photos: widget.photos, path: path, size: 112),
                if (widget.photos.repository.access.editMembers) ...[
                  SizedBox(height: 8),
                  MemberPhotoSourceButtons(
                    onChoose: busy ? null : (source) => choose(member, source),
                  ),
                  if (busy)
                    const LoadingSkeleton(
                      label: 'Updating profile photo',
                      child: SkeletonBlock(height: 6),
                    ),
                  Text(
                    'A familiar face makes every check-in more personal.',
                    style: TextStyle(fontSize: 12),
                  ),
                  if (message != null) Text(message!),
                ],
              ],
            ),
          );
        },
      );
}
