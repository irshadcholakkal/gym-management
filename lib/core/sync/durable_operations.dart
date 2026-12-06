import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/subscriptions/data/operations_repository.dart';
import '../database/database.dart';
import 'workspace_repository.dart';
import '../operation_error.dart';

/// Server-only commands still persist their identity before the first request.
/// This prevents an uncertain collection from becoming a new payment on refresh.
class DurableOperations implements OperationsRepository {
  DurableOperations(this.inner, this.workspace);
  final OperationsRepository inner;
  final WorkspaceRepository workspace;
  @override
  Future<Map<String,dynamic>> planChangeQuote(String subscription,String package) => inner.planChangeQuote(subscription,package);
  @override
  Future<Map<String,dynamic>> applyPlanChange(String subscription,String package,Map<String,dynamic> quote,String reason,String operation) =>
    _command('apply_plan_change',subscription,operation,{'subscription':subscription,'package':package,'quote':quote,'reason':reason},
      (id)=>inner.applyPlanChange(subscription,package,quote,reason,id));
  @override
  Future<void> setMembershipDeleted(String subscription, int version,
          bool deleted, String reason, String operation) =>
      _command(
          'membership_delete',
          subscription,
          operation,
          {
            'subscription': subscription,
            'version': version,
            'delete': deleted,
            'reason': reason
          },
          (id) => inner.setMembershipDeleted(
              subscription, version, deleted, reason, id));
  @override
  Future<void> deleteMember(String member, int version, String operation) =>
      _command(
          'member_delete',
          member,
          operation,
          {'member': member, 'version': version},
          (id) => inner.deleteMember(member, version, id));
  @override
  Future<Map<String, dynamic>> membershipHistory(String subscription) =>
      inner.membershipHistory(subscription);
  @override
  Future<Map<String, dynamic>> memberInvoiceQuote(String member) =>
      inner.memberInvoiceQuote(member);
  @override
  Future<Map<String, dynamic>> payAllInvoices(
          String member,
          List<Map<String, dynamic>> invoices,
          String method,
          String reference,
          String operation) =>
      _command(
          'pay_all',
          member,
          operation,
          {
            'member': member,
            'invoices': invoices,
            'method': method,
            'reference': reference
          },
          (id) =>
              inner.payAllInvoices(member, invoices, method, reference, id));
  Future<T> _command<T>(
    String action,
    String subject,
    String operation,
    Map<String, dynamic> request,
    Future<T> Function(String) send,
  ) async {
    final db = workspace.db,
        kind = 'server:$action',
        payload = jsonEncode(request);
    final id = await db.transaction(() async {
      final previous = await (db.select(db.syncOperations)
            ..where(
              (o) =>
                  o.scope.equals(workspace.scope) &
                  o.kind.equals(kind) &
                  o.recordId.equals(subject),
            ))
          .getSingleOrNull();
      if (previous != null) {
        if (previous.payload != payload) {
          throw StateError(
            'An earlier request for this record is awaiting confirmation. Retry its original details first.',
          );
        }
        return previous.id;
      }
      await db.into(db.syncOperations).insert(
            SyncOperationsCompanion.insert(
              id: operation,
              scope: workspace.scope,
              kind: kind,
              recordId: subject,
              payload: payload,
              expectedVersion: 0,
              state: const Value('confirmation'),
              nextAttempt: DateTime.now().toUtc(),
            ),
          );
      return operation;
    });
    late final T result;
    try {
      result = await send(id);
    } on PostgrestException catch (e) {
      if (definitiveOperationError(e)) {
        await (db.delete(db.syncOperations)
              ..where((o) => o.scope.equals(workspace.scope) & o.id.equals(id)))
            .go();
      }
      rethrow;
    }
    await (db.delete(
      db.syncOperations,
    )..where((o) => o.scope.equals(workspace.scope) & o.id.equals(id)))
        .go();
    return result;
  }

  @override
  Future<void> subscribe(
    String member,
    String package,
    String start,
    String operation, {
    int discountMinor = 0,
    String discountReason = '',
    int extraDays = 0,
  }) =>
      _command(
        'subscribe',
        member,
        operation,
        {
          'member': member,
          'package': package,
          'start': start,
          if (discountMinor != 0 || discountReason.trim().isNotEmpty) ...{
            'discount_minor': discountMinor,
            'discount_reason': discountReason.trim(),
          },
          if (extraDays != 0) 'extra_days': extraDays,
        },
        (id) => inner.subscribe(
          member,
          package,
          start,
          id,
          discountMinor: discountMinor,
          discountReason: discountReason,
          extraDays: extraDays,
        ),
      );
  @override
  Future<Map<String, dynamic>> pay(
    String invoice,
    int amount,
    String method,
    String reference,
    String operation,
  ) =>
      _command(
          'pay',
          invoice,
          operation,
          {
            'invoice': invoice,
            'amount': amount,
            'method': method,
            'reference': reference,
          },
          (id) => inner.pay(invoice, amount, method, reference, id));
  @override
  Future<void> transition(
    String subscription,
    int version,
    String action,
    String date,
    String reason,
    String operation, {
    int days = 0,
  }) =>
      _command(
        'transition',
        subscription,
        operation,
        {
          'subscription': subscription,
          'version': version,
          'action': action,
          'date': date,
          'reason': reason,
          'days': days,
        },
        (id) => inner.transition(
          subscription,
          version,
          action,
          date,
          reason,
          id,
          days: days,
        ),
      );
  @override
  Future<void> changePackage(
    String subscription,
    int version,
    String package,
    String policy,
    String reason,
    String operation,
  ) =>
      _command(
        'change_package',
        subscription,
        operation,
        {
          'subscription': subscription,
          'version': version,
          'package': package,
          'policy': policy,
          'reason': reason,
        },
        (id) => inner.changePackage(
            subscription, version, package, policy, reason, id),
      );
  @override
  Future<void> reversePayment(
    String payment,
    String reason,
    String operation,
  ) =>
      _command(
          'reverse',
          payment,
          operation,
          {
            'payment': payment,
            'reason': reason,
          },
          (id) => inner.reversePayment(payment, reason, id));
  @override
  Future<void> invite(Map<String, String> fields) => inner.invite(fields);
  @override
  Future<void> deactivate(String user) => inner.deactivate(user);
  @override
  Future<void> readNotification(String id) => inner.readNotification(id);
  @override
  Future<Map<String, dynamic>> receipt(String id) => inner.receipt(id);
  @override
  Future<void> registerPush(Map<String, dynamic> subscription) =>
      inner.registerPush(subscription);
  @override
  Future<bool> isConfirmed(String operation) => inner.isConfirmed(operation);
}
