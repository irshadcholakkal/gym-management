import 'status_badge.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import '../features/subscriptions/membership_actions.dart';
import '../features/subscriptions/membership_history.dart';
import '../features/auth/domain/access.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'error_message.dart';
import 'loading_skeleton.dart';
import '../features/members/member_photos.dart';
import '../features/members/member_identity.dart';
import '../features/receipts/domain/invoice_html.dart';
import '../features/payments/domain/money.dart';
import '../features/subscriptions/domain/membership_status.dart';
import 'database/database.dart';
import 'record_labels.dart';
import 'sync/workspace_repository.dart';

typedef HistoryLoader = Future<Map<String, dynamic>> Function(
    String subscription);

/// One responsive detail surface for members, packages and operational records.
class RecordDetailsPanel extends StatelessWidget {
  const RecordDetailsPanel(
      {super.key,
      required this.record,
      required this.repository,
      this.photos,
      this.onOperation,
      this.loadHistory,
      this.actions = const []});
  final void Function(String action, CachedRecord record)? onOperation;
  final HistoryLoader? loadHistory;
  final CachedRecord record;
  final WorkspaceRepository repository;
  final MemberPhotos? photos;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final content = SafeArea(
        child: Column(children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 12, 12),
          child: Row(children: [
            Expanded(
                child: Text('${_kindName(record.kind)} details',
                    style: Theme.of(context).textTheme.titleMedium)),
            IconButton(
                tooltip: 'Close details',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(CupertinoIcons.xmark)),
          ])),
      const Divider(height: 1),
      Expanded(
          child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: RecordDetails(
                  record: record,
                  repository: repository,
                  photos: photos,
                  loadHistory: loadHistory,
                  onOperation: onOperation))),
      if (actions.isNotEmpty) ...[
        const Divider(height: 1),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Row(children: [
              Expanded(
                  child: Text('Quick actions',
                      style: Theme.of(context).textTheme.bodySmall)),
              Flexible(
                  flex: 3,
                  child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      alignment: WrapAlignment.end,
                      children: [
                        for (final action in actions)
                          if (action is IconButton && action.tooltip != null)
                            TextButton.icon(
                                onPressed: action.onPressed,
                                icon: action.icon,
                                label: Text(action.tooltip!))
                          else
                            action
                      ])),
            ])),
      ],
    ]));
    if (phone) {
      return Dialog.fullscreen(backgroundColor: scheme.surface, child: content);
    }
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(32),
      child: SizedBox(
          width: 820,
          height: MediaQuery.sizeOf(context).height * .9,
          child: content),
    );
  }
}

String _kindName(String kind) => switch (kind) {
      'members' => 'Member',
      'membership_packages' => 'Package',
      'subscriptions' => 'Membership',
      'invoices' => 'Invoice',
      'payments' => 'Payment',
      'receipts' => 'Receipt',
      'employees' => 'Team member',
      _ => displayLabel(kind),
    };

IconData _kindIcon(String kind) => switch (kind) {
      'members' || 'employees' => CupertinoIcons.person,
      'membership_packages' => CupertinoIcons.cube_box,
      'subscriptions' => CupertinoIcons.calendar,
      'payments' || 'invoices' => CupertinoIcons.creditcard,
      _ => CupertinoIcons.doc_text,
    };

