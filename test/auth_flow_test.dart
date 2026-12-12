import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:peramman_parcel_app/app.dart';
import 'package:peramman_parcel_app/core/constants/app_routes.dart';
import 'package:peramman_parcel_app/data/models/models.dart';
import 'package:peramman_parcel_app/data/repositories/parcel_repository.dart';
import 'package:peramman_parcel_app/data/services/api_client.dart';
import 'package:peramman_parcel_app/data/services/supabase_auth_service.dart';
import 'package:peramman_parcel_app/screens/admin/admin_dashboard_screen.dart';
import 'package:peramman_parcel_app/screens/collector/collector_screens.dart';
import 'package:peramman_parcel_app/screens/manager/manager_dashboard_screen.dart';
import 'package:peramman_parcel_app/screens/shared/login_screen.dart';
import 'package:peramman_parcel_app/state/app_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSupabaseAuthService extends SupabaseAuthService {
  _FakeSupabaseAuthService({this.active = true});

  bool active;
  bool validSession = false;
  String? token;
  SupabaseAuthResult nextSignInResult =
      const SupabaseAuthResult(errorMessage: 'Invalid login credentials');
  final StreamController<SupabaseSessionEvent> _ctrl =
      StreamController<SupabaseSessionEvent>.broadcast();

  @override
  bool get isActive => active;

  @override
  bool get hasValidSession => validSession;

  @override
  String? get currentAccessToken => validSession ? token : null;

  @override
  Stream<SupabaseSessionEvent> get onAuthStateChange => _ctrl.stream;

  @override
  Future<SupabaseAuthResult> signInWithPassword({
    required String email,
    required String password,
  }) async {
    if (nextSignInResult.isSuccess) {
      validSession = true;
      token = nextSignInResult.accessToken;
    }
    return nextSignInResult;
  }

  @override
  Future<void> signOut() async {
    validSession = false;
    token = null;
    _ctrl.add(const SupabaseSessionEvent(type: SupabaseSessionEventType.signedOut));
  }

  void dispose() {
    _ctrl.close();
  }
}

class _FakeParcelRepository extends ParcelRepository {
  _FakeParcelRepository() : super(ApiClient(baseUrl: 'https://example.test'));

  Future<AuthSessionResult> Function(String loginId, String password, UserRole role)?
      onLogin;
  Future<AuthSessionResult> Function(String loginId, String password, UserRole role)?
      onClaim;
  Future<String?> Function(String loginId, UserRole role)? onResolveEmail;
  Future<AppUser?> Function()? onFetchProfile;

  @override
  Future<AuthSessionResult> login({
    required String loginId,
    required String password,
    required UserRole role,
  }) async {
    if (onLogin != null) {
      return onLogin!(loginId, password, role);
    }
    throw const ApiException('Invalid credentials for selected role.', 401);
  }

  @override
  Future<AuthSessionResult> claimFirstTimePassword({
    required String loginId,
    required String password,
    required UserRole role,
  }) async {
    if (onClaim != null) {
      return onClaim!(loginId, password, role);
    }
    throw const ApiException('Claim failed', 400);
  }

  @override
  Future<String?> resolveLoginEmail({
    required String loginId,
    required UserRole role,
  }) async {
    if (onResolveEmail != null) {
      return onResolveEmail!(loginId, role);
    }
    return null;
  }

  @override
  Future<AppUser?> fetchProfile() async {
    if (onFetchProfile != null) {
      return onFetchProfile!();
    }
    return null;
  }

  @override
  Future<SyncSnapshot> fetchInitialSync() async {
    return const SyncSnapshot(
      branches: [],
      users: [],
      shops: [],
      hubs: [],
      receivers: [],
      pricing: null,
      messageTemplates: [],
      parcels: [],
      notifications: [],
    );
  }
}

