import 'package:flutter/cupertino.dart' show CupertinoIcons;
import '../features/employees/employee_access.dart';
import '../features/auth/domain/access.dart';
import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:gym_saas/core/searchable_dropdown.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:uuid/uuid.dart';

import '../features/payments/domain/money.dart';
import '../features/payments/domain/membership_quote.dart';
import '../features/receipts/domain/receipt_pdf.dart';
import '../features/subscriptions/data/operations_repository.dart';
import 'database/database.dart';
import 'sync/sync_engine.dart';
import 'sync/workspace_repository.dart';
import 'operation_error.dart';
import 'error_message.dart';
import 'record_labels.dart';
import '../features/members/member_identity.dart';
import 'calendar_clock_field.dart';
import '../features/subscriptions/domain/pause_plan.dart';

/// Shows the pause allowance, the latest date a pause can run to, and the
/// membership expiry before and after the pause or resume.
class _PauseSummary extends StatelessWidget {
  const _PauseSummary({
    required this.plan,
    required this.action,
    required this.date,
    required this.days,
    required this.administrator,
    required this.today,
  });
  final PausePlan plan;
  final String action;
  final DateTime? date;
  final int? days;
  final bool administrator;
  final DateTime? today;

  String _d(DateTime value) =>
      displayDate(value.toIso8601String().substring(0, 10));