class RecordDetails extends StatelessWidget {
  const RecordDetails(
      {super.key,
      required this.record,
      required this.repository,
      this.photos,
      this.loadHistory,
      this.onOperation});
  final void Function(String action, CachedRecord record)? onOperation;
  final HistoryLoader? loadHistory;
  final MemberPhotos? photos;
  final CachedRecord record;
  final WorkspaceRepository repository;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<CachedRecord>>(
        stream: repository.watchKinds([
          record.kind,
          'members',
          'membership_packages',
          'subscriptions',
          if (record.kind == 'subscriptions') 'subscription_pauses',
          if (repository.access.finances) 'invoices',
          if (repository.access.finances && record.kind == 'members') ...[
            'payments',
            'receipts',
          ],
        ]),
        builder: (context, snapshot) {
          final records = snapshot.data ?? <CachedRecord>[];
          final current = records
                  .where((r) => r.id == record.id && r.kind == record.kind)
                  .firstOrNull ??
              record;
          final m = jsonDecode(current.payload) as Map<String, dynamic>;
          final labels = RecordLabels.lazy(records);
          if (current.kind == 'invoices') {
            return _InvoiceView(
                invoice: current,
                data: m,
                labels: labels,
                access: repository.access,
                liveError: snapshot.hasError,
                onOperation: onOperation);
          }
          final scheme = Theme.of(context).colorScheme;
          final status = current.kind == 'subscriptions'
              ? MembershipStatus(m).status
              : m['status']?.toString();
          final title = labels.title(current.kind, m);
          final currency = m['currency'] as String? ?? 'AED';
          final member = current.kind == 'members';
          final package = current.kind == 'membership_packages';
          String value(String key) {
            final raw = m[key];
            if (key == 'member_number') {
              return memberId(raw).isEmpty
                  ? 'Assigned after sync'
                  : memberId(raw);
            }
            if (key == 'invoice_number') return InvoiceHtml.number(raw);
            if (raw == null || raw.toString().trim().isEmpty) return '';
            if ([
              'joining_date',
              'start_date',
              'due_date',
              'created_at',
              'read_at'
            ].contains(key)) {
              return displayDate(raw);
            }
            if (['access_role', 'method', 'duration_unit'].contains(key)) {
              return displayLabel(raw.toString());
            }
            return raw.toString();
          }

          List<_DetailValue> fields(
                  List<(String, String, IconData)> definitions) =>
              [
                for (final (key, label, icon) in definitions)
                  if (value(key).isNotEmpty)
                    _DetailValue(label, value(key), icon),
              ];
          final contact = fields([
            ('phone', 'Phone number', CupertinoIcons.phone),
            ('email', 'Email address', CupertinoIcons.mail),
            ('address', 'Address', CupertinoIcons.location),
            ('occupation', 'Occupation', CupertinoIcons.briefcase),
          ]);
          final information = fields([
            if (member) ('member_number', 'Member ID', CupertinoIcons.number),
            ('employee_number', 'Employee number', CupertinoIcons.number),
            ('username', 'Username', Icons.alternate_email_rounded),
            ('access_role', 'Access role', Icons.admin_panel_settings_outlined),
            ('joining_date', 'Member since', CupertinoIcons.calendar),
            ('start_date', 'Membership starts', CupertinoIcons.calendar),
            ('due_date', 'Payment due', CupertinoIcons.calendar),
            ('created_at', 'Created on', CupertinoIcons.calendar),
            ('receipt_number', 'Receipt number', CupertinoIcons.doc_text),
            ('invoice_number', 'Invoice number', CupertinoIcons.doc_text),
            ('reference', 'Reference', Icons.tag_outlined),
            ('method', 'Payment method', CupertinoIcons.creditcard),
            ('read_at', 'Read on', CupertinoIcons.envelope_open),
          ]);
          final finalDay =
              DateTime.tryParse(m['end_exclusive']?.toString() ?? '');
          if (finalDay != null) {
            information.add(_DetailValue(
                'Final valid membership day',
                displayDate(finalDay.subtract(const Duration(days: 1))),
                CupertinoIcons.calendar));
          }
          final packageDetails = <_DetailValue>[
            if (m['duration_value'] != null)
              _DetailValue(
                  'Membership duration',
                  '${m['duration_value']} ${displayLabel(m['duration_unit']?.toString() ?? 'days').toLowerCase()}',
                  CupertinoIcons.calendar),
            if (m['allowed_pause_days'] != null)
              _DetailValue('Pause allowance', '${m['allowed_pause_days']} days',
                  CupertinoIcons.pause_circle),
          ];
          final money = <_DetailValue>[
            for (final entry in {
              'price_minor': 'Package price',
              'amount_minor': 'Payment amount',
              'subtotal_minor': 'Subtotal before discount',
              'discount_minor': 'Special discount',
              'total_minor': 'Invoice total',
              'paid_minor': 'Amount collected',
              'credit_minor': 'Applied credit',
            }.entries)
              if (m[entry.key] is int)
                _DetailValue(
                    entry.value,
                    Money.format(m[entry.key] as int, currency),
                    CupertinoIcons.money_dollar_circle),
            if (current.kind == 'invoices' && m['total_minor'] is int)
              _DetailValue(
                  'Balance due',
                  Money.format(
                      m['status'] == 'voided'
                          ? 0
                          : (m['total_minor'] as int) -
                              (m['paid_minor'] as int? ?? 0) -
                              (m['credit_minor'] as int? ?? 0),
                      currency),
                  CupertinoIcons.creditcard),
          ];
          final memberPayments = !member
              ? <String>{}
              : records
                  .where((r) =>
                      r.kind == 'payments' &&
                      labels.lookup(r.kind, r.id)['member_id'] == current.id)
                  .map((r) => r.id)
                  .toSet();
          final related = !member
              ? <CachedRecord>[]
              : records.where((r) {
                  if (!['subscriptions', 'payments', 'invoices', 'receipts']
                      .contains(r.kind)) {
                    return false;
                  }
                  if (!repository.access.finances &&
                      r.kind != 'subscriptions') {
                    return false;
                  }
                  final data = labels.lookup(r.kind, r.id);
                  if (data['deleted_at'] != null ||
                      data['deleted_with_membership'] != null) {
                    return false;
                  }
                  return data['member_id'] == current.id ||
                      (r.kind == 'receipts' &&
                          memberPayments.contains(data['payment_id'])) ||
                      (r.kind == 'receipts' &&
                          m['member_number'] != null &&
                          (data['snapshot'] is Map
                                  ? data['snapshot']['member_number']
                                      ?.toString()
                                  : null) ==
                              m['member_number'].toString());
                }).toList()
            ..sort((a, b) {
              final left = labels.lookup(a.kind, a.id);
              final right = labels.lookup(b.kind, b.id);
              return (right['created_at'] ?? right['start_date'] ?? '')
                  .toString()
                  .compareTo((left['created_at'] ?? left['start_date'] ?? '')
                      .toString());
            });
          final membershipInvoices =
              current.kind == 'subscriptions' && repository.access.finances
                  ? records
                      .where((r) =>
                          r.kind == 'invoices' &&
                          labels.lookup(r.kind, r.id)['subscription_id'] ==
                              current.id)
                      .toList()
                  : const <CachedRecord>[];
          return SingleChildScrollView(
            padding: EdgeInsets.all(
                MediaQuery.sizeOf(context).width < 600 ? 16 : 24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (snapshot.hasError)
                    const Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: ErrorMessage(
                            'Live updates are unavailable. Showing the last available details.')),
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                          width: 64,
                                          height: 64,
                                          decoration: BoxDecoration(
                                              color: scheme.secondaryContainer,
                                              borderRadius:
                                                  BorderRadius.circular(22)),
                                          child: Icon(_kindIcon(current.kind),
                                              size: 30, color: scheme.primary)),
                                      const SizedBox(width: 16),
                                      Expanded(
                                          child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                            Text(_kindName(current.kind),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall),
                                            const SizedBox(height: 4),
                                            SelectableText(title,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .headlineSmall),
                                          ])),
                                    ]),
                                const SizedBox(height: 18),
                                Wrap(spacing: 8, runSpacing: 8, children: [
                                  if (status != null) StatusBadge(status),
                                  StatusBadge(current.syncState,
                                      label: current.syncState == 'synced'
                                          ? 'Up to date'
                                          : null),
                                  if (package &&
                                      repository.access.finances &&
                                      m['price_minor'] is int)
                                    Chip(
                                        label: Text(Money.format(
                                            m['price_minor'] as int,
                                            currency))),
                                ]),
                                if (current.kind == 'subscriptions' &&
                                    MembershipStatus(m)
                                        .countdown
                                        .isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Text(MembershipStatus(m).countdown,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall),
                                ],
                              ]))),
                  if (member)
                    _MemberActivity(
                        member: current,
                        records: related,
                        repository: repository,
                        labels: labels,
                        loadHistory: loadHistory,
                        onOperation: onOperation),
                  if (!member &&
                      repository.access.finances &&
                      onOperation != null)
                    _RecordOperations(
                        record: current,
                        onOperation: onOperation!,
                        access: repository.access,
                        hasPaymentHistory: membershipInvoices.any((r) {
                          final invoice = labels.lookup(r.kind, r.id);
                          return (invoice['paid_minor'] as int? ?? 0) > 0 ||
                              (invoice['credit_minor'] as int? ?? 0) > 0;
                        }),
                        paymentHistoryLoaded: snapshot.hasData &&
                            repository.access
                                .canOpen(WorkspaceSection.payments),
                        hasOpenPause: records.any((r) {
                          if (r.kind != 'subscription_pauses') return false;
                          final p = labels.lookup(r.kind, r.id);
                          return p['subscription_id'] == current.id &&
                              p['resume_date'] == null;
                        })),
                  if (member && photos != null)
                    _DetailSection(
                        title: 'Profile photo',
                        subtitle: 'A familiar face for your front desk.',
                        child: MemberPhotoEditor(
                            photos: photos!, member: current)),
                  if (current.kind == 'subscriptions' &&
                      m['deleted_at'] == null &&
                      repository.access.canOpen(WorkspaceSection.payments))
                    _DetailSection(
                        title: 'Invoices & payments',
                        subtitle:
                            'Membership dates and payment status are separate. Record a payment only after receiving it.',
                        child: Column(children: [
                          if (snapshot.hasError)
                            const Text('Unable to load membership invoices.')
                          else if (!snapshot.hasData)
                            const SkeletonRows(
                                count: 2, label: 'Loading membership invoices')
                          else if (membershipInvoices.isEmpty)
                            const Text('No invoices for this membership yet.'),
                          for (final invoice in membershipInvoices)
                            Builder(builder: (context) {
                              final data =
                                  labels.lookup(invoice.kind, invoice.id);
                              final due = (data['total_minor'] as int? ?? 0) -
                                  (data['paid_minor'] as int? ?? 0) -
                                  (data['credit_minor'] as int? ?? 0);
                              final voided =
                                  ['void', 'voided'].contains(data['status']);
                              final canRecordPayment =
                                  due > 0 && !voided && onOperation != null;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading:
                                          const Icon(CupertinoIcons.doc_text),
                                      onTap: onOperation == null
                                          ? null
                                          : () =>
                                              onOperation!('invoice', invoice),
                                      title: Text(voided
                                          ? 'Invoice voided'
                                          : 'Balance due: ${Money.format(due, data['currency'] as String? ?? 'AED')}'),
                                      subtitle: Text(
                                          'Due ${displayDate(data['due_date'])}'),
                                      trailing: StatusBadge(
                                          data['status']?.toString() ??
                                              'unpaid')),
                                  if (canRecordPayment)
                                    OutlinedButton.icon(
                                      onPressed: invoice.syncState == 'synced'
                                          ? () => onOperation!('pay', invoice)
                                          : null,
                                      icon:
                                          const Icon(CupertinoIcons.creditcard),
                                      label: const Text('Record payment'),
                                    ),
                                ],
                              );
                            }),
                        ])),
                  if (current.kind == 'subscriptions' &&
                      repository.access.canOpen(WorkspaceSection.memberships))
                    _DetailSection(
                        title: 'Membership history',
                        subtitle:
                            'Everything that happened to this membership, oldest first.',
                        child: MembershipHistory(
                            membership: current,
                            pauses: [
                              for (final r in records)
                                if (r.kind == 'subscription_pauses' &&
                                    labels.lookup(
                                            r.kind, r.id)['subscription_id'] ==
                                        current.id)
                                  labels.lookup(r.kind, r.id)
                            ],
                            load: loadHistory)),
                  if (contact.isNotEmpty)
                    _DetailSection(
                        title: 'Contact & personal details',
                        subtitle: 'The essentials, in one place.',
                        child: _DetailGrid(values: contact)),
                  if (packageDetails.isNotEmpty)
                    _DetailSection(
                        title: 'What this membership includes',
                        child: _DetailGrid(values: packageDetails)),
                  if (m['member_id'] != null || m['snapshot'] is Map)
                    _DetailSection(
                        title: 'Member & package',
                        child: _DetailGrid(values: [
                          _DetailValue('Member', labels.member(m),
                              CupertinoIcons.person),
                          _DetailValue('Package', labels.package(m),
                              CupertinoIcons.cube_box),
                        ])),
                  if (information.isNotEmpty)
                    _DetailSection(
                        title: member
                            ? 'Member information'
                            : 'Record information',
                        child: _DetailGrid(values: information)),
                  if (repository.access.finances && money.isNotEmpty)
                    _DetailSection(
                        title: 'Price & payment details',
                        subtitle: 'All amounts in $currency.',
                        child: _DetailGrid(values: money)),
                  for (final (key, heading) in [
                    ('description', 'About this package'),
                    ('notes', 'Notes'),
                    ('discount_reason', 'Discount reason'),
                    ('body', 'Message')
                  ])
                    if (value(key).isNotEmpty)
                      _DetailSection(
                          title: heading,
                          child: SelectableText(value(key),
                              style: Theme.of(context).textTheme.bodyLarge)),
                  if (member &&
                      repository.access.administer &&
                      onOperation != null)
                    _DetailSection(
                        title: 'Delete member',
                        subtitle:
                            'Permanently removes this member and their unpaid memberships. Members with payment history cannot be deleted. Archive them instead.',
                        child: Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                    foregroundColor: scheme.error,
                                    side: BorderSide(color: scheme.error)),
                                onPressed: current.syncState == 'synced'
                                    ? () =>
                                        onOperation!('delete_member', current)
                                    : null,
                                icon: const Icon(CupertinoIcons.trash),
                                label: const Text('Delete member')))),
                ]),
          );
        },
      );
}

