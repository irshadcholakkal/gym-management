import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/error_message.dart';
import '../../core/loading_skeleton.dart';
import '../../core/sync/workspace_repository.dart';
import 'gym_backup.dart';

class GymBackupCard extends StatefulWidget {
  const GymBackupCard({super.key});

  @override
  State<GymBackupCard> createState() => _GymBackupCardState();
}

class _GymBackupCardState extends State<GymBackupCard> {
  bool _busy = false;
  String? _error;

  Future<void> _download() async {
    if (_busy) return;
    final access = context.read<WorkspaceRepository>().access;
    final backup = GymBackup(context.read<SupabaseClient>(), access.gymId);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await backup.download();
      if (!mounted) return;
      final result = await FileSaver.instance.saveAs(
        name: file.name,
        bytes: file.bytes,
        fileExtension: 'zip',
        mimeType: MimeType.zip,
      );
      if (!mounted) return;
      if (result != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gym backup downloaded.')),
        );
      } else if (kIsWeb) {
        setState(() => _error =
            'The browser could not start the download. Check your download settings and try again.');
      }
    } on BackupAttachmentException {
      if (mounted) {
        setState(() => _error =
            'A gym photo could not be downloaded. Check your connection and retry the backup.');
      }
    } on PostgrestException catch (error) {
      if (mounted) {
        setState(() => _error = switch (error.code) {
              '42501' => 'Only the gym owner can download this backup.',
              'PGRST301' ||
              'PGRST303' =>
                'Your session has expired. Sign in again to download the backup.',
              'PGRST202' =>
                'Backups are not enabled on the server yet. Ask the app administrator to apply the latest database migration.',
              _ =>
                'Unable to prepare the backup. Check your connection and try again.',
            });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Unable to download the backup. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Gym backup', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Download a ZIP of your gym’s synced records and photos. The file contains personal and financial data. Keep it in private, encrypted storage.',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _download,
                icon: const Icon(Icons.download_outlined),
                label: const Text('Download backup'),
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LoadingSkeleton(
                    label: 'Preparing gym backup',
                    child: SkeletonBlock(height: 8),
                  ),
                ),
              if (_error != null) ErrorMessage(_error!),
            ],
          ),
        ),
      );
}