  @override
  Widget build(BuildContext context) {
    final rows = <(IconData, String, String)>[];
    DateTime? current = plan.currentLastDay, updated;
    String? latest, warning, note;
    final start = date, n = days;
    final valid = n != null && n > 0 && n <= plan.remaining;

    if (action == 'pause' && start != null) {
      final maxLast = plan.maxPauseLastDay(start);
      if (maxLast != null) {
        rows.add((
          CupertinoIcons.timer,
          'Maximum allowed',
          '${plan.remaining} days · until ${_d(maxLast)}'
        ));
      }
      if (valid) {
        final last = start.add(Duration(days: n - 1));
        rows.add((
          CupertinoIcons.pause_circle,
          'Paused',
          '${_d(start)} – ${_d(last)} ($n ${n == 1 ? 'day' : 'days'})'
        ));
        rows.add((
          CupertinoIcons.play_circle,
          'Resumes on',
          _d(last.add(const Duration(days: 1)))
        ));
        updated = plan.lastDayAfterPause(n);
        final now = today;
        if (now != null && start.isAfter(now)) {
          note =
              'Scheduled pause. The membership stays active until ${_d(start.subtract(const Duration(days: 1)))} and pauses on ${_d(start)}.';
        } else if (now != null && last.isBefore(now)) {
          note =
              'This pause is already over, so it is recorded as finished and the membership stays active.';
        }
      }
      if (maxLast != null && (!valid || n < plan.remaining)) {
        latest = plan.lastDayAfterPause(plan.remaining) == null
            ? null
            : _d(plan.lastDayAfterPause(plan.remaining)!);
      }
      if (n != null && n > plan.remaining && plan.remaining > 0) {
        warning = 'Only ${plan.remaining} pause days are left.';
      }
      if (current != null && !start.isBefore(plan.endExclusive!)) {
        warning = 'The pause must start on or before ${_d(current)}.';
      }
      if (plan.remaining <= 0) {
        warning = 'All ${plan.allowance} pause days have been used.';
      }
    } else if (action == 'edit_pause') {
      final open = plan.open;
      final pauseStart = PausePlan.day(open?['start_date']);
      if (open != null) {
        rows.add((
          CupertinoIcons.pause_circle,
          today != null && plan.scheduled(today!)
              ? 'Pause starts on'
              : 'Paused since',
          displayDate(open['start_date'])
        ));
      }
      if (plan.openPlannedDays case final planned?) {
        rows.add((CupertinoIcons.clock, 'Current length', '$planned days'));
      }
      if (pauseStart != null && plan.remaining > 0) {
        rows.add((
          CupertinoIcons.timer,
          'Maximum allowed',
          '${plan.remaining} days · until ${_d(pauseStart.add(Duration(days: plan.remaining - 1)))}'
        ));
      }
      if (valid) {
        if (plan.changeOpenPause(n) case final change?) {
          rows.add(
              (CupertinoIcons.play_circle, 'Resumes on', _d(change.resumeOn)));
          updated = change.lastDay;
        }
      }
    } else if (action == 'resume' && start != null) {
      final open = plan.open;
      if (open != null) {
        rows.add((
          CupertinoIcons.pause_circle,
          today != null && plan.scheduled(today!)
              ? 'Pause starts on'
              : 'Paused since',
          displayDate(open['start_date'])
        ));
        if (open['intended_resume_date'] != null) {
          rows.add((
            CupertinoIcons.calendar,
            'Planned resume',
            displayDate(open['intended_resume_date'])
          ));
        }
      }
      if (plan.resume(start, administrator: administrator, today: today)
          case final r?) {
        rows.add((CupertinoIcons.clock, 'Pause days counted', '${r.days}'));
        updated = r.lastDay;
        final now = today;
        if (r.days > 0 && now != null && start.isAfter(now)) {
          if (r.resumeOn == start) {
            note =
                'Resume scheduled. The membership stays paused and resumes by itself on ${_d(start)}.';
          } else {
            warning =
                'Only ${plan.remaining} pause days are available, so the latest resume date is ${_d(r.resumeOn)}.';
          }
        } else if (r.days == 0) {
          note =
              'Resuming on the day the pause starts calls it off. No pause days are used and the expiry goes back to what it was before the pause.';
        } else if (r.resumeOn != start) {
          warning =
              'The pause cannot run past ${_d(r.resumeOn)}, so the membership resumes on that day.';
        }
      }
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final allowance = plan.allowance;
    final shift = current != null && updated != null
        ? updated.difference(current).inDays
        : 0;

    Widget row(IconData icon, String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(child: Text(label, style: muted)),
            const SizedBox(width: 12),
            Flexible(
                flex: 2,
                child: Text(value,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w600))),
          ]),
        );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Allowance: what is left at a glance.
          Row(children: [
            Text('Pause allowance', style: theme.textTheme.titleSmall),
            const Spacer(),
            Text.rich(TextSpan(children: [
              TextSpan(
                  text: '${plan.left}',
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: plan.left > 0 ? scheme.primary : scheme.error)),
              TextSpan(text: ' of $allowance days left', style: muted),
            ])),
          ]),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              minHeight: 6,
              value: allowance <= 0
                  ? 1
                  : (plan.usedWithOpen / allowance).clamp(0, 1).toDouble(),
              backgroundColor: scheme.primary.withValues(alpha: 0.12),
            ),
          ),
          const SizedBox(height: 4),
          Text(
              plan.openDays > 0
                  ? '${plan.used} used in earlier pauses · ${plan.openDays} in the current pause'
                  : '${plan.used} used in earlier pauses',
              style: muted),
          if (rows.isNotEmpty) ...[
            const Divider(height: 24),
            for (final (icon, label, value) in rows) row(icon, label, value),
          ],
          if (current != null) ...[
            const Divider(height: 24),
            // Expiry before and after, so the effect is obvious.
            Row(children: [
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Current expiry', style: muted),
                    const SizedBox(height: 2),
                    Text(_d(current),
                        style: theme.textTheme.bodyLarge?.copyWith(
                            decoration: updated != null
                                ? TextDecoration.lineThrough
                                : null,
                            color: updated != null
                                ? scheme.onSurfaceVariant
                                : null)),
                  ])),
              if (updated != null) ...[
                Icon(CupertinoIcons.arrow_right,
                    size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                      Text('New expiry', style: muted),
                      const SizedBox(height: 2),
                      Text(_d(updated),
                          style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: scheme.primary)),
                      if (shift != 0)
                        Text('${shift > 0 ? '+' : ''}$shift days',
                            style: muted?.copyWith(color: scheme.primary)),
                    ])),
              ],
            ]),
            if (latest != null) ...[
              const SizedBox(height: 8),
              Text(
                  'Using all ${plan.remaining} days would extend it to $latest.',
                  style: muted),
            ],
          ],
          if (note != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.primaryContainer.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(10),
              ),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(CupertinoIcons.info_circle,
                    size: 18, color: scheme.onPrimaryContainer),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(note,
                        style: TextStyle(color: scheme.onPrimaryContainer))),
              ]),
            ),
          ],
          if (warning != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(CupertinoIcons.exclamationmark_triangle,
                    size: 18, color: scheme.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(warning,
                        style: TextStyle(color: scheme.onErrorContainer))),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}

/// Adds calendar months the way PostgreSQL intervals do, clamping the day to
/// the last day of the target month (Jan 31 + 1 month = Feb 28/29).
DateTime _addMonths(DateTime date, int months) {
  final index = date.year * 12 + date.month - 1 + months;
  final year = index ~/ 12, month = index % 12 + 1;
  final lastDay = DateTime.utc(year, month + 1, 0).day;
  return DateTime.utc(year, month, date.day > lastDay ? lastDay : date.day);
}