class _MemberActivity extends StatefulWidget {
  const _MemberActivity(
      {required this.member,
      required this.records,
      required this.repository,
      required this.labels,
      this.loadHistory,
      this.onOperation});
  final HistoryLoader? loadHistory;
  final CachedRecord member;
  final List<CachedRecord> records;
  final WorkspaceRepository repository;
  final RecordLabels labels;
  final void Function(String, CachedRecord)? onOperation;

  @override
  State<_MemberActivity> createState() => _MemberActivityState();
}

class _MemberActivityState extends State<_MemberActivity> {
  String selected = 'subscriptions';
  @override
  Widget build(BuildContext context) {
    final access = widget.repository.access;
    final finance = access.finances;
    final memberships = access.canOpen(WorkspaceSection.memberships);
    final payments = access.canOpen(WorkspaceSection.payments);
    final sections = <String, String>{
      if (memberships) 'subscriptions': 'Memberships',
      if (payments) ...{
        'payments': 'Payments',
        'invoices': 'Invoices',
      },
      if (access.canOpen(WorkspaceSection.receipts)) 'receipts': 'Receipts',
    };
    if (sections.isEmpty && (!finance || widget.onOperation == null)) {
      return const SizedBox.shrink();
    }
    final active =
        sections.containsKey(selected) ? selected : sections.keys.firstOrNull;
    final records = widget.records.where((r) => r.kind == active).toList();
    final unpaid = widget.records.where((r) {
      if (r.kind != 'invoices' || r.syncState != 'synced') return false;
      final data = jsonDecode(r.payload) as Map;
      return !['void', 'voided'].contains(data['status']) &&
          (data['total_minor'] as int? ?? 0) -
                  (data['paid_minor'] as int? ?? 0) -
                  (data['credit_minor'] as int? ?? 0) >
              0;
    }).toList();
    return _DetailSection(
        title: 'Member activity',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final section in sections.entries)
                ChoiceChip(
                  label: Text(
                      '${section.value} (${widget.records.where((r) => r.kind == section.key).length})'),
                  selected: active == section.key,
                  onSelected: (_) => setState(() => selected = section.key),
                ),
            ]),
            if (finance && widget.onOperation != null) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (memberships)
                  FilledButton.icon(
                    onPressed: widget.member.syncState == 'synced'
                        ? () => widget.onOperation!('subscribe', widget.member)
                        : null,
                    icon: const Icon(CupertinoIcons.add),
                    label: const Text('New membership'),
                  ),
                OutlinedButton.icon(
                  onPressed: () =>
                      widget.onOperation!('whatsapp', widget.member),
                  icon: const Icon(CupertinoIcons.chat_bubble_text),
                  label: const Text('WhatsApp message'),
                ),
                if (payments)
                  OutlinedButton.icon(
                    onPressed: unpaid.isEmpty
                        ? null
                        : () => widget.onOperation!('pay_all', widget.member),
                    icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                    label: const Text('Pay all invoices'),
                  ),
                if (payments)
                  OutlinedButton.icon(
                    onPressed: unpaid.isEmpty
                        ? null
                        : () {
                            if (unpaid.length == 1) {
                              widget.onOperation!('pay', unpaid.single);
                            } else {
                              setState(() => selected = 'invoices');
                            }
                          },
                    icon: const Icon(CupertinoIcons.creditcard),
                    label: const Text('Pay invoice'),
                  ),
              ]),
            ],
            const SizedBox(height: 12),
            if (active != null && records.isEmpty)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text('No ${sections[active]!.toLowerCase()} yet.')),
            for (final item in records)
              Builder(builder: (context) {
                final data = jsonDecode(item.payload) as Map<String, dynamic>;
                final amount = data['amount_minor'] ??
                    data['total_minor'] ??
                    (data['snapshot'] as Map?)?['amount_minor'];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(_kindIcon(item.kind)),
                  title: Text(item.kind == 'subscriptions'
                      ? widget.labels.package(data)
                      : item.kind == 'receipts'
                          ? 'Receipt #${data['receipt_number'] ?? ''}'
                          : _kindName(item.kind)),
                  subtitle: Text([
                    displayDate(data['start_date'] ??
                        data['created_at'] ??
                        data['due_date']),
                    if (finance && amount is int)
                      Money.format(
                          amount, data['currency'] as String? ?? 'AED'),
                  ].where((s) => s.isNotEmpty).join(' · ')),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (data['status'] != null)
                      StatusBadge(item.kind == 'subscriptions'
                          ? MembershipStatus(data).status
                          : data['status'].toString()),
                    const Icon(CupertinoIcons.chevron_right),
                  ]),
                  onTap: () => showDialog<void>(
                      context: context,
                      builder: (_) => RecordDetailsPanel(
                          record: item,
                          repository: widget.repository,
                          loadHistory: widget.loadHistory,
                          onOperation: widget.onOperation)),
                );
              }),
          ],
        ));
  }
}

