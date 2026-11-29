import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_saas/core/database/database.dart';
import 'package:gym_saas/core/sync/workspace_repository.dart';
import 'package:gym_saas/core/workspace.dart';
import 'package:gym_saas/features/auth/domain/access.dart';
import 'package:gym_saas/features/members/member_photos.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
      'Shell navigation leaves member pages repeatedly and preserves route filters',
      (tester) async {
    final db = GymDatabase.forTesting(NativeDatabase.memory());
    final client = (await tester.runAsync(() async => SupabaseClient(
        'https://example.test', 'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false))))!;
    final repo = WorkspaceRepository(
        db,
        const GymAccess(
            gymId: 'gym',
            userId: 'user',
            name: 'Owner',
            gymName: 'Gym',
            role: GymRole.owner));
    addTearDown(db.close);
    addTearDown(() => tester.runAsync(client.dispose));
    await repo.applyRemoteChanges([
      for (var i = 0; i < 30; i++)
        {
          'kind': 'members',
          'record_id': '$i',
          'payload': {
            'full_name': 'Member $i',
            'phone': '+971501234567',
            'status': i == 29 ? 'archived' : 'active',
            'version': 1
          }
        },
      {
        'kind': 'subscriptions',
        'record_id': 'membership',
        'payload': {
          'member_id': '0',
          'package_snapshot': {'name': 'Monthly plan'},
          'start_date': '2026-01-01',
          'end_exclusive': '2026-02-01',
          'status': 'active',
          'version': 1,
        },
      },
      for (final (id, subscription) in [
        ('matching-invoice', 'membership'),
        ('other-invoice', 'other-membership'),
      ])
        {
          'kind': 'invoices',
          'record_id': id,
          'payload': {
            'member_id': '0',
            'subscription_id': subscription,
            'total_minor': 10000,
            'paid_minor': 0,
            'credit_minor': 0,
            'currency': 'AED',
            'due_date': '2026-01-15',
            'version': 1,
          },
        },
    ], 30);
    final router = GoRouter(routes: [
      ShellRoute(
          builder: (context, state, child) => Scaffold(
                  body: Column(children: [
                Row(children: [
                  TextButton(
                      onPressed: () => context.go('/'),
                      child: const Text('Overview')),
                  TextButton(
                      onPressed: () => context.go('/members'),
                      child: const Text('Members')),
                  TextButton(
                      onPressed: () => context.go('/members?filter=archived'),
                      child: const Text('Archived members')),
                  TextButton(
                      onPressed: () => context.go('/subscriptions'),
                      child: const Text('Memberships')),
                ]),
                Expanded(child: child)
              ])),
          routes: [
            for (final path in ['/', '/members', '/subscriptions', '/payments'])
              GoRoute(
                  path: path,
                  pageBuilder: (_, state) => NoTransitionPage<void>(
                      key: state.pageKey,
                      child: WorkspaceContent(
                          path: path,
                          queryParameters: state.uri.queryParameters)))
          ])
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MultiRepositoryProvider(providers: [
      RepositoryProvider.value(value: repo),
      RepositoryProvider.value(value: MemberPhotos(client, repo)),
    ], child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Members'));
      await tester.pumpAndSettle();
      expect(find.text('30 records - Page 1'), findsOneWidget);
      await tester.tap(find.byTooltip('Next page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Overview'));
      await tester.pumpAndSettle();
      expect(find.text('Registered members'), findsOneWidget);
    }
    await tester.tap(find.text('Archived members'));
    await tester.pumpAndSettle();
    expect(find.text('1 records - Page 1'), findsOneWidget);
    expect(find.text('Member 29'), findsOneWidget);
    await tester.tap(find.text('Memberships'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Member 0'));
    await tester.pumpAndSettle();
    expect(find.text('Membership details'), findsOneWidget);
    await tester.ensureVisible(find.text('View invoices'));
    await tester.tap(find.text('View invoices'));
    await tester.pumpAndSettle();
    expect(find.text('Membership details'), findsNothing);
    expect(find.text('1 records - Page 1'), findsOneWidget);
    expect(find.text('Show all records'), findsOneWidget);
    await tester.tap(find.text('Show all records'));
    await tester.pumpAndSettle();
    expect(find.text('2 records - Page 1'), findsOneWidget);
    await tester.tap(find.text('Overview'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