AppUser _userForRole(UserRole role) => switch (role) {
      UserRole.admin => const AppUser(
          id: '1',
          name: 'Peramman Admin',
          role: UserRole.admin,
          loginId: 'admin@peramman.com',
          email: 'admin@peramman.com',
          phone: '+91 98421 00100',
        ),
      UserRole.manager => const AppUser(
          id: '2',
          name: 'Karthik R.',
          role: UserRole.manager,
          loginId: 'M01_karthik',
          email: 'karthik@peramman.com',
          phone: '+91 98400 22110',
          branchId: '2',
          branchName: 'MPT OFFICE',
        ),
      UserRole.collector => const AppUser(
          id: '3',
          name: 'Aravind S.',
          role: UserRole.collector,
          loginId: 'COL-M01-04',
          email: 'aravind@peramman.com',
          phone: '+91 98421 77650',
          branchId: '2',
          branchName: 'MPT OFFICE',
          parentManagerId: '2',
          parentManagerName: 'Karthik R.',
        ),
    };

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Valid login via FastAPI fallback authenticates even when Supabase fails',
      () async {
    final supa = _FakeSupabaseAuthService(active: true);
    final repo = _FakeParcelRepository();
    repo.onLogin = (loginId, password, role) async {
      const tok = 'hmac_payload.hmac_sig';
      repo.setToken(tok);
      return AuthSessionResult(
        user: _userForRole(role),
        token: tok,
      );
    };

    final state = AppState(
      apiClient: repo.apiClient,
      repository: repo,
      authService: supa,
    );

    final ok = await state.login(
      role: UserRole.manager,
      loginId: 'M01_karthik',
      password: 'ValidPassword123',
    );

    expect(ok, isTrue);
    expect(state.isAuthenticated, isTrue);
    expect(state.currentRole, UserRole.manager);
    expect(state.errorMessage, isNull);
    supa.dispose();
  });

  test('Empty fields, 401 wrong password, and API unavailable show distinct errors',
      () async {
    final supa = _FakeSupabaseAuthService(active: false);
    final repo = _FakeParcelRepository();
    final state = AppState(
      apiClient: repo.apiClient,
      repository: repo,
      authService: supa,
    );

    expect(
      await state.login(role: UserRole.admin, loginId: '   ', password: ''),
      isFalse,
    );
    expect(state.errorMessage, 'Please enter your Login ID and Password.');

    repo.onLogin = (_, __, ___) async =>
        throw const ApiException('Incorrect password. Please try again.', 401);
    expect(
      await state.login(
          role: UserRole.admin, loginId: 'admin@peramman.com', password: 'bad'),
      isFalse,
    );
    expect(state.errorMessage, 'Incorrect password. Please try again.');
    expect(state.isAuthenticated, isFalse);

    repo.onLogin = (_, __, ___) async => throw const ApiConnectionException(
          'Server timed out. Please check your connection and try again.',
          isTimeout: true,
        );
    expect(
      await state.login(
          role: UserRole.admin, loginId: 'admin@peramman.com', password: 'ok'),
      isFalse,
    );
    expect(state.errorMessage, contains('timed out'));
    expect(state.isAuthenticated, isFalse);
    supa.dispose();
  });

  test('Expired or invalid persisted token is cleared during restoreSession',
      () async {
    SharedPreferences.setMockInitialValues({
      'pps_remember_me': true,
      'pps_token': 'expired.token',
      'pps_login_id': 'admin@peramman.com',
      'pps_role': 'admin',
    });

    final supa = _FakeSupabaseAuthService(active: false);
    final repo = _FakeParcelRepository()
      ..onFetchProfile = () async =>
          throw const ApiException('Unauthorized: Invalid or expired session token.', 401);

    final state = AppState(
      apiClient: repo.apiClient,
      repository: repo,
      authService: supa,
    );

    await state.restoreSession();
    expect(state.isAuthenticated, isFalse);
    expect(state.currentUser, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('pps_token'), isNull);
    supa.dispose();
  });

  test('First-time password setup triggers claim flow and authenticates',
      () async {
    final supa = _FakeSupabaseAuthService(active: false);
    final repo = _FakeParcelRepository();
    repo.onLogin = (_, __, ___) async => throw const ApiException(
          'First-time password setup required. Claim a password via POST /api/v1/auth/claim-password.',
          403,
        );
    repo.onClaim = (loginId, password, role) async {
      const tok = 'claimed_payload.sig';
      repo.setToken(tok);
      return AuthSessionResult(
        user: _userForRole(role),
        token: tok,
      );
    };

    final state = AppState(
      apiClient: repo.apiClient,
      repository: repo,
      authService: supa,
    );

    final ok = await state.login(
      role: UserRole.admin,
      loginId: 'admin@peramman.com',
      password: 'Peramman@123',
    );
    expect(ok, isFalse);
    expect(state.requiresPasswordSetup, isTrue);

    final claimed = await state.claimFirstTimePassword(
      role: UserRole.admin,
      loginId: 'admin@peramman.com',
      password: 'Peramman@123',
    );
    expect(claimed, isTrue);
    expect(state.isAuthenticated, isTrue);
    expect(state.requiresPasswordSetup, isFalse);
    supa.dispose();
  });

  testWidgets(
      'Login navigates to role dashboard without bouncing back to LoginScreen',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final role in UserRole.values) {
      final supa = _FakeSupabaseAuthService(active: true);
      final repo = _FakeParcelRepository();
      repo.onLogin = (loginId, password, reqRole) async {
        repo.setToken('hmac_payload.hmac_sig');
        return AuthSessionResult(
          user: _userForRole(reqRole),
          token: 'hmac_payload.hmac_sig',
        );
      };

      final state = AppState(
        apiClient: repo.apiClient,
        repository: repo,
        authService: supa,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          key: ValueKey('provider_$role'),
          value: state,
          child: PerammanParcelApp(key: ValueKey('app_$role')),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Get Started on SplashScreen -> LoginScreen
      await tester.ensureVisible(find.text('Get Started'));
      await tester.tap(find.text('Get Started'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);

      if (role != UserRole.admin) {
        await tester.tap(find.text(role.label));
        await tester.pumpAndSettle();
      }

      await tester.ensureVisible(find.text('Login as ${role.label}'));
      await tester.tap(find.text('Login as ${role.label}'));
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsNothing);
      switch (role) {
        case UserRole.admin:
          expect(find.byType(AdminDashboardScreen), findsOneWidget);
        case UserRole.manager:
          expect(find.byType(ManagerDashboardScreen), findsOneWidget);
        case UserRole.collector:
          expect(find.byType(CollectorDashboardScreen), findsOneWidget);
      }

      await state.logout();
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      state.dispose();
      supa.dispose();
    }
  });

  testWidgets('Authenticated session on restart opens directly on role dashboard',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({
      'pps_remember_me': true,
      'pps_token': 'valid.hmac.token',
    });

    final supa = _FakeSupabaseAuthService(active: false);
    final repo = _FakeParcelRepository()
      ..onFetchProfile = () async => _userForRole(UserRole.collector);

    final state = AppState(
      apiClient: repo.apiClient,
      repository: repo,
      authService: supa,
    );
    addTearDown(state.dispose);
    addTearDown(supa.dispose);
    await state.restoreSession();
    expect(state.isAuthenticated, isTrue);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const PerammanParcelApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CollectorDashboardScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);

    // Protected route check
    final nav = Navigator.of(tester.element(find.byType(CollectorDashboardScreen)));
    nav.pushNamed(AppRoutes.adminDashboard);
    await tester.pumpAndSettle();
    expect(find.byType(AdminDashboardScreen), findsNothing);
    expect(find.byType(CollectorDashboardScreen), findsOneWidget);
  });
}