class _RecordOperations extends StatelessWidget {
  const _RecordOperations(
      {required this.record,
      required this.onOperation,
      required this.access,
      this.hasPaymentHistory = false,
      this.paymentHistoryLoaded = true,
      this.hasOpenPause = false});
  final bool hasOpenPause;
  final GymAccess access;
  final bool hasPaymentHistory;
  final bool paymentHistoryLoaded;
  final CachedRecord record;
  final void Function(String, CachedRecord) onOperation;
  @override
  Widget build(BuildContext context) {
    if (record.kind == 'subscriptions') {
      return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: MembershipActions(
              record: record,
              access: access,
              onAction: onOperation,
              hasPaymentHistory: hasPaymentHistory,
              paymentHistoryLoaded: paymentHistoryLoaded,
              hasOpenPause: hasOpenPause));
    }
    final data = jsonDecode(record.payload) as Map<String, dynamic>;
    final balance = (data['total_minor'] as int? ?? 0) -
        (data['paid_minor'] as int? ?? 0) -
        (data['credit_minor'] as int? ?? 0);
    final actions = <(String, String, IconData)>[
      if (record.kind == 'invoices')
        ('invoice', 'View / print invoice', CupertinoIcons.doc_text),
      if (record.kind == 'invoices' &&
          balance > 0 &&
          !['void', 'voided'].contains(data['status']))
        ('pay', 'Record payment', CupertinoIcons.creditcard),
      if (record.kind == 'receipts')
        ('receipt', 'Open receipt & print', CupertinoIcons.printer),
    ];
    if (actions.isEmpty) return const SizedBox.shrink();
    return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (action, label, icon) in actions)
            OutlinedButton.icon(
                onPressed: record.syncState == 'synced'
                    ? () => onOperation(action, record)
                    : null,
                icon: Icon(icon),
                label: Text(label)),
        ]));
  }
}

