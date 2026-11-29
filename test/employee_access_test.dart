import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_saas/core/database/database.dart';
import 'package:gym_saas/core/operation_dialogs.dart';
import 'package:gym_saas/core/sync/sync_engine.dart';
import 'package:gym_saas/core/sync/workspace_repository.dart';
import 'package:gym_saas/core/theme.dart';
import 'package:gym_saas/features/auth/data/auth_repository.dart';
import 'package:gym_saas/features/auth/domain/access.dart';
import 'package:gym_saas/features/auth/presentation/login_page.dart';
import 'package:gym_saas/features/employees/employee_access.dart';
import 'package:gym_saas/features/subscriptions/data/operations_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LoginCapture implements AuthRepository {
  String? identifier, password;
  @override
  Future<void> signIn(String email, String password) async {
    identifier = email;
    this.password = password;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final invite in [false, true]) {
    testWidgets(
        '${invite ? 'Invite team member' : 'Employee access'} filters roles and updates permissions',
        (tester) async {
      final db = GymDatabase.forTesting(NativeDatabase.memory());
      final client = (await tester.runAsync(() async => SupabaseClient(
          'https://example.test', 'test-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false))))!;
      final repo = WorkspaceRepository(
          db,
          const GymAccess(
              gymId: 'g',
              userId: 'u',
              name: 'A',
              gymName: 'G',
              role: GymRole.owner));
      final sync = SyncEngine(repo, client, autoStart: false);
      addTearDown(() => tester.runAsync(() async {
            await sync.close();
            await client.dispose();
            await db.close();
          }));
      await tester.pumpWidget(MultiRepositoryProvider(
        providers: [
          RepositoryProvider.value(value: repo),
          RepositoryProvider.value(value: client),
          RepositoryProvider.value(value: sync),
          RepositoryProvider<OperationsRepository>.value(
              value: SupabaseOperationsRepository(client, 'g')),
        ],
        child: MaterialApp(
          home: Scaffold(body: Builder(builder: (context) {
            return TextButton(
              onPressed: () => invite
                  ? showServerOperation(context, 'invite')
                  : showEmployeeAccess(
                      context,
                      const CachedRecord(
                        scope: 'g',
                        kind: 'employees',
                        id: 'employee',
                        payload: '{"access_role":"manager","employee_number":1,'
                            '"access_options":{"discounts":false}}',
                        version: 1,
                        syncState: 'synced',
                      )),
              child: const Text('Open'),
            );
          })),
        ),
      ));
      await tester.runAsync(() async {
        await db.select(db.cachedRecords).get();
        await tester.tap(find.text('Open'));
      });
      await tester.pumpAndSettle();

      Future<void> search(String query) async {
        final field = find.byType(EmployeeRoleField);
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        final picker = find.byType(AlertDialog).last;
        await tester.enterText(
            find.descendant(of: picker, matching: find.byType(TextField)),
            query);
        await tester.pump();
      }

      final discounts = find.widgetWithText(
          CheckboxListTile, employeeOptionLabels['discounts']!);
      if (!invite) {
        await search('MAN');
        await tester.tap(find.text('Manager').last);
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(discounts).value, isFalse);
      }
      await search('owner');
      expect(find.text('No matching options'), findsOneWidget);
      final picker = find.byType(AlertDialog).last;
      await tester.enterText(
          find.descendant(of: picker, matching: find.byType(TextField)), 'AdM');
      await tester.pump();
      await tester.tap(find.text('Admin').last);
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<EmployeeRoleSummary>(find.byType(EmployeeRoleSummary))
              .role,
          GymRole.admin);
      expect(tester.widget<CheckboxListTile>(discounts).value, isTrue);
      await tester.ensureVisible(find.text('Manual'));
      await tester.tap(find.text('Manual'));
      await tester.pumpAndSettle();
      final payments = find.widgetWithText(CheckboxListTile, 'Payments');
      expect(tester.widget<CheckboxListTile>(payments).value, isTrue);
      await tester.ensureVisible(payments);
      await tester.tap(payments);
      await tester.pumpAndSettle();
      final sections = tester
          .widget<EmployeeSectionFields>(find.byType(EmployeeSectionFields));
      expect(sections.options['section_payments'], isFalse);
      await tester.ensureVisible(find.text('Automatic'));
      await tester.tap(find.text('Automatic'));
      await tester.pumpAndSettle();
      expect(sections.options.containsKey('section_payments'), isFalse);
      await tester.tap(find.text(invite ? 'Close' : 'Cancel'));
      await tester.pumpAndSettle();
    });
  }

  test('Manual sections control navigation and have a safe landing page', () {
    final access = GymAccess(
      gymId: 'g',
      userId: 'u',
      name: '',
      gymName: '',
      role: GymRole.manager,
      options: {
        for (final section in WorkspaceSection.values)
          section.option: section == WorkspaceSection.payments,
      },
    );
    expect(access.workspaceHome, '/payments');
    expect(access.allows('/members'), isFalse);
    expect(access.allows('/reports'), isFalse);
    expect(access.allows('/payments'), isTrue);
    expect(access.permissionKey, isNot('1111'));
    access.options['section_payments'] = false;
    expect(access.workspaceHome, '/workspace-empty');
  });

  test('Custom options restrict a role without expanding it', () {
    const restricted = GymAccess(
        gymId: 'g',
        userId: 'u',
        name: 'A',
        gymName: 'G',
        role: GymRole.manager,
        options: {'operations': false, 'administration': true});
    expect(restricted.finances, false);
    expect(restricted.editMembers, false);
    expect(restricted.canDiscount, false);
    expect(restricted.administer, false);
    expect(restricted.allows('/subscriptions'), false);
    const readOnly = GymAccess(
        gymId: 'g',
        userId: 'u',
        name: 'A',
        gymName: 'G',
        role: GymRole.receptionist,
        options: {'edit_members': false, 'discounts': true});
    expect(readOnly.finances, true);
    expect(readOnly.editMembers, false);
    expect(readOnly.canDiscount, false);
  });
  testWidgets('Employees can submit a username or employee ID with a password',
      (tester) async {
    final repository = LoginCapture();
    await tester.pumpWidget(MaterialApp(
        theme: GymTheme.light, home: LoginPage(repository: repository)));
    for (final identifier in ['trainer.one', 'EMP-42']) {
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Email, employee ID or username'),
          identifier);
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'), 'employee-password');
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(repository.identifier, identifier);
      expect(repository.password, 'employee-password');
      expect(find.text('Enter a valid email address'), findsNothing);
    }
  });
}