Future<void> showServerOperation(
  BuildContext context,
  String type, {
  CachedRecord? record,
  String? initialAction,
}) async {
  final parentContext = context;
  final repo = context.read<WorkspaceRepository>(),
      operations = context.read<OperationsRepository>(),
      sync = context.read<SyncEngine>();
  final values = record == null
      ? <String, dynamic>{}
      : jsonDecode(record.payload) as Map<String, dynamic>;
  final renewal = type == 'subscribe' && record?.kind == 'subscriptions';
  final operation =
      Uuid().v4(); // Retained across uncertain retries in this dialog.
  List<CachedRecord> members = [];
  List<CachedRecord> packages = [];
  List<Map> pauses = [];
  Future<List<CachedRecord>> loadSynced(String kind) =>
      (repo.db.select(repo.db.cachedRecords)
            ..where((r) =>
                r.scope.equals(repo.scope) &
                r.kind.equals(kind) &
                r.syncState.equals('synced')))
          .get();

  try {
    if (type != 'invite') members = await loadSynced('members');
    if (type == 'subscribe') {
      packages = await loadSynced('membership_packages');
    }
    if (type == 'transition' && record != null) {
      pauses = [
        for (final r in await loadSynced('subscription_pauses'))
          if ((jsonDecode(r.payload) as Map)['subscription_id'] == record.id)
            jsonDecode(r.payload) as Map
      ];
    }
  } catch (_) {
    if (context.mounted) {
      showErrorMessage(context,
          'Unable to load the records for this form. Check local storage and try again.');
    }
    return;
  }
  if (!context.mounted) return;
  final form = GlobalKey<FormState>();
  final date = TextEditingController(
    text: DateTime.now()
        .toUtc()
        .add(Duration(hours: 4))
        .toIso8601String()
        .substring(0, 10),
  );
  final amount = TextEditingController(),
      reason = TextEditingController(),
      email = TextEditingController(),
      name = TextEditingController(),
      phone = TextEditingController(),
      username = TextEditingController();
  final employeeOptions = <String, bool>{};
  final discount = TextEditingController(text: '0.00'),
      discountReason = TextEditingController(),
      extraDays = TextEditingController(text: '0'),
      pauseDays = TextEditingController();
  final pausePlan = PausePlan(values, pauses);
  final todayText = date.text;
  // Pause: default to all days left. Change pause: the current length.
  String defaultPauseDays(String action) => action == 'edit_pause'
      ? '${pausePlan.openPlannedDays ?? ''}'
      : '${pausePlan.remaining}';
  pauseDays.text = defaultPauseDays(initialAction ?? '');
  // Pending balance of the invoice being paid. The amount field starts with
  // it so a full payment needs no typing; staff can change it for a partial one.
  final outstandingMinor = type == 'pay'
      ? (values['total_minor'] as int? ?? 0) -
          (values['paid_minor'] as int? ?? 0) -
          (values['credit_minor'] as int? ?? 0)
      : 0;
  if (outstandingMinor > 0) {
    amount.text = Money.format(outstandingMinor, '').trim();
  }
  if (renewal) {
    final end = DateTime.tryParse(values['end_exclusive'] as String? ?? '');
    if (end != null && end.isAfter(DateTime.parse(date.text))) {
      date.text = end.toIso8601String().substring(0, 10);
    }
  }
  var role = GymRole.trainer;
  var method = 'cash',
      action = initialAction ??
          (values['status'] == 'paused' || pausePlan.open != null
              ? 'resume'
              : 'pause');
  final today = PausePlan.day(todayText);
  // A scheduled pause (starting later) can be changed or called off too.
  final pauseOpen = values['status'] == 'paused' || pausePlan.open != null;
  String? member = renewal
          ? values['member_id'] as String?
          : record?.kind == 'members'
              ? record!.id
              : null,
      package = renewal ? values['package_id'] as String? : null,
      error;
  var busy = false, attempted = false;
  final associatedMember = members
      .where((r) =>
          r.id ==
          (record?.kind == 'members' ? record?.id : values['member_id']))
      .firstOrNull;
  if (!packages.any(
    (p) =>
        p.id == package && (jsonDecode(p.payload) as Map)['status'] == 'active',
  )) {
    package = null;
  }
  Map selectedPackage() =>
      packages
          .where((p) => p.id == package)
          .map((p) => jsonDecode(p.payload) as Map)
          .firstOrNull ??
      {};
  int discountValue() {
    try {
      return Money.parse(discount.text.trim().isEmpty ? '0' : discount.text);
    } catch (_) {
      return 0;
    }
  }

  int extraDaysValue() => int.tryParse(extraDays.text.trim()) ?? 0;

  /// Mirrors public.membership_end on the server, plus the extra days.
  ({int planDays, DateTime lastDay})? membershipPeriod() {
    final start = DateTime.tryParse(date.text);
    final value = selectedPackage()['duration_value'] as int?;
    if (start == null || value == null || value <= 0) return null;
    final base = DateTime.utc(start.year, start.month, start.day);
    final end = switch (selectedPackage()['duration_unit']) {
      'days' => base.add(Duration(days: value)),
      'weeks' => base.add(Duration(days: 7 * value)),
      'months' => _addMonths(base, value),
      'years' => _addMonths(base, 12 * value),
      _ => null,
    };
    if (end == null) return null;
    return (
      planDays: end.difference(base).inDays,
      lastDay: end.add(Duration(days: extraDaysValue() - 1)),
    );
  }

  MembershipQuote quote() => MembershipQuote(
        priceMinor: selectedPackage()['price_minor'] as int? ?? 0,
        enrollmentFeeMinor:
            selectedPackage()['enrollment_fee_minor'] as int? ?? 0,
        taxBasisPoints: selectedPackage()['tax_basis_points'] as int? ?? 0,
        discountMinor: discountValue(),
      );
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        actionsOverflowButtonSpacing: 8,
        title: Text(
          {
            'subscribe': renewal ? 'Renew membership' : 'Create membership',
            'pay': 'Record payment',
            'transition': 'Manage membership',
            'invite': 'Invite team member',
          }[type]!,
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (associatedMember != null)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(memberNameWithId(
                            jsonDecode(associatedMember.payload) as Map))),
                  Text(
                    type == 'subscribe'
                        ? 'Choose the member, plan and start date. Review the total, then create the membership and its invoice. Payment is recorded separately.'
                        : type == 'pay'
                            ? 'Enter the amount actually received from the member.'
                            : type == 'invite'
                                ? 'Send a secure invitation to join your gym.'
                                : 'Choose the membership action and effective date.',
                  ),
                  SizedBox(height: 16),
                  if (type == 'subscribe') ...[
                    SearchableDropdownFormField<String>(
                      initialValue: member,
                      decoration: InputDecoration(
                          labelText: '1. Member',
                          prefixIcon: Icon(CupertinoIcons.person)),
                      items: [
                        for (final r in members)
                          SearchableOption(
                            value: r.id,
                            label:
                                memberNameWithId(jsonDecode(r.payload) as Map),
                          ),
                      ],
                      onChanged: attempted || renewal
                          ? null
                          : (v) => update(() => member = v),
                      validator: (v) =>
                          v == null ? 'Select a synced member' : null,
                    ),
                    SizedBox(height: 14),
                    SearchableDropdownFormField<String>(
                      initialValue: package,
                      decoration: InputDecoration(
                          labelText: '2. Plan',
                          prefixIcon: Icon(CupertinoIcons.cube_box)),
                      items: [
                        for (final r in packages.where(
                          (p) =>
                              (jsonDecode(p.payload) as Map)['status'] ==
                              'active',
                        ))
                          SearchableOption(
                            value: r.id,
                            label: (jsonDecode(r.payload) as Map)['name']
                                as String,
                          ),
                      ],
                      onChanged:
                          attempted ? null : (v) => update(() => package = v),
                      validator: (v) =>
                          v == null ? 'Select an active synced package' : null,
                    ),
                    SizedBox(height: 14),
                    if (repo.access.canDiscount)
                      ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text('Add a discount (optional)'),
                          children: [
                            TextFormField(
                              controller: discount,
                              autovalidateMode:
                                  AutovalidateMode.onUserInteraction,
                              enabled: !attempted,
                              keyboardType: TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: InputDecoration(
                                labelText:
                                    'Special discount (${selectedPackage()['currency'] ?? 'AED'})',
                                helperText:
                                    'Optional. Applied to the package price before tax.',
                              ),
                              onChanged: (_) => update(() {}),
                              validator: (v) {
                                try {
                                  final value = Money.parse(
                                    v?.trim().isEmpty ?? true ? '0' : v!,
                                  );
                                  return value >
                                          (selectedPackage()['price_minor']
                                                  as int? ??
                                              0)
                                      ? 'Discount cannot exceed the package price'
                                      : null;
                                } catch (_) {
                                  return 'Enter an amount with at most two decimal places';
                                }
                              },
                            ),
                            SizedBox(height: 14),
                            if (discountValue() > 0) ...[
                              TextFormField(
                                controller: discountReason,
                                enabled: !attempted,
                                maxLength: 500,
                                decoration: InputDecoration(
                                    labelText: 'Discount reason',
                                    prefixIcon:
                                        const Icon(CupertinoIcons.doc_text)),
                                validator: (v) => (v?.trim().isEmpty ?? true)
                                    ? 'Enter a reason for this discount'
                                    : null,
                              ),
                              SizedBox(height: 14),
                            ],
                          ]),
                    if (repo.access.canDiscount)
                      ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          initiallyExpanded: extraDaysValue() > 0,
                          title: Text('Add extra days (optional)'),
                          children: [
                            TextFormField(
                              controller: extraDays,
                              autovalidateMode:
                                  AutovalidateMode.onUserInteraction,
                              enabled: !attempted,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: 'Extra days',
                                prefixIcon: const Icon(
                                    CupertinoIcons.calendar_badge_plus),
                                helperText:
                                    'Added on top of the plan. A 60-day plan with 10 extra days expires after 70 days.',
                                helperMaxLines: 2,
                              ),
                              onChanged: (_) => update(() {}),
                              validator: (v) {
                                final text = v?.trim() ?? '';
                                if (text.isEmpty) return null;
                                final days = int.tryParse(text);
                                return days == null || days < 0 || days > 3650
                                    ? 'Enter a whole number from 0 to 3650'
                                    : null;
                              },
                            ),
                            SizedBox(height: 14),
                          ]),
                    if (package != null &&
                        discountValue() <=
                            (selectedPackage()['price_minor'] as int? ?? 0))
                      Container(
                        width: double.infinity,
                        padding: EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color:
                              Theme.of(context).colorScheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Package price: ${Money.format(quote().priceMinor, selectedPackage()['currency'] as String? ?? 'AED')}',
                            ),
                            if (quote().enrollmentFeeMinor > 0)
                              Text(
                                'Enrollment fee: ${Money.format(quote().enrollmentFeeMinor, selectedPackage()['currency'] as String? ?? 'AED')}',
                              ),
                            if (quote().discountMinor > 0)
                              Text(
                                'Special discount: ${Money.format(quote().discountMinor, selectedPackage()['currency'] as String? ?? 'AED')}',
                              ),
                            if (quote().taxMinor > 0)
                              Text(
                                'Tax: ${Money.format(quote().taxMinor, selectedPackage()['currency'] as String? ?? 'AED')}',
                              ),
                            SizedBox(height: 6),
                            Text(
                              'Total due: ${Money.format(quote().totalMinor, selectedPackage()['currency'] as String? ?? 'AED')}',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (membershipPeriod() case final period?) ...[
                              SizedBox(height: 6),
                              Text(extraDaysValue() > 0
                                  ? 'Duration: ${period.planDays} days + ${extraDaysValue()} extra = ${period.planDays + extraDaysValue()} days'
                                  : 'Duration: ${period.planDays} days'),
                              Text(
                                  'Last valid day: ${displayDate(period.lastDay.toIso8601String().substring(0, 10))}'),
                            ],
                          ],
                        ),
                      ),
                    SizedBox(height: 14),
                  ],
                  if (type == 'transition') ...[
                    SearchableDropdownFormField<String>(
                      initialValue: action,
                      decoration: InputDecoration(
                          labelText: 'Action',
                          prefixIcon:
                              const Icon(CupertinoIcons.slider_horizontal_3)),
                      items: [
                        for (final a in [
                          if (pauseOpen) ...[
                            'resume',
                            'edit_pause',
                          ] else if (['active', 'expired']
                              .contains(values['status']))
                            'pause',
                          if (repo.access.administer) ...['extend', 'cancel'],
                        ])
                          SearchableOption(
                            value: a,
                            label: a == 'edit_pause'
                                ? 'Change pause length'
                                : displayLabel(a),
                          ),
                      ],
                      onChanged: attempted || initialAction != null
                          ? null
                          : (v) => update(() {
                                action = v!;
                                pauseDays.text = defaultPauseDays(action);
                                if (action == 'edit_pause') {
                                  date.text = todayText;
                                }
                              }),
                    ),
                  ],
                  if (type == 'subscribe' ||
                      (type == 'transition' &&
                          action != 'cancel' &&
                          action != 'edit_pause')) ...[
                    if (type == 'transition') SizedBox(height: 14),
                    CalendarClockField(
                      controller: date,
                      enabled: !attempted,
                      label: type == 'subscribe'
                          ? '3. Start date'
                          : action == 'pause'
                              ? 'Pause starts on'
                              : action == 'resume'
                                  ? 'Resume on'
                                  : 'Effective date',
                      validator: (v) {
                        final parsed = DateTime.tryParse(v ?? '');
                        if (parsed == null ||
                            parsed.toIso8601String().substring(0, 10) != v) {
                          return 'Enter a valid calendar date';
                        }
                        if (type != 'transition') return null;
                        // A pause may start in the past or the future;
                        // resume and other changes use today or earlier.
                        // Pause and resume may be scheduled for later.
                        if (!['pause', 'resume'].contains(action) &&
                            v!.compareTo(todayText) > 0) {
                          return 'Choose today or an earlier date';
                        }
                        final start = values['start_date']?.toString();
                        if (start != null && v!.compareTo(start) < 0) {
                          return 'This is before the membership started (${displayDate(start)})';
                        }
                        if (!['pause', 'resume'].contains(action) &&
                            v!.compareTo(todayText) < 0 &&
                            !repo.access.administer) {
                          return 'Only an administrator can choose a past date';
                        }
                        if (action == 'pause' &&
                            pausePlan.endExclusive != null &&
                            !parsed.isBefore(pausePlan.endExclusive!)) {
                          return 'The membership has ended by this date';
                        }
                        // Resuming on or before the pause start calls the
                        // pause off (0 days); the summary explains it.
                        return null;
                      },
                    ),
                  ],
                  if (type == 'transition') ...[
                    // Order: what to do, when, for how long, then the
                    // resulting dates right below.
                    if (action == 'pause' || action == 'edit_pause') ...[
                      SizedBox(height: 14),
                      TextFormField(
                        controller: pauseDays,
                        enabled: !attempted &&
                            (action == 'edit_pause' || pausePlan.remaining > 0),
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: action == 'edit_pause'
                              ? 'Total pause length (days)'
                              : 'Pause for (days)',
                          prefixIcon: const Icon(CupertinoIcons.pause_circle),
                          helperText: action == 'edit_pause'
                              ? 'Counted from the day the pause started. Shorten or lengthen it within the allowance.'
                              : 'Use part of the allowance now and the rest later, or all of it at once.',
                          helperMaxLines: 2,
                        ),
                        validator: (v) {
                          final days = int.tryParse(v?.trim() ?? '');
                          if (pausePlan.remaining <= 0 && action == 'pause') {
                            return 'No pause days are left for this membership';
                          }
                          if (days == null || days <= 0) {
                            return 'Enter whole days, at least 1';
                          }
                          if (days > pausePlan.remaining) {
                            return 'Only ${pausePlan.remaining} pause days are left';
                          }
                          return null;
                        },
                      ),
                      if (!attempted && pausePlan.remaining > 0) ...[
                        SizedBox(height: 10),
                        ListenableBuilder(
                          listenable: pauseDays,
                          builder: (context, _) => Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final n in {
                                ...[7, 14, 30]
                                    .where((n) => n < pausePlan.remaining),
                                pausePlan.remaining,
                              })
                                ChoiceChip(
                                  label: Text(n == pausePlan.remaining
                                      ? 'All $n days'
                                      : '$n days'),
                                  selected:
                                      int.tryParse(pauseDays.text.trim()) == n,
                                  onSelected: (_) => pauseDays.text = '$n',
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                    if (['pause', 'resume', 'edit_pause'].contains(action)) ...[
                      SizedBox(height: 14),
                      ListenableBuilder(
                        listenable: Listenable.merge([date, pauseDays]),
                        builder: (context, _) => _PauseSummary(
                          plan: pausePlan,
                          action: action,
                          date: PausePlan.day(date.text),
                          days: int.tryParse(pauseDays.text.trim()),
                          administrator: repo.access.administer,
                          today: today,
                        ),
                      ),
                    ],
                    SizedBox(height: 14),
                    TextFormField(
                      controller: reason,
                      enabled: !attempted,
                      decoration: InputDecoration(
                          labelText: 'Reason',
                          prefixIcon: const Icon(CupertinoIcons.doc_text)),
                      validator: (v) => (v?.trim().isEmpty ?? true)
                          ? 'A reason is required'
                          : null,
                    ),
                    if (action == 'extend') ...[
                      SizedBox(height: 14),
                      TextFormField(
                        controller: amount,
                        enabled: !attempted,
                        decoration: InputDecoration(
                            labelText: 'Extension days',
                            prefixIcon: const Icon(CupertinoIcons.calendar)),
                        validator: (v) => (int.tryParse(v ?? '') ?? 0) <= 0
                            ? 'Enter positive whole days'
                            : null,
                      ),
                    ],
                  ],
                  if (type == 'pay') ...[
                    Text(
                      'Outstanding: ${Money.format(outstandingMinor, values['currency'] as String)}',
                    ),
                    SizedBox(height: 14),
                    TextFormField(
                      controller: amount,
                      enabled: !attempted,
                      keyboardType:
                          TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                          labelText: 'Amount received',
                          helperText: outstandingMinor > 0
                              ? 'Filled with the pending amount. Change it for a partial payment.'
                              : null,
                          helperMaxLines: 2,
                          prefixIcon:
                              const Icon(CupertinoIcons.money_dollar_circle)),
                      validator: (v) {
                        try {
                          if (Money.parse(v ?? '') <= 0) {
                            return 'Amount must be positive';
                          }
                          return null;
                        } catch (_) {
                          return 'Enter an amount with at most two decimals';
                        }
                      },
                    ),
                    SizedBox(height: 14),
                    SearchableDropdownFormField<String>(
                      initialValue: method,
                      decoration: InputDecoration(
                          labelText: 'Payment method',
                          prefixIcon: const Icon(CupertinoIcons.creditcard)),
                      items: [
                        for (final m in [
                          'cash',
                          'bank_transfer',
                          'credit_card',
                          'debit_card',
                          'cheque',
                          'online',
                          'other',
                        ])
                          SearchableOption(
                            value: m,
                            label: displayLabel(m),
                          ),
                      ],
                      onChanged: attempted ? null : (v) => method = v!,
                    ),
                    SizedBox(height: 14),
                    TextFormField(
                      controller: reason,
                      enabled: !attempted,
                      decoration: InputDecoration(
                          labelText: 'Payment reference (optional)',
                          prefixIcon: const Icon(Icons.tag_outlined)),
                    ),
                  ],
                  if (type == 'invite') ...[
                    TextFormField(
                      controller: name,
                      decoration: InputDecoration(
                          labelText: 'Full name',
                          prefixIcon: const Icon(Icons.person_outline_rounded)),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'Enter a name' : null,
                    ),
                    SizedBox(height: 14),
                    TextFormField(
                      controller: email,
                      decoration: InputDecoration(
                          labelText: 'Email',
                          prefixIcon: const Icon(Icons.mail_outline_rounded)),
                      validator: (v) => RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                              .hasMatch(v ?? '')
                          ? null
                          : 'Enter a valid email',
                    ),
                    SizedBox(height: 14),
                    TextFormField(
                      controller: phone,
                      decoration: InputDecoration(
                          labelText: 'Phone (+country code)',
                          prefixIcon: const Icon(Icons.phone_outlined)),
                    ),
                    SizedBox(height: 14),
                    EmployeeRoleField(
                      role: role,
                      onChanged: busy
                          ? null
                          : (value) => update(() {
                                role = value;
                                employeeOptions.removeWhere(
                                    (key, _) => !key.startsWith('section_'));
                              }),
                    ),
                  ],
                  if (type == 'invite') ...[
                    SizedBox(height: 12),
                    EmployeeRoleSummary(role: role),
                    SizedBox(height: 12),
                    EmployeeSectionFields(
                      role: role,
                      options: employeeOptions,
                      enabled: !busy,
                      onChanged: () => update(() {}),
                    ),
                    SizedBox(height: 14),
                    TextFormField(
                        controller: username,
                        autocorrect: false,
                        decoration: InputDecoration(
                            labelText: 'Username (optional)',
                            prefixIcon:
                                const Icon(Icons.alternate_email_rounded)),
                        validator: (value) {
                          final text = (value ?? '').trim().toLowerCase();
                          return text.isEmpty ||
                                  RegExp(r'^[a-z][a-z0-9_.-]{2,31}$')
                                          .hasMatch(text) &&
                                      !text.startsWith('emp-')
                              ? null
                              : 'Use 3-32 characters, starting with a letter; no emp- prefix';
                        }),
                    for (final option in employeeOptionLabels.entries)
                      Builder(builder: (context) {
                        final base = GymAccess(
                            gymId: '',
                            userId: '',
                            name: '',
                            gymName: '',
                            role: role);
                        final available = switch (option.key) {
                          'administration' => base.administer,
                          'discounts' => base.canDiscount &&
                              employeeOptions['operations'] != false,
                          'edit_members' => base.finances &&
                              employeeOptions['operations'] != false,
                          _ => base.finances,
                        };
                        return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(option.value),
                            value: available &&
                                employeeOptions[option.key] != false,
                            onChanged: busy || !available
                                ? null
                                : (value) => update(() =>
                                    employeeOptions[option.key] = value!));
                      }),
                    SizedBox(height: 8),
                    Text(
                        'The employee will receive an email to set their password. They can then sign in with their username, employee ID or email.'),
                  ],
                  if (error != null)
                    Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: Text(
                        error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(dialogContext),
            child: Text('Close'),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (!form.currentState!.validate()) return;
                    update(() {
                      busy = true;
                      attempted = type != 'invite';
                      error = null;
                    });
                    try {
                      Map<String, dynamic>? receipt;
                      switch (type) {
                        case 'subscribe':
                          await operations.subscribe(
                            member!,
                            package!,
                            date.text,
                            operation,
                            discountMinor:
                                repo.access.canDiscount ? discountValue() : 0,
                            discountReason: repo.access.canDiscount
                                ? discountReason.text.trim()
                                : '',
                            extraDays:
                                repo.access.canDiscount ? extraDaysValue() : 0,
                          );
                        case 'transition':
                          await operations.transition(
                            record!.id,
                            record.version,
                            action,
                            date.text,
                            reason.text.trim(),
                            operation,
                            days: action == 'extend'
                                ? int.parse(amount.text)
                                : action == 'pause' || action == 'edit_pause'
                                    ? int.parse(pauseDays.text.trim())
                                    : 0,
                          );
                        case 'pay':
                          final result = await operations.pay(
                            record!.id,
                            Money.parse(amount.text),
                            method,
                            reason.text.trim(),
                            operation,
                          );
                          receipt = Map<String, dynamic>.from(
                            result['receipt'] as Map,
                          );
                        case 'invite':
                          await operations.invite({
                            'full_name': name.text.trim(),
                            'email': email.text.trim().toLowerCase(),
                            'phone': phone.text.trim(),
                            'role': role.name,
                            'username': username.text.trim().toLowerCase(),
                            'access_options': jsonEncode(employeeOptions),
                          });
                      }
                      await sync.sync();
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                      if (type == 'invite' && parentContext.mounted) {
                        ScaffoldMessenger.of(parentContext).showSnackBar(
                          const SnackBar(
                              content: Text(
                            'Employee access saved. New employees receive an invitation. Previously invited employees can sign in or use Forgot password.',
                          )),
                        );
                      }
                      if (receipt != null &&
                          parentContext.mounted &&
                          repo.access.canOpen(WorkspaceSection.receipts)) {
                        final finalized = receipt;
                        await Navigator.of(parentContext).push(
                          MaterialPageRoute<void>(
                            builder: (_) => Scaffold(
                              appBar: AppBar(
                                title: Text(
                                  'Receipt #${finalized['receipt_number']}',
                                ),
                              ),
                              body: PdfPreview(
                                build: (_) => ReceiptPdf.build(finalized),
                              ),
                            ),
                          ),
                        );
                      }
                    } catch (failure) {
                      if (!dialogContext.mounted) return;
                      update(() {
                        busy = false;
                        if (definitiveOperationError(failure) ||
                            failure is StateError) {
                          attempted = false;
                        }
                        error = type == 'transition' &&
                                failure is PostgrestException &&
                                failure.code == '23P01'
                            ? 'This change would run into the member\'s next membership. Shorten the pause, or change the next membership first.'
                            : operationErrorMessage(failure);
                      });
                    }
                  },
            child: Text(
              busy
                  ? (type == 'invite' ? 'Sending…' : 'Saving…')
                  : attempted
                      ? 'Retry request'
                      : {
                          'subscribe': renewal
                              ? 'Renew membership'
                              : 'Create membership',
                          'pay': 'Record payment',
                          'invite': 'Send invitation',
                          'transition': action == 'edit_pause'
                              ? 'Change pause'
                              : '${displayLabel(action)} membership',
                        }[type]!,
            ),
          ),
        ],
      ),
    ),
  );
  await Navigator.of(parentContext, rootNavigator: true).push(route);
  await route.completed;
  for (final c in [
    date,
    amount,
    reason,
    email,
    name,
    phone,
    username,
    discount,
    discountReason,
    extraDays,
    pauseDays,
  ]) {
    c.dispose();
  }
}