class _DetailValue {
  const _DetailValue(this.label, this.value, this.icon);
  final String label, value;
  final IconData icon;
}

class _DetailGrid extends StatelessWidget {
  const _DetailGrid({required this.values});
  final List<_DetailValue> values;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, box) => Wrap(spacing: 24, runSpacing: 24, children: [
            for (final item in values)
              SizedBox(
                  width: box.maxWidth >= 500
                      ? (box.maxWidth - 24) / 2
                      : box.maxWidth,
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(item.icon,
                            size: 21,
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text(item.label,
                                  style: Theme.of(context).textTheme.bodySmall),
                              const SizedBox(height: 4),
                              SelectableText(item.value,
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                            ])),
                      ])),
          ]));
}

class _DetailSection extends StatelessWidget {
  const _DetailSection(
      {required this.title, required this.child, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Card(
          child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleLarge),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(subtitle!,
                          style: Theme.of(context).textTheme.bodySmall)
                    ],
                    const SizedBox(height: 22),
                    child,
                  ]))));
}

/// Invoice-specific detail view: the balance first, then how it adds up,
/// then who and what it is for. Actions sit next to the amount they act on.
class _InvoiceView extends StatelessWidget {
  const _InvoiceView(
      {required this.invoice,
      required this.data,
      required this.labels,
      required this.access,
      required this.liveError,
      this.onOperation});
  final CachedRecord invoice;
  final Map<String, dynamic> data;
  final RecordLabels labels;
  final GymAccess access;
  final bool liveError;
  final void Function(String action, CachedRecord record)? onOperation;

