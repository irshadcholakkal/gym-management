import 'dart:convert';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../core/database/database.dart';
import '../../core/record_labels.dart';
import 'domain/pause_plan.dart';

/// The membership's history as a list, oldest first: creation, every pause
/// and resume, extensions, package changes and cancellation. Pauses come from
/// the local cache, so the list also works offline. The server adds the
/// events that are only kept in the audit log (extensions, cancellation and
/// package changes) and who did each step.
class MembershipHistory extends StatefulWidget {
  const MembershipHistory({
    super.key,
    required this.membership,
    required this.pauses,
    this.load,
  });
  final CachedRecord membership;
  final List<Map> pauses;
  final Future<Map<String, dynamic>> Function(String subscription)? load;

  @override
  State<MembershipHistory> createState() => _MembershipHistoryState();
}

typedef _Entry = ({
  String sort,
  IconData icon,
  String title,
  String subtitle,
  bool highlight,
});

class _MembershipHistoryState extends State<MembershipHistory> {
  Future<Map<String, dynamic>>? _server;
  int? _loadedVersion;

  void _reload() {
    _loadedVersion = widget.membership.version;
    _server = widget.load?.call(widget.membership.id);
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didUpdateWidget(MembershipHistory old) {
    super.didUpdateWidget(old);
    // Reload after a pause, resume or extension changes the membership.
    if (widget.membership.version != _loadedVersion) _reload();
  }

  static String _lastDay(Object? endExclusive) {
    final end = PausePlan.day(endExclusive);
    return end == null
        ? ''
        : displayDate(end
            .subtract(const Duration(days: 1))
            .toIso8601String()
            .substring(0, 10));
  }

  static String _join(Iterable<String?> parts) =>
      parts.where((p) => p != null && p.trim().isNotEmpty).join(' · ');

  List<_Entry> _entries(Map m, Map<String, dynamic>? server) {
    final entries = <_Entry>[];
    final events = (server?['events'] as List?)?.cast<Map>() ?? const [];
    final pauses = (server?['pauses'] as List?)?.cast<Map>() ??
        [
          for (final p in widget.pauses)
            {
              'start_date': p['start_date'],
              'resume_date': p['resume_date'],
              'planned_resume_date': p['intended_resume_date'],
              'reason': p['reason'],
            }
        ];
    final snapshot =
        m['package_snapshot'] is Map ? m['package_snapshot'] as Map : const {};
    final extra = (snapshot['extra_days'] as num?)?.toInt() ?? 0;

    // Creation: from the server when present, otherwise from the record.
    final create = events.where((e) => e['action'] == 'create').firstOrNull;
    entries.add((
      sort: '${m['start_date'] ?? create?['date'] ?? ''}',
      icon: CupertinoIcons.calendar_badge_plus,
      title: 'Membership started',
      subtitle: _join([
        snapshot['name']?.toString(),
        'Start ${displayDate(m['start_date'])}',
        if (m['original_end_exclusive'] != null)
          'Plan expiry ${_lastDay(m['original_end_exclusive'])}',
        if (extra > 0) 'Includes $extra extra days',
        create?['actor'] == null ? null : 'by ${create!['actor']}',
      ]),
      highlight: false,
    ));

    for (final p in pauses) {
      final start = PausePlan.day(p['start_date']);
      final resumed = PausePlan.day(p['resume_date']);
      final planned = PausePlan.day(p['planned_resume_date']);
      if (start == null) continue;
      final end = resumed ?? planned;
      final days = end?.difference(start).inDays;
      entries.add((
        sort: '${p['start_date']}',
        icon: CupertinoIcons.pause_circle,
        title: days == null
            ? 'Paused'
            : days == 0
                ? 'Pause called off'
                : 'Paused for $days ${days == 1 ? 'day' : 'days'}',
        subtitle: _join([
          end == null
              ? 'From ${displayDate(p['start_date'])}'
              : days == 0
                  ? 'Planned from ${displayDate(p['start_date'])} · no pause days used'
                  : 'From ${displayDate(p['start_date'])} to ${_lastDay(end.toIso8601String())}',
          p['reason']?.toString(),
          p['actor'] == null ? null : 'by ${p['actor']}',
        ]),
        highlight: false,
      ));
      if (resumed != null && days != 0) {
        entries.add((
          sort: '${p['resume_date']}',
          icon: CupertinoIcons.play_circle,
          title: 'Resumed',
          subtitle: _join([
            displayDate(p['resume_date']),
            if (planned != null && resumed.isBefore(planned))
              'Early, planned for ${displayDate(p['planned_resume_date'])}',
          ]),
          highlight: false,
        ));
      } else if (resumed == null && planned != null) {
        entries.add((
          sort: '${p['planned_resume_date']}',
          icon: CupertinoIcons.clock,
          title: 'Resumes automatically',
          subtitle: displayDate(p['planned_resume_date']),
          highlight: true,
        ));
      }
    }

    for (final e in events) {
      final action = e['action']?.toString() ?? '';
      if (['create', 'pause', 'resume'].contains(action)) continue;
      final at = e['at']?.toString() ?? '';
      final expiry = e['before_end'] != null &&
              e['after_end'] != null &&
              e['before_end'] != e['after_end']
          ? 'Expiry ${_lastDay(e['before_end'])} → ${_lastDay(e['after_end'])}'
          : null;
      final days = (e['extension_days'] as num?)?.toInt() ?? 0;
      entries.add((
        sort: at.length >= 10 ? at.substring(0, 10) : at,
        icon: switch (action) {
          'extend' => CupertinoIcons.calendar_badge_plus,
          'cancel' => CupertinoIcons.xmark_circle,
          'plan_change' => CupertinoIcons.arrow_2_squarepath,
          'edit_pause' => CupertinoIcons.pencil,
          'pause_start' => CupertinoIcons.pause_circle,
          _ => CupertinoIcons.doc_text,
        },
        title: switch (action) {
          'extend' => days > 0 ? 'Extended by $days days' : 'Extended',
          'cancel' => 'Cancelled',
          'plan_change' => 'Package changed',
          'edit_pause' => 'Pause length changed',
          'pause_start' => 'Scheduled pause started',
          _ => displayLabel(action),
        },
        subtitle: _join([
          displayDate(at),
          expiry,
          e['reason']?.toString(),
          e['actor'] == null ? null : 'by ${e['actor']}',
        ]),
        highlight: false,
      ));
    }

    entries.sort((a, b) => a.sort.compareTo(b.sort));
    if (m['end_exclusive'] != null) {
      entries.add((
        sort: '${m['end_exclusive']}',
        icon: CupertinoIcons.flag,
        title: m['status'] == 'paused'
            ? 'Expiry after the current pause'
            : 'Current expiry date',
        subtitle: 'Last valid day ${_lastDay(m['end_exclusive'])}',
        highlight: true,
      ));
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final m = jsonDecode(widget.membership.payload) as Map;
    final plan = PausePlan(m, widget.pauses);
    final theme = Theme.of(context);
    return FutureBuilder<Map<String, dynamic>>(
      future: _server,
      builder: (context, snapshot) {
        final entries = _entries(m, snapshot.data);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              Chip(label: Text('Pause allowance: ${plan.allowance} days')),
              // The open pause counts as planned, matching the expiry date.
              Chip(label: Text('Used: ${plan.usedWithOpen} days')),
              Chip(label: Text('Left: ${plan.left} days')),
            ]),
            const SizedBox(height: 8),
            if (snapshot.connectionState == ConnectionState.waiting)
              const LinearProgressIndicator(minHeight: 2),
            if (snapshot.hasError)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                    'Showing the history saved on this device. Reconnect to see extensions, cancellations and who made each change.',
                    style: theme.textTheme.bodySmall),
              ),
            for (final (index, e) in entries.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  radius: 16,
                  backgroundColor: e.highlight
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.secondaryContainer,
                  child: Icon(e.icon, size: 18),
                ),
                title: Text('${index + 1}. ${e.title}'),
                subtitle: e.subtitle.isEmpty ? null : Text(e.subtitle),
              ),
          ],
        );
      },
    );
  }
}
