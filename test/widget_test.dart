import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_saas/core/app.dart';
import 'package:gym_saas/core/loading_skeleton.dart';

void main() {
  testWidgets('Session loading honors reduced motion on a small screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> showLoading({required bool reduceMotion}) =>
        tester.pumpWidget(MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
          home: const SessionLoadingScreen(),
        ));

    await showLoading(reduceMotion: false);
    expect(find.byType(ShaderMask), findsOneWidget);
    await showLoading(reduceMotion: true);
    await tester.pumpAndSettle();
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.byType(SkeletonBlock), findsNWidgets(5));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Missing configuration gives actionable setup without fake data',
    (tester) async {
      await tester.pumpWidget(const GymProApp());
      await tester.pumpAndSettle();
      expect(find.text('Welcome to GymPro UAE'), findsOneWidget);
      expect(find.textContaining('SUPABASE_URL'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Setup remains usable at a narrow mobile width', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const GymProApp());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