  int _int(String key) => (data[key] as num?)?.toInt() ?? 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final phone = MediaQuery.sizeOf(context).width < 600;
    final currency = data['currency'] as String? ?? 'AED';
    String money(int minor) => Money.format(minor, currency);

    final total = _int('total_minor');
    final paid = _int('paid_minor');
    final credit = _int('credit_minor');
    final tax = _int('tax_minor');
    final discount = _int('discount_minor');
    final subtotal = data['subtotal_minor'] is num
        ? _int('subtotal_minor')
        : total + discount - tax;
    final voided = ['void', 'voided'].contains(data['status']);
    final settled = paid + credit;
    final balance = voided ? 0 : (total - settled).clamp(0, total);
    final progress = total <= 0
        ? (voided ? 0.0 : 1.0)
        : (settled / total).clamp(0.0, 1.0).toDouble();

    final due = DateTime.tryParse(data['due_date']?.toString() ?? '');
    final daysLeft = due == null
        ? null
        : DateUtils.dateOnly(due)
            .difference(DateUtils.dateOnly(DateTime.now()))
            .inDays;
    final overdue = !voided && balance > 0 && daysLeft != null && daysLeft < 0;
    final status = voided
        ? 'voided'
        : balance <= 0
            ? 'paid'
            : overdue
                ? 'overdue'
                : settled > 0
                    ? 'partially_paid'
                    : 'unpaid';
    final accent = statusColor(status, dark: dark);
    String days(int n) => '$n day${n == 1 ? '' : 's'}';
    final (dueIcon, dueText) = voided
        ? (CupertinoIcons.nosign, 'This invoice was voided')
        : balance <= 0
            ? (CupertinoIcons.checkmark_seal, 'Paid in full')
            : daysLeft == null
                ? (CupertinoIcons.calendar, 'No due date')
                : daysLeft < 0
                    ? (
                        CupertinoIcons.exclamationmark_circle,
                        'Overdue by ${days(-daysLeft)} · was due ${displayDate(due)}'
                      )
                    : daysLeft == 0
                        ? (CupertinoIcons.clock, 'Due today')
                        : (
                            CupertinoIcons.calendar,
                            'Due in ${days(daysLeft)} · ${displayDate(due)}'
                          );

