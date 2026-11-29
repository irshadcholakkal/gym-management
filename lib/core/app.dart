import 'dart:async';

import 'package:flutter/material.dart';
import 'loading_skeleton.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/data/auth_repository.dart';
import '../features/auth/data/auth_callback.dart';
import '../features/auth/presentation/login_page.dart';
import '../features/auth/presentation/session_cubit.dart';
import '../features/auth/presentation/signup_page.dart';
import '../features/auth/presentation/gym_setup_page.dart';
import 'theme.dart';
import 'navigation.dart';
import 'workspace.dart';

class GymProApp extends StatefulWidget {
  const GymProApp(
      {super.key,
      this.client,
      this.repository,
      this.loginMessage,
      this.passwordSetupCallback});
  final AuthCallback? passwordSetupCallback;
  final String? loginMessage;
  final SupabaseClient? client;
  final AuthRepository? repository;
  @override
  State<GymProApp> createState() => _GymProAppState();
}

class _GymProAppState extends State<GymProApp> with WidgetsBindingObserver {
  SessionCubit? _session;
  AuthRepository? _auth;
  StreamSubscription<SessionState>? _subscription;
  final _refresh = RouterRefresh();
  final _appearance = ThemePreference();
  late final GoRouter _router;
  String? _pendingNotification;
  AuthCallback? _passwordSetupCallback;
  @override
  void initState() {
    super.initState();
    _passwordSetupCallback = widget.passwordSetupCallback;
    unawaited(_appearance.restore());
    // Semantics are intentionally NOT forced globally. Forcing them used to
    // intercept iOS Safari taps with accessibility DOM nodes, so the on-screen
    // keyboard never appeared for text fields, and it built the accessibility
    // tree for every user. Flutter enables semantics automatically when a
    // screen reader such as VoiceOver is detected.
    WidgetsBinding.instance.addObserver(this);
    if (widget.client != null) {
      _auth = widget.repository ?? SupabaseAuthRepository(widget.client!);
      _session = SessionCubit(_auth!);
      _subscription = _session!.stream.listen((_) => _refresh.refresh());
    }
    _router = GoRouter(
      initialLocation: '/',
      refreshListenable: _refresh,
      redirect: (context, state) {
        if (_session == null) {
          return state.uri.path == '/setup' ? null : '/setup';
        }
        final session = _session!.state, path = state.uri.path;
        if (_passwordSetupCallback != null) {
          return path == '/recovery'
              ? null
              : Uri(path: '/recovery', queryParameters: {
                  'token_hash': _passwordSetupCallback!.passwordToken!,
                  'type': _passwordSetupCallback!.parameters['type']!,
                }).toString();
        }
        if (session.status != SessionStatus.signedIn &&
            path == '/notifications' &&
            state.uri.queryParameters.containsKey('notification')) {
          _pendingNotification = state.uri.toString();
        }
        if (session.status == SessionStatus.loading) {
          return path == '/loading' ? null : '/loading';
        }
        if (session.status == SessionStatus.recovery) {
          return path == '/recovery' ? null : '/recovery';
        }
        if (session.status == SessionStatus.needsGym) {
          return path == '/onboarding' ? null : '/onboarding';
        }
        if (session.status == SessionStatus.denied) {
          return path == '/access' ? null : '/access';
        }
        if (session.status != SessionStatus.signedIn) {
          return path == '/login' || path == '/register' ? null : '/login';
        }
        if ([
          '/loading',
          '/login',
          '/register',
          '/setup',
          '/access',
          '/onboarding',
        ].contains(path)) {
          final pending = _pendingNotification;
          _pendingNotification = null;
          final access = session.access!;
          return pending != null && access.allows(Uri.parse(pending).path)
              ? pending
              : access.workspaceHome;
        }
        final access = session.access!;
        if (!access.allows(path) ||
            path == '/workspace-empty' && access.workspaceHome != path) {
          return access.workspaceHome;
        }
        return null;
      },
      routes: [
        GoRoute(
          path: '/onboarding',
          builder: (_, _) => GymSetupPage(
            repository: _auth!,
            onComplete: _session!.restore,
            onSignOut: _session!.signOut,
          ),
        ),
        GoRoute(path: '/setup', builder: (_, _) => const SetupPage()),
        GoRoute(
          path: '/loading',
          builder: (_, _) => const SessionLoadingScreen(),
        ),
        GoRoute(
          path: '/login',
          builder: (context, state) => LoginPage(
            repository: _auth!,
            initialMessage: state.uri.queryParameters['password'] == 'saved'
                ? 'Your password is saved. Sign in with your email, employee ID or username.'
                : widget.loginMessage,
            initialReset: widget.loginMessage != null,
            onCreateAccount: () => context.navigateTo('/register'),
          ),
        ),
        GoRoute(
          path: '/register',
          builder: (context, _) => SignupPage(
            repository: _auth!,
            onSignIn: () => context.go('/login'),
          ),
        ),
        GoRoute(
          path: '/recovery',
          builder: (_, _) => LoginPage(
            repository: _auth!,
            recoveryClient: widget.client,
            passwordSetupCallback: _passwordSetupCallback,
            onPasswordSaved: () {
              _passwordSetupCallback = null;
              _router.go('/login?password=saved');
            },
          ),
        ),
        GoRoute(
          path: '/access',
          builder: (_, _) => Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_session!.state.message ?? 'Access unavailable'),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _session!.restore,
                      child: const Text('Verify access again'),
                    ),
                    TextButton(
                      onPressed: _session!.signOut,
                      child: const Text('Sign out'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        ShellRoute(
          builder: (_, state, child) => Workspace(
            key: ValueKey(
              '${_session!.state.access!.gymId}:${_session!.state.access!.userId}:${_session!.state.access!.role.name}:${_session!.state.access!.permissionKey}',
            ),
            access: _session!.state.access!,
            client: widget.client!,
            session: _session!,
            path: state.uri.path,
            child: child,
          ),
          routes: [
            GoRoute(
              path: '/',
              pageBuilder: (_, state) => NoTransitionPage<void>(
                key: state.pageKey,
                child: const WorkspaceContent(path: '/', queryParameters: {}),
              ),
              routes: [
                for (final path in [
                  '/members',
                  '/packages',
                  '/subscriptions',
                  '/payments',
                  '/receipts',
                  '/reports',
                  '/employees',
                  '/notifications',
                  '/settings',
                  '/sync',
                  '/workspace-empty',
                ])
                  GoRoute(
                    path: path.substring(1),
                    pageBuilder: (_, state) => NoTransitionPage<void>(
                      key: state.pageKey,
                      child: WorkspaceContent(
                        path: path,
                        queryParameters: state.uri.queryParameters,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
      errorBuilder: (context, state) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => context.go('/'),
            child: const Text('Page not found. Go to dashboard'),
          ),
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_session?.restore());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    _router.dispose();
    _refresh.dispose();
    _appearance.dispose();
    _session?.close();
    unawaited(_auth?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _appearance,
        builder: (context, _) => ThemeScope(
            preference: _appearance,
            child: MaterialApp.router(
              title: 'GymPro UAE',
              debugShowCheckedModeBanner: false,
              theme: GymTheme.light,
              darkTheme: GymTheme.dark,
              themeMode: _appearance.mode,
              builder: (context, child) =>
                  MediaQuery.sizeOf(context).width < 600
                      ? Theme(
                          data: GymTheme.compact(Theme.of(context)),
                          child: child ?? const SizedBox.shrink())
                      : child ?? const SizedBox.shrink(),
              routerConfig: _router,
            )),
      );
}

class RouterRefresh extends ChangeNotifier {
  void refresh() => notifyListeners();
}

class SetupPage extends StatelessWidget {
  const SetupPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(actions: const [ThemeSwitcher(), SizedBox(width: 12)]),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 580),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.fitness_center_rounded,
                        color: GymTheme.sage,
                        size: 44,
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'Welcome to GymPro UAE',
                        style: Theme.of(context).textTheme.headlineLarge,
                      ),
                      const SizedBox(height: 12),
                      const Text('Connect your gym’s secure workspace'),
                      const SizedBox(height: 24),
                      const Text(
                        'Apply the Supabase migrations, provision your owner account, then run the app with your project URL and public anonymous key.',
                      ),
                      const SizedBox(height: 20),
                      const SelectableText(
                        'flutter run -d chrome\n  --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co\n  --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLIC_KEY',
                        style: TextStyle(fontFamily: 'monospace', fontSize: 12),
                      ),
                      const SizedBox(height: 24),
                      const Text(
                        'See README.md for setup and verification status. Real gym data appears after authentication; no sample financial records are created.',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
