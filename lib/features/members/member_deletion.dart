import 'dart:convert';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/database.dart';
import '../../core/operation_error.dart';
import '../../core/sync/sync_engine.dart';
import '../../core/sync/workspace_repository.dart';
import '../subscriptions/data/operations_repository.dart';

/// Permanently deletes a member after confirmation. Returns true when deleted.
/// The server refuses members with payment history; those should be archived.
Future<bool> showMemberDeletion(
    BuildContext context, CachedRecord record) async {
  final workspace = context.read<WorkspaceRepository>();
  if (!workspace.access.administer) return false;
  final operations = context.read<OperationsRepository>(),
      sync = context.read<SyncEngine>(),
      client = context.read<SupabaseClient>();
  List<String>? photos;
  final name =
      (jsonDecode(record.payload) as Map)['full_name']?.toString() ?? 'Member';
  final confirmation = TextEditingController();
  final operation = const Uuid().v4();
  bool busy = false, attempted = false;
  String? error;
  final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => PopScope(
              canPop: !busy,
              child: AlertDialog(
                icon: Icon(CupertinoIcons.trash,
                    color: Theme.of(context).colorScheme.error),
                title: const Text('Delete member'),
                content: SizedBox(
                    width: 460,
                    child: SingleChildScrollView(
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                          Text(name,
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 12),
                          const Text(
                              'This permanently deletes the member along with their memberships and unpaid invoices. This cannot be undone.\n\nMembers with payment history cannot be deleted. Archive them instead to keep financial records.'),
                          const SizedBox(height: 16),
                          TextField(
                            controller: confirmation,
                            enabled: !busy,
                            onChanged: (_) => update(() {}),
                            decoration: const InputDecoration(
                                labelText: 'Type DELETE to confirm'),
                          ),
                          if (error != null)
                            Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Text(error!,
                                    style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error))),
                        ]))),
                actions: [
                  TextButton(
                      onPressed: busy
                          ? null
                          : () => Navigator.pop(dialogContext, false),
                      child: const Text('Keep member')),
                  FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: Theme.of(context).colorScheme.error,
                          foregroundColor:
                              Theme.of(context).colorScheme.onError),
                      onPressed: busy ||
                              confirmation.text.trim().toUpperCase() != 'DELETE'
                          ? null
                          : () async {
                              update(() {
                                busy = true;
                                attempted = true;
                                error = null;
                              });
                              try {
                                photos ??= await _memberPhotoPaths(
                                    client, workspace.access.gymId, record);
                                await operations.deleteMember(
                                    record.id, record.version, operation);
                                if (dialogContext.mounted) {
                                  Navigator.pop(dialogContext, true);
                                }
                              } catch (failure) {
                                if (dialogContext.mounted) {
                                  update(() {
                                    busy = false;
                                    error = operationErrorMessage(failure);
                                  });
                                }
                              }
                            },
                      icon: const Icon(CupertinoIcons.trash),
                      label: Text(busy
                          ? 'Deleting…'
                          : attempted
                              ? 'Retry delete'
                              : 'Delete member')),
                ],
              ))));
  final done = await Navigator.of(context, rootNavigator: true).push(route);
  await route.completed;
  confirmation.dispose();
  if (done != true) return false;
  await _removePhotos(client, photos ?? const []);
  try {
    await sync.sync();
  } catch (_) {}
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('$name was deleted.')));
  }
  return true;
}

const _bucket = 'member-photos';

/// Collects every stored photo of the member (current and leftover uploads,
/// stored as gym/member/uploader/file.jpg) while the member still exists,
/// because storage read access depends on the member row.
Future<List<String>> _memberPhotoPaths(
    SupabaseClient client, String gymId, CachedRecord record) async {
  final paths = <String>{};
  final current = (jsonDecode(record.payload) as Map)['profile_image'];
  if (current is String && current.isNotEmpty) paths.add(current);
  try {
    final storage = client.storage.from(_bucket);
    final root = '$gymId/${record.id}';
    for (final folder in await storage.list(path: root)) {
      final files = await storage.list(path: '$root/${folder.name}');
      for (final file in files) {
        if (file.id != null) paths.add('$root/${folder.name}/${file.name}');
      }
    }
  } catch (_) {
    // Listing is best effort; the current photo path is still removed.
  }
  return paths.toList();
}

/// Removes the deleted member's photos. A failure never undoes the deletion.
Future<void> _removePhotos(SupabaseClient client, List<String> paths) async {
  if (paths.isEmpty) return;
  try {
    await client.storage.from(_bucket).remove(paths);
  } catch (_) {}
}