    final number = data['invoice_number'] == null
        ? 'Invoice'
        : InvoiceHtml.number(data['invoice_number']);
    final memberName = labels.member(data);
    final packageName = labels.package(data);
    final synced = invoice.syncState == 'synced';
    final canAct = onOperation != null && access.finances;

    final hero = Card(
        child: Padding(
            padding: EdgeInsets.all(phone ? 18 : 24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                            color: accent.withValues(alpha: dark ? .18 : .1),
                            borderRadius: BorderRadius.circular(14)),
                        child: Icon(CupertinoIcons.doc_text,
                            size: 24, color: accent)),
                    const SizedBox(width: 14),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          SelectableText(number,
                              maxLines: 1,
                              style: theme.textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(memberName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium
                                  ?.copyWith(color: scheme.onSurfaceVariant)),
                        ])),
                    const SizedBox(width: 8),
                    StatusBadge(status),
                  ]),
                  const SizedBox(height: 24),
                  Text(
                      voided
                          ? 'Invoice amount'
                          : balance > 0
                              ? 'Balance due'
                              : 'Amount paid',
                      style: theme.textTheme.labelLarge
                          ?.copyWith(color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 4),
                  SelectableText(money(balance > 0 ? balance : total),
                      style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.5,
                          color: overdue ? accent : scheme.onSurface,
                          decoration:
                              voided ? TextDecoration.lineThrough : null)),
                  const SizedBox(height: 16),
                  Semantics(
                      label:
                          '${(progress * 100).round()} percent of the invoice settled',
                      child: ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 8,
                              color: voided
                                  ? scheme.outline
                                  : statusColor(
                                      balance <= 0 ? 'paid' : 'partially_paid',
                                      dark: dark),
                              backgroundColor:
                                  scheme.surfaceContainerHighest))),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                        child: Text(
                            '${money(settled)} of ${money(total)} settled',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant))),
                    Text('${(progress * 100).round()}%',
                        style: theme.textTheme.labelMedium),
                  ]),
                  const SizedBox(height: 16),
                  DecoratedBox(
                      decoration: BoxDecoration(
                          color: accent.withValues(alpha: dark ? .12 : .06),
                          borderRadius: BorderRadius.circular(12)),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          child: Row(children: [
                            Icon(dueIcon, size: 18, color: accent),
                            const SizedBox(width: 10),
                            Expanded(
                                child: Text(dueText,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                        color: accent,
                                        fontWeight: FontWeight.w600))),
                          ]))),
                  if (canAct) ...[
                    const SizedBox(height: 20),
                    _InvoiceActions(
                        phone: phone,
                        enabled: synced,
                        canPay: balance > 0 && !voided,
                        onAction: (action) => onOperation!(action, invoice)),
                    if (!synced) ...[
                      const SizedBox(height: 8),
                      Text('Actions become available once this invoice syncs.',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ],
                ])));

    final discountReason = data['discount_reason']?.toString().trim() ?? '';
    final summary = _InvoiceCard(
        title: 'Amount summary',
        child: Column(children: [
          if (discount > 0 || subtotal != total)
            _AmountRow('Subtotal', money(subtotal)),
          if (discount > 0)
            _AmountRow('Discount', '− ${money(discount)}',
                note: discountReason.isEmpty ? null : discountReason),
          if (tax > 0) _AmountRow('Tax', money(tax)),
          _AmountRow('Invoice total', money(total), strong: true),
          const Divider(height: 24),
          _AmountRow(
              'Payments received', paid > 0 ? '− ${money(paid)}' : money(0)),
          if (credit > 0) _AmountRow('Credit applied', '− ${money(credit)}'),
          const Divider(height: 24),
          _AmountRow('Balance due', money(balance),
              strong: true, color: balance > 0 && !voided ? accent : null),
        ]));

    final subscription =
        labels.lookup('subscriptions', data['subscription_id']);
    final start = displayDate(subscription['start_date']);
    final endExclusive =
        DateTime.tryParse(subscription['end_exclusive']?.toString() ?? '');
    final details = _InvoiceCard(
        title: 'Billing details',
        child: Column(children: [
          _InfoRow(CupertinoIcons.person, 'Billed to', memberName),
          _InfoRow(CupertinoIcons.cube_box, 'Package', packageName),
          if (start.isNotEmpty && endExclusive != null)
            _InfoRow(CupertinoIcons.calendar, 'Membership period',
                '$start – ${displayDate(endExclusive.subtract(const Duration(days: 1)))}'),
          _InfoRow(CupertinoIcons.number, 'Invoice number', number),
          if (displayDate(data['created_at']).isNotEmpty)
            _InfoRow(CupertinoIcons.time, 'Issued on',
                displayDate(data['created_at'])),
          if (due != null)
            _InfoRow(CupertinoIcons.calendar_badge_plus, 'Due date',
                displayDate(due)),
        ]));

    final notes = data['notes']?.toString().trim() ?? '';
    return SingleChildScrollView(
        padding: EdgeInsets.all(phone ? 12 : 24),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (liveError)
            const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: ErrorMessage(
                    'Live updates are unavailable. Showing the last available details.')),
          hero,
          const SizedBox(height: 12),
          LayoutBuilder(
              builder: (context, box) => box.maxWidth >= 680
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          Expanded(child: summary),
                          const SizedBox(width: 12),
                          Expanded(child: details),
                        ])
                  : Column(children: [
                      summary,
                      const SizedBox(height: 12),
                      details,
                    ])),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            _InvoiceCard(
                title: 'Notes',
                child:
                    SelectableText(notes, style: theme.textTheme.bodyMedium)),
          ],
          const SizedBox(height: 8),
        ]));
  }
}

