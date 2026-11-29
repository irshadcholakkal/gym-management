import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/error_message.dart';
import '../../core/loading_skeleton.dart';
import '../../core/record_labels.dart';
import '../../core/sync/workspace_repository.dart';

class GoogleDriveBackupCard extends StatefulWidget {
  const GoogleDriveBackupCard({super.key, this.connectionResult});

  final String? connectionResult;

  @override
  State<GoogleDriveBackupCard> createState() => _GoogleDriveBackupCardState();
}

class _GoogleDriveBackupCardState extends State<GoogleDriveBackupCard> {
  Map<String, dynamic>? _status;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _request('status');
  }

  Future<void> _request(String action) async {
    final client = context.read<SupabaseClient>();
    final gym = context.read<WorkspaceRepository>().access.gymId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await client.functions.invoke(
        'google-drive-backup',
        body: {'gym_id': gym, 'action': action},
      );
      if (!mounted) return;
      final data = Map<String, dynamic>.from(result.data as Map);
      if (action == 'connect') {
        final url = Uri.tryParse(data['url'] as String? ?? '');
        if (url == null ||
            url.scheme != 'https' ||
            url.host != 'accounts.google.com' ||
            !await launchUrl(url,
                mode: LaunchMode.externalApplication,
                webOnlyWindowName: '_self')) {
          if (mounted) {
            setState(() => _error = 'Unable to open Google sign-in.');
          }
        }
      } else {
        setState(() => _status = data);
      }
    } on FunctionException catch (error) {
      final details = error.details;
      final message = details is Map ? details['error'] : null;
      if (mounted) {
        setState(() => _error = message is String
            ? message
            : 'Google Drive backups are unavailable. Try again.');
      }
    } catch (_) {
      if (mounted) {
        setState(
            () => _error = 'Unable to reach Google Drive backup settings.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final connected = _status?['connected'] == true;
    final email = _status?['email'] as String?;
    final lastBackup = displayDate(_status?['last_success_at']);
    final backupError = _status?['last_error'] as String?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Google Drive backup',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
                'Save a monthly ZIP of synced gym records and photos to your Google Drive. The backup contains personal and financial data.'),
            const SizedBox(height: 12),
            if (_status != null)
              Text(connected
                  ? email == null
                      ? 'Google Drive connected'
                      : 'Connected as $email'
                  : 'Google Drive is disconnected.'),
            if (connected)
              Text(lastBackup.isEmpty
                  ? 'Waiting for the first automatic backup.'
                  : 'Last saved $lastBackup'),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LoadingSkeleton(
                  label: 'Loading Google Drive backup settings',
                  child: SkeletonBlock(height: 8),
                ),
              ),
            if (_error != null) ErrorMessage(_error!),
            if (backupError != null) ErrorMessage(backupError),
            if (widget.connectionResult == 'failed' && _status != null)
              const ErrorMessage(
                  'Google Drive connection was not completed. Try connecting again.'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_status != null)
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _request('connect'),
                    icon: const Icon(Icons.cloud_outlined),
                    label: Text(connected
                        ? 'Reconnect Google Drive'
                        : 'Connect Google Drive'),
                  ),
                if (connected)
                  OutlinedButton(
                    onPressed: _busy ? null : () => _request('disconnect'),
                    child: const Text('Disconnect'),
                  ),
                if (connected || _error != null || !kIsWeb)
                  TextButton(
                    onPressed: _busy ? null : () => _request('status'),
                    child: const Text('Refresh status'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