class _InvoiceActions extends StatelessWidget {
  const _InvoiceActions(
      {required this.phone,
      required this.enabled,
      required this.canPay,
      required this.onAction});
  final bool phone, enabled, canPay;
  final void Function(String action) onAction;

  @override
  Widget build(BuildContext context) {
    VoidCallback? run(String action) => enabled ? () => onAction(action) : null;
    final pay = FilledButton.icon(
        onPressed: run('pay'),
        icon: const Icon(CupertinoIcons.creditcard, size: 18),
        label: const Text('Record payment'));
    final view = OutlinedButton.icon(
        onPressed: run('invoice'),
        icon: const Icon(CupertinoIcons.printer, size: 18),
        label: const Text('View / print'));
    final share = OutlinedButton.icon(
        onPressed: run('share_document'),
        icon: const Icon(CupertinoIcons.chat_bubble_text, size: 18),
        label: const Text('WhatsApp'));
    if (phone) {
      // Full-width primary action, secondary actions side by side.
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (canPay) ...[pay, const SizedBox(height: 8)],
        Row(children: [
          Expanded(child: view),
          const SizedBox(width: 8),
          Expanded(child: share),
        ]),
      ]);
    }
    return Wrap(spacing: 8, runSpacing: 8, children: [
      if (canPay) pay,
      view,
      share,
    ]);
  }
}

class _InvoiceCard extends StatelessWidget {
  const _InvoiceCard({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
      margin: EdgeInsets.zero,
      child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            child,
          ])));
}

class _AmountRow extends StatelessWidget {
  const _AmountRow(this.label, this.value,
      {this.strong = false, this.color, this.note});
  final String label, value;
  final bool strong;
  final Color? color;
  final String? note;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style =
        (strong ? theme.textTheme.titleSmall : theme.textTheme.bodyMedium)
            ?.copyWith(
                fontWeight: strong ? FontWeight.w700 : null,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()]);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(label,
                    style: strong
                        ? style
                        : theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
                if (note != null)
                  Text(note!,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic)),
              ])),
          const SizedBox(width: 12),
          SelectableText(value, style: style),
        ]));
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.icon, this.label, this.value);
  final IconData icon;
  final String label, value;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(label,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 2),
                SelectableText(value,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600)),
              ])),
        ]));
  }
}
