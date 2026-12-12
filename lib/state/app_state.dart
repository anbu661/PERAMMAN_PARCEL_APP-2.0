import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../data/models/models.dart';
import '../data/repositories/parcel_repository.dart';
import '../data/seed/initial_seed_data.dart';
import '../data/services/api_client.dart';
import '../data/services/supabase_auth_service.dart';

class QrVerifyResult {
  final bool verified;
  final ParcelModel? parcel;
  final String? errorMessage;

  const QrVerifyResult({
    required this.verified,
    this.parcel,
    this.errorMessage,
  });
}

class AppState extends ChangeNotifier {
  AppState({
    ApiClient? apiClient,
    ParcelRepository? repository,
    SupabaseAuthService? authService,
    this.allowOfflineDemoFallback = false,
  })  : apiClient = apiClient ?? ApiClient(),
        repository = repository ?? ParcelRepository(apiClient ?? ApiClient()),
        authService = authService ?? SupabaseAuthService() {
    _loadInitialData();
    _authSub = this.authService.onAuthStateChange.listen(_handleSupabaseAuth);
  }

  final ApiClient apiClient;
  final ParcelRepository repository;
  final SupabaseAuthService authService;
  final bool allowOfflineDemoFallback;
  StreamSubscription<SupabaseSessionEvent>? _authSub;
  final Map<String, String> _serverIds = {};
  Future<void> _mutationQueue = Future<void>.value();

  AppUser? _currentUser;
  bool _isLoading = false;
  bool _isAuthenticating = false;
  bool _rememberMe = true;
  bool _requiresPasswordSetup = false;
  String? _errorMessage;
  bool _backendConnected = false;

  final List<BranchModel> _branches = [];
  final List<AppUser> _users = [];
  final List<ShopModel> _shops = [];
  final List<HubModel> _hubs = [];
  final List<ReceiverModel> _receivers = [];
  PricingConfigModel _pricing = const PricingConfigModel();
  final List<MessageTemplateModel> _messageTemplates = [];
  final List<ParcelModel> _parcels = [];
  final List<NotificationModel> _notifications = [];

  BranchSetupWizardDraft branchWizard = BranchSetupWizardDraft();
  ParcelDraft parcelDraft = ParcelDraft();
  String? _selectedBranchId;
  String? _selectedManagerId;
  String? _selectedCollectorId;
  String? _selectedParcelId;
  String? _selectedShopId;

  AppUser? get currentUser => _currentUser;
  UserRole? get currentRole => _currentUser?.role;
  bool get isSupabaseEnabled => authService.isActive;
  bool get isAuthenticated =>
      _currentUser != null &&
      _currentUser!.isActive &&
      (authService.hasValidSession ||
          (_backendConnected &&
              repository.token != null &&
              repository.token!.isNotEmpty) ||
          allowOfflineDemoFallback);
  bool get isLoading => _isLoading;
  bool get requiresPasswordSetup => _requiresPasswordSetup;
  String? get errorMessage => _errorMessage;
  bool get backendConnected => _backendConnected;

  List<BranchModel> get branches => List.unmodifiable(_branches);
  List<AppUser> get users => List.unmodifiable(_users);
  List<AppUser> get managers =>
      _users.where((u) => u.role == UserRole.manager).toList(growable: false);
  List<AppUser> get collectors =>
      _users.where((u) => u.role == UserRole.collector).toList(growable: false);
  List<ShopModel> get shops => List.unmodifiable(_shops);
  List<HubModel> get hubs => List.unmodifiable(_hubs);
  List<HubModel> get activeHubs =>
      _hubs.where((h) => h.isActive).toList(growable: false);
  List<ReceiverModel> get receivers => List.unmodifiable(_receivers);
  PricingConfigModel get pricing => _pricing;
  List<MessageTemplateModel> get messageTemplates =>
      List.unmodifiable(_messageTemplates);
  List<ParcelModel> get allParcels => List.unmodifiable(_parcels);

  List<ParcelModel> get visibleParcels {
    final user = _currentUser;
    if (user == null) return const [];
    return switch (user.role) {
      UserRole.admin => List.unmodifiable(_parcels),
      UserRole.manager => _parcels
          .where((p) => p.managerId == user.id || p.branchId == user.branchId)
          .toList(growable: false),
      UserRole.collector =>
        _parcels.where((p) => p.collectorId == user.id).toList(growable: false),
    };
  }

  List<NotificationModel> notificationsForRole(UserRole role) =>
      _notifications.where((n) => n.targetRole == role).toList(growable: false);

  BranchModel get selectedBranch => _branches.firstWhere(
        (b) => b.id == _selectedBranchId,
        orElse: () => _branches.firstWhere(
          (b) => b.code == 'SVK_MPT',
          orElse: () => _branches.first,
        ),
      );

  AppUser get selectedManager => managers.firstWhere(
        (m) => m.id == _selectedManagerId,
        orElse: () => managers.first,
      );

  AppUser get selectedCollector => collectors.firstWhere(
        (c) => c.id == _selectedCollectorId,
        orElse: () => collectors.first,
      );

  ParcelModel get selectedParcel => _parcels.firstWhere(
        (p) => p.id == _selectedParcelId,
        orElse: () => _parcels.first,
      );

  ShopModel? get selectedShop {
    if (_selectedShopId == null) return null;
    for (final s in _shops) {
      if (s.id == _selectedShopId) return s;
    }
    return null;
  }

  void selectBranch(String id) {
    _selectedBranchId = id;
    notifyListeners();
  }

  void selectManager(String id) {
    _selectedManagerId = id;
    notifyListeners();
  }

  void selectCollector(String id) {
    _selectedCollectorId = id;
    notifyListeners();
  }

  void selectParcel(String id) {
    _selectedParcelId = id;
    notifyListeners();
  }

  void selectShop(String? id) {
    _selectedShopId = id;
    notifyListeners();
  }

  List<AppUser> managersForBranch(String branchId) =>
      managers.where((m) => m.branchId == branchId).toList(growable: false);

  List<AppUser> collectorsForManager(String managerId) => collectors
      .where((c) => c.parentManagerId == managerId)
      .toList(growable: false);

  List<AppUser> collectorsForCurrentManager() {
    final user = _currentUser;
    if (user == null) return const [];
    if (user.role == UserRole.admin) return collectors;
    final direct = collectorsForManager(user.id);
    if (direct.isNotEmpty) return direct;
    return collectors
        .where((c) => c.branchId == user.branchId)
        .toList(growable: false);
  }

  /// Returns strictly the shops created by Admin and assigned to [managerId].
  /// Never exposes shops assigned to other managers.
  List<ShopModel> shopsForManager(String managerId) =>
      _shops.where((s) => s.managerId == managerId).toList(growable: false);

  /// Shops available to the currently logged-in user (strictly filtered for Managers).
  List<ShopModel> shopsForCurrentManager() {
    final user = _currentUser;
    if (user == null) return const [];
    if (user.role == UserRole.admin) return List.unmodifiable(_shops);
    return shopsForManager(user.id);
  }

  List<ParcelModel> parcelsForCollector(String collectorId) => _parcels
      .where((p) => p.collectorId == collectorId)
      .toList(growable: false);

  int countShopsForBranch(String branchId) =>
      _shops.where((s) => s.branchId == branchId).length;

  int countCollectorsForBranch(String branchId) =>
      collectors.where((c) => c.branchId == branchId).length;

  String _resolveId(String rawId) => _serverIds[rawId] ?? rawId;

  int? _resolveIntId(String? rawId) {
    if (rawId == null || rawId.isEmpty) return null;
    return int.tryParse(_resolveId(rawId));
  }

  // Serializes optimistic mutations so foreign keys (branch -> manager -> collector)
  // settle in order when syncing to a live backend.
  void _enqueueSync(Future<void> Function() task) {
    if (!_backendConnected) return;
    _mutationQueue = _mutationQueue.then((_) async {
      try {
        await task();
      } catch (e) {
        debugPrint('Backend sync deferred: $e');
      }
    });
  }

  Future<void> syncFromBackend() async {
    if (!_backendConnected || repository.token == null) return;
    try {
      final snapshot = await repository.fetchInitialSync();

      if (snapshot.branches.isNotEmpty) {
        _branches
          ..clear()
          ..addAll(snapshot.branches);
        _selectedBranchId = _branches.first.id;
      }

      if (snapshot.users.isNotEmpty) {
        if (_currentUser?.role == UserRole.admin) {
          _users
            ..clear()
            ..addAll(snapshot.users);
        } else {
          for (final remoteUser in snapshot.users) {
            final idx =
                _users.indexWhere((u) => u.loginId == remoteUser.loginId);
            if (idx != -1) {
              _users[idx] = remoteUser;
            } else {
              _users.add(remoteUser);
            }
          }
        }
      }

      if (snapshot.shops.isNotEmpty) {
        _shops
          ..clear()
          ..addAll(snapshot.shops);
      }
      if (snapshot.hubs.isNotEmpty) {
        _hubs
          ..clear()
          ..addAll(snapshot.hubs);
      }
      if (snapshot.receivers.isNotEmpty) {
        _receivers
          ..clear()
          ..addAll(snapshot.receivers);
      }
      if (snapshot.pricing != null) {
        _pricing = snapshot.pricing!;
      }
      if (snapshot.messageTemplates.isNotEmpty) {
        _messageTemplates
          ..clear()
          ..addAll(snapshot.messageTemplates);
      }

      _parcels
        ..clear()
        ..addAll(snapshot.parcels);
      if (_parcels.isNotEmpty) {
        _selectedParcelId = _parcels.first.id;
      }

      if (snapshot.notifications.isNotEmpty) {
        _notifications
          ..clear()
          ..addAll(snapshot.notifications);
      }
      notifyListeners();
    } on ApiException catch (e) {
      if (e.statusCode == 401) {
        _errorMessage = 'Session expired. Please sign in again.';
        await logout();
      } else {
        debugPrint('Backend initial sync skipped: ${e.message}');
      }
    } catch (e) {
      debugPrint('Backend initial sync skipped: $e');
    }
  }

  void _handleSupabaseAuth(SupabaseSessionEvent event) {
    if (_isAuthenticating) return;
    if (event.type == SupabaseSessionEventType.signedOut) {
      final token = repository.token;
      final isSupabaseJwt = token != null && token.split('.').length == 3;
      if (!isSupabaseJwt && _backendConnected) {
        return;
      }
      final hadSession = _currentUser != null || token != null;
      _currentUser = null;
      _backendConnected = false;
      repository.setToken(null);
      if (hadSession) notifyListeners();
      return;
    }
    if (event.accessToken != null && event.accessToken!.isNotEmpty) {
      repository.setToken(event.accessToken);
      if (_rememberMe) {
        SharedPreferences.getInstance().then(
          (prefs) => prefs.setString('pps_token', event.accessToken!),
        );
      }
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  Future<void> _clearPersistedSession(SharedPreferences prefs) async {
    await prefs.remove('pps_login_id');
    await prefs.remove('pps_role');
    await prefs.remove('pps_token');
    await prefs.remove('pps_remember_me');
  }

  Future<void> restoreSession() async {
    _isAuthenticating = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final rememberMe = prefs.getBool('pps_remember_me') ?? true;
      _rememberMe = rememberMe;
      if (!rememberMe) {
        await authService.signOut();
        await _clearPersistedSession(prefs);
        repository.setToken(null);
        return;
      }

      final supaToken =
          authService.isActive ? authService.currentAccessToken : null;
      final savedToken = prefs.getString('pps_token');
      final candidateToken = (supaToken != null && supaToken.isNotEmpty)
          ? supaToken
          : savedToken;

      if (candidateToken == null || candidateToken.isEmpty) {
        repository.setToken(null);
        return;
      }

      repository.setToken(candidateToken);
      try {
        final profileUser = await repository.fetchProfile();
        if (profileUser != null && profileUser.isActive) {
          _currentUser = profileUser;
          _backendConnected = true;
          await syncFromBackend();
          notifyListeners();
          return;
        }
        await authService.signOut();
        await _clearPersistedSession(prefs);
        repository.setToken(null);
      } on ApiException catch (e) {
        if (e.statusCode == 401 || e.statusCode == 403) {
          await authService.signOut();
          await _clearPersistedSession(prefs);
        }
        repository.setToken(null);
      } catch (_) {
        repository.setToken(null);
      }
    } finally {
      _isAuthenticating = false;
    }
  }

  Future<String?> _resolveEmailForLogin(String trimmed, UserRole role) async {
    if (trimmed.contains('@')) return trimmed;
    return repository.resolveLoginEmail(
      loginId: trimmed,
      role: role,
    );
  }

  /// Returns `true` if Supabase login succeeded, `false` if fallback to
  /// FastAPI `/api/v1/auth/login` should be attempted, or `null` if a terminal
  /// error (inactive account, role mismatch, network/server error) occurred.
  Future<bool?> _loginWithSupabase({
    required UserRole role,
    required String trimmed,
    required String password,
    required bool rememberMe,
  }) async {
    String? email;
    try {
      email = await _resolveEmailForLogin(trimmed, role);
    } on ApiConnectionException catch (e) {
      if (allowOfflineDemoFallback) {
        return false;
      }
      _errorMessage = e.message;
      return null;
    } on ApiException catch (e) {
      if (allowOfflineDemoFallback) {
        return false;
      }
      if (e.statusCode == 404) {
        return false;
      }
      _errorMessage = e.message;
      return null;
    }
    if (email == null || email.isEmpty) {
      return false;
    }

    final authRes = await authService.signInWithPassword(
      email: email,
      password: password,
    );
    if (!authRes.isSuccess) {
      if (authRes.isNetworkError) {
        _errorMessage = authRes.errorMessage ??
            'Unable to reach authentication server. Check your connection.';
        return null;
      }
      return false;
    }

    repository.setToken(authRes.accessToken);
    try {
      final profileUser = await repository.fetchProfile();
      if (profileUser == null) {
        await authService.signOut();
        repository.setToken(null);
        _errorMessage = 'User profile not found in backend database.';
        return null;
      }
      if (profileUser.role != role) {
        await authService.signOut();
        repository.setToken(null);
        _errorMessage =
            'This account belongs to ${profileUser.role.label}, not ${role.label}.';
        return null;
      }
      if (!profileUser.isActive) {
        await authService.signOut();
        repository.setToken(null);
        _errorMessage = 'Account is currently Inactive. Contact Admin.';
        return null;
      }
      _currentUser = profileUser;
      _backendConnected = true;
      _rememberMe = rememberMe;
      await _persistSession(
        rememberMe,
        profileUser,
        token: authRes.accessToken,
      );
      await syncFromBackend();
      if (_currentUser == null) {
        _errorMessage ??= 'Session verification failed. Please sign in again.';
        return null;
      }
      return true;
    } on ApiConnectionException catch (e) {
      await authService.signOut();
      repository.setToken(null);
      _errorMessage = e.message;
      return null;
    } on ApiException catch (e) {
      await authService.signOut();
      repository.setToken(null);
      if (e.statusCode == 401) {
        return false;
      }
      _errorMessage = e.message;
      return null;
    } catch (_) {
      await authService.signOut();
      repository.setToken(null);
      _errorMessage =
          'Cannot reach backend at ${repository.apiClient.baseUrl}. Please try again.';
      return null;
    }
  }

  Future<bool> login({
    required UserRole role,
    required String loginId,
    required String password,
    bool rememberMe = true,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    _requiresPasswordSetup = false;
    notifyListeners();

    final trimmed = loginId.trim();
    if (trimmed.isEmpty || password.isEmpty) {
      _errorMessage = 'Please enter your Login ID and Password.';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    _isAuthenticating = true;
    try {
      if (authService.isActive) {
        final supaOutcome = await _loginWithSupabase(
          role: role,
          trimmed: trimmed,
          password: password,
          rememberMe: rememberMe,
        );
        if (supaOutcome == true) {
          _isLoading = false;
          notifyListeners();
          return true;
        }
        if (supaOutcome == null) {
          _isLoading = false;
          notifyListeners();
          return false;
        }
      }

      try {
        final session = await repository.login(
          loginId: trimmed,
          password: password,
          role: role,
        );
        if (session.user.role != role) {
          repository.setToken(null);
          _backendConnected = false;
          _errorMessage =
              'This account belongs to ${session.user.role.label}, not ${role.label}.';
          _isLoading = false;
          notifyListeners();
          return false;
        }
        if (!session.user.isActive) {
          repository.setToken(null);
          _backendConnected = false;
          _errorMessage = 'Account is currently Inactive. Contact Admin.';
          _isLoading = false;
          notifyListeners();
          return false;
        }
        if (session.token == null || session.token!.isEmpty) {
          _backendConnected = false;
          _errorMessage = 'Authentication token missing from server response.';
          _isLoading = false;
          notifyListeners();
          return false;
        }
        _backendConnected = true;
        _currentUser = session.user;
        _rememberMe = rememberMe;
        await _persistSession(rememberMe, session.user, token: session.token);
        await syncFromBackend();
        if (_currentUser == null) {
          _errorMessage ??= 'Session verification failed. Please sign in again.';
          _isLoading = false;
          notifyListeners();
          return false;
        }
        _isLoading = false;
        notifyListeners();
        return true;
      } on ApiConnectionException catch (e) {
        if (allowOfflineDemoFallback) {
          return _loginOfflineDemo(
            role: role,
            trimmed: trimmed,
            password: password,
            rememberMe: rememberMe,
          );
        }
        repository.setToken(null);
        _backendConnected = false;
        _errorMessage = e.message;
        _isLoading = false;
        notifyListeners();
        return false;
      } on ApiException catch (e) {
        if (allowOfflineDemoFallback) {
          return _loginOfflineDemo(
            role: role,
            trimmed: trimmed,
            password: password,
            rememberMe: rememberMe,
          );
        }
        repository.setToken(null);
        _backendConnected = false;
        final lower = e.message.toLowerCase();
        if (e.statusCode == 403 &&
            (lower.contains('first-time password') ||
                lower.contains('claim-password'))) {
          _requiresPasswordSetup = true;
          _errorMessage =
              'First-time password setup required. Please set your password to continue.';
        } else {
          _errorMessage = e.message;
        }
        _isLoading = false;
        notifyListeners();
        return false;
      } catch (_) {
        if (allowOfflineDemoFallback) {
          return _loginOfflineDemo(
            role: role,
            trimmed: trimmed,
            password: password,
            rememberMe: rememberMe,
          );
        }
        repository.setToken(null);
        _backendConnected = false;
        _errorMessage = 'Unable to sign in right now. Please try again.';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } finally {
      _isAuthenticating = false;
    }
  }

  Future<bool> _loginOfflineDemo({
    required UserRole role,
    required String trimmed,
    required String password,
    required bool rememberMe,
  }) async {
    final matches = _users.where(
      (u) =>
          u.loginId.toLowerCase() == trimmed.toLowerCase() ||
          u.email.toLowerCase() == trimmed.toLowerCase(),
    );
    if (matches.isEmpty) {
      _errorMessage = 'Account not found. Use Admin-created credentials.';
      _isLoading = false;
      notifyListeners();
      return false;
    }
    final user = matches.first;
    if (user.role != role) {
      _errorMessage =
          'This account belongs to ${user.role.label}, not ${role.label}.';
      _isLoading = false;
      notifyListeners();
      return false;
    }
    if (!user.isActive) {
      _errorMessage = 'Account is currently Inactive. Contact Admin.';
      _isLoading = false;
      notifyListeners();
      return false;
    }
    if (password != user.password) {
      _errorMessage = 'Incorrect password. Please try again.';
      _isLoading = false;
      notifyListeners();
      return false;
    }
    _backendConnected = false;
    _currentUser = user.copyWith(lastLoginAt: _nowFormatted());
    _rememberMe = rememberMe;
    await _persistSession(rememberMe, _currentUser!);
    _isLoading = false;
    notifyListeners();
    return true;
  }

  Future<bool> claimFirstTimePassword({
    required UserRole role,
    required String loginId,
    required String password,
    bool rememberMe = true,
  }) async {
    final trimmed = loginId.trim();
    if (trimmed.isEmpty || password.length < 8) {
      _errorMessage = 'Login ID and password (min 8 characters) are required.';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    _isAuthenticating = true;
    try {
      final session = await repository.claimFirstTimePassword(
        loginId: trimmed,
        password: password,
        role: role,
      );
      if (session.token == null || session.token!.isEmpty) {
        _errorMessage = 'Authentication token missing from server response.';
        _isLoading = false;
        notifyListeners();
        return false;
      }
      _requiresPasswordSetup = false;
      _backendConnected = true;
      _currentUser = session.user;
      _rememberMe = rememberMe;
      await _persistSession(rememberMe, session.user, token: session.token);
      await syncFromBackend();
      _isLoading = false;
      notifyListeners();
      return true;
    } on ApiConnectionException catch (e) {
      repository.setToken(null);
      _backendConnected = false;
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } on ApiException catch (e) {
      repository.setToken(null);
      _backendConnected = false;
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (_) {
      repository.setToken(null);
      _backendConnected = false;
      _errorMessage = 'Unable to set password right now. Please try again.';
      _isLoading = false;
      notifyListeners();
      return false;
    } finally {
      _isAuthenticating = false;
    }
  }

  Future<void> _persistSession(
    bool rememberMe,
    AppUser user, {
    String? token,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('pps_remember_me', rememberMe);
    if (rememberMe) {
      await prefs.setString('pps_login_id', user.loginId);
      await prefs.setString('pps_role', user.role.name);
      if (token != null && token.isNotEmpty) {
        await prefs.setString('pps_token', token);
      }
    } else {
      await prefs.remove('pps_login_id');
      await prefs.remove('pps_role');
      await prefs.remove('pps_token');
    }
  }

  Future<void> logout() async {
    _isAuthenticating = true;
    try {
      await authService.signOut();
      _currentUser = null;
      _backendConnected = false;
      repository.setToken(null);
      final prefs = await SharedPreferences.getInstance();
      await _clearPersistedSession(prefs);
      notifyListeners();
    } finally {
      _isAuthenticating = false;
    }
  }

  Future<String?> updateProfile({
    String? name,
    required String email,
    required String phone,
  }) async {
    final current = _currentUser;
    if (current == null) return 'Not authenticated';
    final updated = current.copyWith(
      name: (current.role == UserRole.admin &&
              name != null &&
              name.trim().isNotEmpty)
          ? name.trim()
          : current.name,
      email: email.trim(),
      phone: phone.trim(),
    );
    _currentUser = updated;
    final idx = _users.indexWhere((u) => u.id == updated.id);
    if (idx != -1) _users[idx] = updated;
    notifyListeners();

    try {
      if (_backendConnected) {
        await repository.updateProfile(
          name: updated.name,
          email: updated.email,
          phone: updated.phone,
        );
      }
    } catch (_) {}
    return null;
  }

  Future<String?> changePassword({
    required String currentPassword,
    required String newPassword,
    required String confirmPassword,
  }) async {
    final current = _currentUser;
    if (current == null) return 'Not authenticated';
    if (newPassword.length < 8) {
      return 'Password must be at least 8 characters.';
    }
    if (newPassword != confirmPassword) {
      return 'New password and confirmation do not match.';
    }
    if (!authService.isActive &&
        !_backendConnected &&
        currentPassword != current.password) {
      return 'Current password is incorrect.';
    }

    try {
      if (_backendConnected) {
        await repository.changePassword(
          currentPassword: currentPassword,
          newPassword: newPassword,
        );
      }
      if (authService.isActive && authService.hasValidSession) {
        final supaErr = await authService.updatePassword(newPassword);
        if (supaErr != null) return supaErr;
      }
    } on ApiException catch (e) {
      return e.message;
    } on ApiConnectionException catch (e) {
      return e.message;
    } catch (_) {
      return 'Unable to update password. Please try again.';
    }

    final updated = current.copyWith(password: newPassword);
    _currentUser = updated;
    final idx = _users.indexWhere((u) => u.id == updated.id);
    if (idx != -1) _users[idx] = updated;
    notifyListeners();
    return null;
  }

  Future<({String? otp, String? error})> requestPasswordReset({
    required String contact,
    required UserRole role,
  }) async {
    try {
      final otp = await repository.requestForgotPassword(
        contact: contact.trim(),
        role: role,
      );
      return (otp: otp, error: null);
    } on ApiException catch (e) {
      return (otp: null, error: e.message);
    } on ApiConnectionException catch (e) {
      return (otp: null, error: e.message);
    } catch (_) {
      return (otp: null, error: 'Unable to send verification code.');
    }
  }

  Future<String?> resetPasswordForContact({
    required String contact,
    required String otp,
    required String newPassword,
  }) async {
    if (otp.length != 6 || newPassword.length < 8) {
      return 'Valid 6-digit OTP and password (min 8 chars) required.';
    }
    try {
      await repository.resetPassword(
        contact: contact.trim(),
        otp: otp.trim(),
        newPassword: newPassword,
      );
      final lower = contact.trim().toLowerCase();
      final idx = _users.indexWhere(
        (u) =>
            u.email.toLowerCase() == lower ||
            u.loginId.toLowerCase() == lower ||
            u.phone == contact.trim(),
      );
      if (idx != -1) {
        _users[idx] = _users[idx].copyWith(password: newPassword);
        notifyListeners();
      }
      return null;
    } on ApiException catch (e) {
      return e.message;
    } on ApiConnectionException catch (e) {
      return e.message;
    } catch (_) {
      return 'Unable to reset password. Please try again.';
    }
  }

  BranchModel addBranch({
    required String name,
    required String code,
    String status = 'Active',
    String phone = '+91 98422 88901',
    String email = 'branch@perammanparcel.in',
    String address = '',
    String city = '',
    String pincode = '',
  }) {
    final created = BranchModel(
      id: 'b${_branches.length + 1}_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      code: code.trim().toUpperCase(),
      status: status,
      phone: phone.trim(),
      email: email.trim(),
      address: address.trim(),
      city: city.trim(),
      pincode: pincode.trim(),
    );
    _branches.insert(0, created);
    _selectedBranchId = created.id;
    notifyListeners();

    _enqueueSync(() async {
      final server = await repository.createBranch(created);
      if (server == null) return;
      _serverIds[created.id] = server.id;
      final idx = _branches.indexWhere((b) => b.id == created.id);
      if (idx != -1) _branches[idx] = server;
      if (_selectedBranchId == created.id) _selectedBranchId = server.id;
      if (branchWizard.createdBranchId == created.id) {
        branchWizard.createdBranchId = server.id;
      }
      notifyListeners();
    });
    return created;
  }

  void toggleBranchStatus(String branchId) {
    final idx = _branches.indexWhere((b) => b.id == branchId);
    if (idx == -1) return;
    final nextStatus = _branches[idx].isActive ? 'Inactive' : 'Active';
    _branches[idx] = _branches[idx].copyWith(status: nextStatus);
    notifyListeners();

    _enqueueSync(() async {
      final idNum = _resolveIntId(branchId);
      if (idNum != null) {
        await repository.updateBranchStatus(idNum, nextStatus);
      }
    });
  }

  BranchModel? updateBranch({
    required String id,
    required String name,
    required String code,
    required String status,
    required String phone,
    required String email,
    required String address,
    required String city,
    required String pincode,
  }) {
    final idx = _branches.indexWhere((b) => b.id == id);
    if (idx == -1) return null;
    final cleanName = name.trim();
    final cleanCode = code.trim().toUpperCase();
    final updated = _branches[idx].copyWith(
      name: cleanName,
      code: cleanCode,
      status: status,
      phone: phone.trim(),
      email: email.trim(),
      address: address.trim(),
      city: city.trim(),
      pincode: pincode.trim(),
    );
    _branches[idx] = updated;

    // Keep cached branch names aligned on related users and shops.
    for (int i = 0; i < _users.length; i++) {
      if (_users[i].branchId == id) {
        _users[i] = _users[i].copyWith(
          branchName: cleanName,
          branchCode: cleanCode,
        );
      }
    }
    for (int i = 0; i < _shops.length; i++) {
      if (_shops[i].branchId == id) {
        _shops[i] = _shops[i].copyWith(branchName: cleanName);
      }
    }
    notifyListeners();

    _enqueueSync(() async {
      final idNum = _resolveIntId(id);
      if (idNum != null) {
        await repository.updateBranch(idNum, updated);
      }
    });
    return updated;
  }

  /// Checks whether [branchId] has Managers, Collectors, Shops, or active Parcels.
  /// Returns null when safe to delete, or a human-readable reason when blocked.
  String? checkBranchDeleteDependencies(String branchId) {
    final mgrCount = managersForBranch(branchId).length;
    final colCount = countCollectorsForBranch(branchId);
    final shopCount = countShopsForBranch(branchId);
    final activeParcelCount = _parcels
        .where((p) =>
            p.branchId == branchId &&
            !p.status.toLowerCase().contains('deliver'))
        .length;

    final reasons = <String>[
      if (mgrCount > 0) '$mgrCount Manager${mgrCount == 1 ? '' : 's'}',
      if (colCount > 0) '$colCount Collector${colCount == 1 ? '' : 's'}',
      if (shopCount > 0) '$shopCount Shop${shopCount == 1 ? '' : 's'}',
      if (activeParcelCount > 0)
        '$activeParcelCount active Parcel${activeParcelCount == 1 ? '' : 's'}',
    ];
    if (reasons.isEmpty) return null;
    final branchName = _branches
        .firstWhere(
          (b) => b.id == branchId,
          orElse: () => _branches.first,
        )
        .name;
    return 'Cannot delete "$branchName" because it has associated records: ${reasons.join(', ')}.';
  }

  /// Safely deletes a branch only when no Managers, Collectors, Shops, or active Parcels exist.
  /// Returns null on success, or an error message if blocked by dependencies.
  String? deleteBranch(String branchId) {
    final err = checkBranchDeleteDependencies(branchId);
    if (err != null) return err;

    _branches.removeWhere((b) => b.id == branchId);
    if (_selectedBranchId == branchId) {
      _selectedBranchId = _branches.isNotEmpty ? _branches.first.id : null;
    }
    notifyListeners();

    _enqueueSync(() async {
      final idNum = _resolveIntId(branchId);
      if (idNum != null) {
        await repository.deleteBranch(idNum);
      }
    });
    return null;
  }

  void assignShopsToBranch(String branchId, List<String> shopIds) {
    final branch = _branches.firstWhere(
      (b) => b.id == _resolveId(branchId) || b.id == branchId,
      orElse: () => _branches.first,
    );
    final branchManagers = managersForBranch(branch.id);
    final mgr = branchManagers.isNotEmpty ? branchManagers.first : null;
    for (int i = 0; i < _shops.length; i++) {
      if (shopIds.contains(_shops[i].id)) {
        _shops[i] = _shops[i].copyWith(
          branchId: branch.id,
          branchName: branch.name,
          managerId: mgr?.id ?? _shops[i].managerId,
          managerName: mgr?.name ?? _shops[i].managerName,
        );
      }
    }
    notifyListeners();

    _enqueueSync(() async {
      final bid = _resolveIntId(branchId);
      final sids = shopIds.map(_resolveIntId).whereType<int>().toList();
      if (bid != null && sids.isNotEmpty) {
        await repository.assignShopsToBranch(bid, sids);
      }
    });
  }

  AppUser saveManager({
    String? id,
    required String name,
    required String phone,
    required String loginId,
    required String password,
    required String branchId,
    String? assignedShopName,
    String status = 'Active',
  }) {
    final branch = _branches.firstWhere(
      (b) => b.id == branchId,
      orElse: () => _branches.first,
    );
    if (id != null) {
      final idx = _users.indexWhere((u) => u.id == id);
      if (idx != -1) {
        final cleanLogin = loginId.trim();
        final resolvedEmail = cleanLogin.contains('@')
            ? cleanLogin.toLowerCase()
            : _users[idx].email;
        _users[idx] = _users[idx].copyWith(
          name: name.trim(),
          phone: phone.trim(),
          loginId: cleanLogin,
          email: resolvedEmail,
          password: password == '••••••••' ? _users[idx].password : password,
          branchId: branch.id,
          branchName: branch.name,
          branchCode: branch.code,
          assignedShopName: assignedShopName,
          status: status,
        );
        notifyListeners();
        final saved = _users[idx];
        _enqueueSync(() async {
          final uid = _resolveIntId(id);
          if (uid != null) {
            await repository.updateUser(
              uid,
              saved,
              branchId: _resolveIntId(saved.branchId),
              newPassword: password == '••••••••' ? null : password,
            );
          }
        });
        return saved;
      }
    }

    final cleanLogin = loginId.trim();
    final created = AppUser(
      id: 'u${_users.length + 1}_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      role: UserRole.manager,
      loginId: cleanLogin,
      email: cleanLogin.contains('@')
          ? cleanLogin.toLowerCase()
          : '${cleanLogin.toLowerCase()}@peramman.com',
      phone: phone.trim(),
      branchId: branch.id,
      branchName: branch.name,
      branchCode: branch.code,
      assignedShopName: assignedShopName,
      status: status,
      password: password == '••••••••' ? 'Peramman@123' : password,
    );
    _users.insert(0, created);
    _selectedManagerId = created.id;
    notifyListeners();

    _enqueueSync(() async {
      final server = await repository.createUser(
        created,
        branchId: _resolveIntId(branchId),
      );
      if (server == null) return;
      _serverIds[created.id] = server.id;
      final idx = _users.indexWhere((u) => u.id == created.id);
      if (idx != -1) _users[idx] = server;
      if (_selectedManagerId == created.id) _selectedManagerId = server.id;
      if (branchWizard.createdManagerId == created.id) {
        branchWizard.createdManagerId = server.id;
      }
      notifyListeners();
    });
    return created;
  }

  AppUser saveCollector({
    String? id,
    required String name,
    required String phone,
    required String loginId,
    required String password,
    required String branchId,
    required String parentManagerId,
    String status = 'Active',
  }) {
    final branch = _branches.firstWhere(
      (b) => b.id == branchId,
      orElse: () => _branches.first,
    );
    final mgr = managers.firstWhere(
      (m) => m.id == parentManagerId,
      orElse: () => managers.first,
    );
    if (id != null) {
      final idx = _users.indexWhere((u) => u.id == id);
      if (idx != -1) {
        final cleanLogin = loginId.trim();
        final resolvedEmail = cleanLogin.contains('@')
            ? cleanLogin.toLowerCase()
            : _users[idx].email;
        _users[idx] = _users[idx].copyWith(
          name: name.trim(),
          phone: phone.trim(),
          loginId: cleanLogin,
          email: resolvedEmail,
          password: password == '••••••••' ? _users[idx].password : password,
          branchId: branch.id,
          branchName: branch.name,
          branchCode: branch.code,
          parentManagerId: mgr.id,
          parentManagerName: mgr.name,
          status: status,
        );
        notifyListeners();
        final saved = _users[idx];
        _enqueueSync(() async {
          final uid = _resolveIntId(id);
          if (uid != null) {
            await repository.updateUser(
              uid,
              saved,
              branchId: _resolveIntId(saved.branchId),
              parentManagerId: _resolveIntId(saved.parentManagerId),
              newPassword: password == '••••••••' ? null : password,
            );
          }
        });
        return saved;
      }
    }

    final cleanLogin = loginId.trim();
    final created = AppUser(
      id: 'u${_users.length + 1}_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      role: UserRole.collector,
      loginId: cleanLogin,
      email: cleanLogin.contains('@')
          ? cleanLogin.toLowerCase()
          : '${cleanLogin.toLowerCase()}@peramman.com',
      phone: phone.trim(),
      branchId: branch.id,
      branchName: branch.name,
      branchCode: branch.code,
      parentManagerId: mgr.id,
      parentManagerName: mgr.name,
      status: status,
      password: password == '••••••••' ? 'Peramman@123' : password,
    );
    _users.insert(0, created);
    _selectedCollectorId = created.id;
    notifyListeners();

    _enqueueSync(() async {
      final server = await repository.createUser(
        created,
        branchId: _resolveIntId(branchId),
        parentManagerId: _resolveIntId(parentManagerId),
      );
      if (server == null) return;
      _serverIds[created.id] = server.id;
      final idx = _users.indexWhere((u) => u.id == created.id);
      if (idx != -1) _users[idx] = server;
      if (_selectedCollectorId == created.id) _selectedCollectorId = server.id;
      if (branchWizard.createdCollectorId == created.id) {
        branchWizard.createdCollectorId = server.id;
      }
      notifyListeners();
    });
    return created;
  }

  void toggleUserStatus(String userId) {
    final idx = _users.indexWhere((u) => u.id == userId);
    if (idx == -1) return;
    final nextStatus = _users[idx].isActive ? 'Inactive' : 'Active';
    _users[idx] = _users[idx].copyWith(status: nextStatus);
    notifyListeners();

    _enqueueSync(() async {
      final uid = _resolveIntId(userId);
      if (uid != null) {
        await repository.updateUserStatus(uid, nextStatus);
      }
    });
  }

  void deleteUser(String userId) {
    _users.removeWhere((u) => u.id == userId);
    notifyListeners();

    _enqueueSync(() async {
      final uid = _resolveIntId(userId);
      if (uid != null) {
        await repository.deleteUser(uid);
      }
    });
  }

  ShopModel saveShop({
    String? id,
    required String name,
    required String phone,
    required String address,
    required String branchId,
    required String managerId,
  }) {
    final branch = _branches.firstWhere(
      (b) => b.id == branchId,
      orElse: () => _branches.first,
    );
    final mgr = managers.firstWhere(
      (m) => m.id == managerId,
      orElse: () => managers.first,
    );
    if (id != null) {
      final idx = _shops.indexWhere((s) => s.id == id);
      if (idx != -1) {
        _shops[idx] = _shops[idx].copyWith(
          name: name.trim(),
          phone: phone.trim(),
          address: address.trim(),
          branchId: branch.id,
          branchName: branch.name,
          managerId: mgr.id,
          managerName: mgr.name,
        );
        notifyListeners();
        final saved = _shops[idx];
        _enqueueSync(() async {
          final sid = _resolveIntId(id);
          if (sid != null) {
            await repository.updateShop(
              sid,
              saved,
              branchId: _resolveIntId(branchId),
              managerId: _resolveIntId(managerId),
            );
          }
        });
        return saved;
      }
    }

    final created = ShopModel(
      id: 's${_shops.length + 1}_${DateTime.now().millisecondsSinceEpoch}',
      shopCode: 'SHP-${branch.code.split('_').last}-0${_shops.length + 1}',
      name: name.trim(),
      ownerName: name.trim(),
      phone: phone.trim(),
      address: address.trim(),
      branchId: branch.id,
      branchName: branch.name,
      managerId: mgr.id,
      managerName: mgr.name,
    );
    _shops.insert(0, created);
    notifyListeners();

    _enqueueSync(() async {
      final server = await repository.createShop(
        created,
        branchId: _resolveIntId(branchId),
        managerId: _resolveIntId(managerId),
      );
      if (server == null) return;
      _serverIds[created.id] = server.id;
      final idx = _shops.indexWhere((s) => s.id == created.id);
      if (idx != -1) _shops[idx] = server;
      notifyListeners();
    });
    return created;
  }

  void deleteShop(String shopId) {
    _shops.removeWhere((s) => s.id == shopId);
    notifyListeners();

    _enqueueSync(() async {
      final sid = _resolveIntId(shopId);
      if (sid != null) {
        await repository.deleteShop(sid);
      }
    });
  }

  void addHub({
    required String name,
    required String location,
    required String phone,
    required String address,
  }) {
    final created = HubModel(
      id: 'h${_hubs.length + 1}_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      location: location.trim(),
      phone: phone.trim(),
      address: address.trim(),
    );
    _hubs.insert(0, created);
    notifyListeners();

    _enqueueSync(() async {
      final server = await repository.createHub(created);
      if (server == null) return;
      _serverIds[created.id] = server.id;
      final idx = _hubs.indexWhere((h) => h.id == created.id);
      if (idx != -1) _hubs[idx] = server;
      notifyListeners();
    });
  }

  void toggleHubStatus(String hubId) {
    final idx = _hubs.indexWhere((h) => h.id == hubId);
    if (idx == -1) return;
    final nextStatus = _hubs[idx].isActive ? 'Inactive' : 'Active';
    _hubs[idx] = _hubs[idx].copyWith(status: nextStatus);
    notifyListeners();

    _enqueueSync(() async {
      final hid = _resolveIntId(hubId);
      if (hid != null) {
        await repository.updateHubStatus(hid, nextStatus);
      }
    });
  }

  void updatePricingConfig(PricingConfigModel config) {
    _pricing = config;
    notifyListeners();
    _enqueueSync(() => repository.updatePricing(config));
  }

  void updateMessageTemplate(MessageTemplateModel template) {
    final idx = _messageTemplates.indexWhere((t) => t.id == template.id);
    if (idx != -1) {
      _messageTemplates[idx] = template;
    } else {
      _messageTemplates.add(template);
    }
    notifyListeners();
    _enqueueSync(() => repository.updateMessageTemplate(template));
  }

  double calculateBaseCharge(double weightKg, String category) {
    final rate = _pricing.rateForCategory(category);
    final raw = (weightKg * rate).roundToDouble();
    return raw < _pricing.minCharge ? _pricing.minCharge : raw;
  }

  void prepareNewParcelDraft() {
    final branch = _branches.firstWhere(
      (b) => b.id == (_currentUser?.branchId ?? 'b2'),
      orElse: () => _branches.first,
    );
    final mgrCollectors = collectorsForCurrentManager();
    final defaultCol =
        mgrCollectors.isNotEmpty ? mgrCollectors.first : collectors.first;
    final hubs = activeHubs.isNotEmpty ? activeHubs : _hubs;
    final defaultHub = hubs.first;
    final assignedShops = shopsForCurrentManager();
    final defaultShop = assignedShops.isNotEmpty ? assignedShops.first : null;
    const weight = 4.0;
    final base = calculateBaseCharge(weight, 'Medium');
    final senderLabel = defaultShop == null
        ? ''
        : (defaultShop.ownerName.isNotEmpty &&
                defaultShop.ownerName != defaultShop.name
            ? '${defaultShop.ownerName} (${defaultShop.name})'
            : defaultShop.name);

    parcelDraft = ParcelDraft(
      entryType: 'Office Entry',
      branchId: branch.id,
      sourceName: '${branch.name} (${branch.code})',
      shopId: defaultShop?.id,
      shopCode: defaultShop?.shopCode,
      shopName: defaultShop?.name ?? '',
      senderName: senderLabel,
      senderMobile: defaultShop?.phone ?? '',
      senderAddress: defaultShop?.address ?? '',
      receiverName: '',
      receiverMobile: '',
      receiverAddress: '',
      destinationType: 'outside',
      destinationName: defaultHub.name,
      destinationAddress: '${defaultHub.address} • ${defaultHub.phone}',
      productType: _pricing.productTypeList.first,
      description: 'Festival Assorted Pack',
      quantity: 2,
      weightKg: weight,
      dimensionsCm: '20 × 20 × 15 cm',
      category: 'Medium (₹${_pricing.mediumRate.toInt()}/kg)',
      baseCharge: base,
      additionalCharge: 0,
      totalCharge: base,
      collectorId: defaultCol.id,
      collectorName: defaultCol.name,
      collectorPhone: defaultCol.phone,
    );
  }

  ParcelModel placeOrderFromDraft() {
    final branch = _branches.firstWhere(
      (b) => b.id == parcelDraft.branchId,
      orElse: () => _branches.first,
    );
    final seq = (_parcels.length + 106).toString().padLeft(6, '0');
    final trackingId = '#${branch.code}_$seq';
    final parcelCode = 'PRC-${8850 + _parcels.length}';
    final now = _nowFormatted();
    final mgrName = _currentUser?.name ?? 'Karthik R.';
    final mgrId = _currentUser?.id ?? 'u2';

    final created = ParcelModel(
      id: 'p_${DateTime.now().millisecondsSinceEpoch}',
      parcelCode: parcelCode,
      trackingId: trackingId,
      qrPayload: 'PPS|$trackingId|$parcelCode',
      entryType: parcelDraft.entryType,
      branchId: branch.id,
      sourceName: parcelDraft.sourceName,
      senderName: parcelDraft.senderName,
      senderMobile: parcelDraft.senderMobile,
      senderAddress: parcelDraft.senderAddress,
      receiverName: parcelDraft.receiverName,
      receiverMobile: parcelDraft.receiverMobile,
      destinationType: parcelDraft.destinationType,
      destinationName: parcelDraft.destinationName,
      destinationAddress: parcelDraft.destinationAddress,
      productType: parcelDraft.productType,
      description: parcelDraft.description,
      quantity: parcelDraft.quantity,
      weightKg: parcelDraft.weightKg,
      dimensionsCm: parcelDraft.dimensionsCm,
      category: parcelDraft.category,
      baseCharge: parcelDraft.baseCharge,
      additionalCharge: parcelDraft.additionalCharge,
      totalCharge: parcelDraft.totalCharge,
      status: 'Order Placed',
      managerId: mgrId,
      managerName: mgrName,
      collectorId: parcelDraft.collectorId,
      collectorName: parcelDraft.collectorName,
      collectorPhone: parcelDraft.collectorPhone,
      createdAt: now,
      updatedAt: now,
      history: [
        ParcelStatusEntry(
          status: 'ORDER PLACED',
          timestamp: now,
          location: parcelDraft.sourceName,
          actorName: mgrName,
          qrScanned: false,
        ),
      ],
    );

    _parcels.insert(0, created);
    _selectedParcelId = created.id;

    final shortTime = DateFormat('hh:mm a').format(DateTime.now());
    final ts = DateTime.now().millisecondsSinceEpoch;
    _notifications.insertAll(0, [
      NotificationModel(
        id: 'n_col_$ts',
        targetRole: UserRole.collector,
        title: 'New order assigned',
        subtitle: '$trackingId • Mgr: $mgrName',
        timestamp: shortTime,
        category: 'assigned',
        trackingId: trackingId,
      ),
      NotificationModel(
        id: 'n_mgr_$ts',
        targetRole: UserRole.manager,
        title: 'Order placed & QR ready',
        subtitle: '$trackingId • ${parcelDraft.senderName}',
        timestamp: shortTime,
        category: 'qr',
        trackingId: trackingId,
      ),
      NotificationModel(
        id: 'n_adm_$ts',
        targetRole: UserRole.admin,
        title: 'New parcel registered',
        subtitle: '$trackingId • ${parcelDraft.sourceName}',
        timestamp: shortTime,
        category: 'info',
        trackingId: trackingId,
      ),
    ]);

    final draftSnap = parcelDraft;
    notifyListeners();

    _enqueueSync(() => _syncParcelDraftToBackend(created, draftSnap));
    return created;
  }

  Future<ParcelModel> _syncParcelDraftToBackend(
    ParcelModel localCreated,
    ParcelDraft draftSnap,
  ) async {
    final matchingHub = _hubs.cast<HubModel?>().firstWhere(
          (h) => h?.name == draftSnap.destinationName,
          orElse: () => null,
        );
    final server = await repository.createParcel({
      'entryType': draftSnap.entryType,
      'branchId': _resolveIntId(draftSnap.branchId),
      'shopId': _resolveIntId(draftSnap.shopId),
      'sourceName': draftSnap.sourceName,
      'senderName': draftSnap.senderName,
      'senderMobile': draftSnap.senderMobile,
      'senderAddress': draftSnap.senderAddress,
      'receiverName': draftSnap.receiverName,
      'receiverMobile': draftSnap.receiverMobile,
      'destinationType': draftSnap.destinationType,
      'destinationName': draftSnap.destinationName,
      'destinationAddress': draftSnap.destinationAddress,
      'hubId': _resolveIntId(matchingHub?.id),
      'productType': draftSnap.productType,
      'description': draftSnap.description,
      'quantity': draftSnap.quantity,
      'weightKg': draftSnap.weightKg,
      'dimensionsCm': draftSnap.dimensionsCm,
      'category': draftSnap.category,
      'collectorId': _resolveIntId(draftSnap.collectorId),
    });
    if (server == null) return localCreated;
    _serverIds[localCreated.id] = server.id;
    final idx = _parcels.indexWhere((p) => p.id == localCreated.id);
    if (idx != -1) {
      _parcels[idx] = server;
    } else if (!_parcels.any((p) => p.id == server.id)) {
      _parcels.insert(0, server);
    }
    if (_selectedParcelId == localCreated.id) _selectedParcelId = server.id;
    notifyListeners();
    return server;
  }

  /// Places an order and waits for the FastAPI + Supabase server record so the
  /// displayed QR payload and Tracking ID match PostgreSQL immediately.
  Future<ParcelModel> placeOrderAsync() async {
    if (_backendConnected) {
      await _mutationQueue;
      final branch = _branches.firstWhere(
        (b) => b.id == parcelDraft.branchId,
        orElse: () => _branches.first,
      );
      final draftSnap = parcelDraft;
      final matchingHub = _hubs.cast<HubModel?>().firstWhere(
            (h) => h?.name == draftSnap.destinationName,
            orElse: () => null,
          );
      try {
        final server = await repository.createParcel({
          'entryType': draftSnap.entryType,
          'branchId': _resolveIntId(branch.id),
          'shopId': _resolveIntId(draftSnap.shopId),
          'sourceName': draftSnap.sourceName,
          'senderName': draftSnap.senderName,
          'senderMobile': draftSnap.senderMobile,
          'senderAddress': draftSnap.senderAddress,
          'receiverName': draftSnap.receiverName,
          'receiverMobile': draftSnap.receiverMobile,
          'destinationType': draftSnap.destinationType,
          'destinationName': draftSnap.destinationName,
          'destinationAddress': draftSnap.destinationAddress,
          'hubId': _resolveIntId(matchingHub?.id),
          'productType': draftSnap.productType,
          'description': draftSnap.description,
          'quantity': draftSnap.quantity,
          'weightKg': draftSnap.weightKg,
          'dimensionsCm': draftSnap.dimensionsCm,
          'category': draftSnap.category,
          'collectorId': _resolveIntId(draftSnap.collectorId),
        });
        if (server != null) {
          _parcels.removeWhere((p) => p.id == server.id);
          _parcels.insert(0, server);
          _selectedParcelId = server.id;
          final shortTime = DateFormat('hh:mm a').format(DateTime.now());
          final ts = DateTime.now().millisecondsSinceEpoch;
          final mgrName = _currentUser?.name ?? 'Karthik R.';
          _notifications.insertAll(0, [
            NotificationModel(
              id: 'n_col_$ts',
              targetRole: UserRole.collector,
              title: 'New order assigned',
              subtitle: '${server.trackingId} • Mgr: $mgrName',
              timestamp: shortTime,
              category: 'assigned',
              trackingId: server.trackingId,
            ),
            NotificationModel(
              id: 'n_mgr_$ts',
              targetRole: UserRole.manager,
              title: 'Order placed & QR ready',
              subtitle: '${server.trackingId} • ${draftSnap.senderName}',
              timestamp: shortTime,
              category: 'qr',
              trackingId: server.trackingId,
            ),
          ]);
          notifyListeners();
          return server;
        }
      } catch (_) {}
    }
    return placeOrderFromDraft();
  }

  ParcelModel? findParcelByCodeOrTracking(String query) {
    var clean = query.trim().toUpperCase();
    if (clean.isEmpty) return null;
    if (clean.startsWith('PPS|')) {
      final parts = clean.split('|').where((e) => e.trim().isNotEmpty).toList();
      if (parts.length >= 2) {
        clean = parts[1].trim().toUpperCase();
      }
    }
    final trackMatch = RegExp(r'/TRACK/([A-Z0-9_-]{8,64})/?$').firstMatch(clean);
    final tokenFromUrl = trackMatch?.group(1);
    for (final p in _parcels) {
      final upperPayload = p.qrPayload.toUpperCase();
      if (p.trackingId.toUpperCase() == clean ||
          p.trackingId.replaceFirst('#', '').toUpperCase() == clean ||
          p.parcelCode.toUpperCase() == clean ||
          upperPayload == query.trim().toUpperCase() ||
          (tokenFromUrl != null && upperPayload.endsWith('/$tokenFromUrl'))) {
        return p;
      }
    }
    return null;
  }

  Future<QrVerifyResult> verifyQrPayload(String rawQr) async {
    final trimmed = rawQr.trim();
    if (trimmed.isEmpty) {
      return const QrVerifyResult(
        verified: false,
        errorMessage: 'Please scan a QR code or enter a Tracking ID.',
      );
    }

    if (_backendConnected) {
      try {
        await _mutationQueue;
        final parcel = await repository.verifyQr(trimmed);
        if (parcel != null) {
          final idx = _parcels.indexWhere((p) => p.id == parcel.id);
          if (idx != -1) {
            _parcels[idx] = parcel;
          } else {
            _parcels.insert(0, parcel);
          }
          _selectedParcelId = parcel.id;
          notifyListeners();
          return QrVerifyResult(verified: true, parcel: parcel);
        }
      } catch (e) {
        if (e is ApiException) {
          return QrVerifyResult(verified: false, errorMessage: e.message);
        }
      }
    }

    final local = findParcelByCodeOrTracking(trimmed);
    if (local == null) {
      return QrVerifyResult(
        verified: false,
        errorMessage: 'Invalid QR / Tracking ID "$trimmed" — parcel not found.',
      );
    }
    if (_currentUser?.role == UserRole.collector &&
        local.collectorId != null &&
        _resolveId(local.collectorId!) != _resolveId(_currentUser!.id)) {
      return const QrVerifyResult(
        verified: false,
        errorMessage:
            'Unauthorized scan: parcel is assigned to another collector.',
      );
    }
    if (local.status.toLowerCase().contains('deliver')) {
      return const QrVerifyResult(
        verified: false,
        errorMessage: 'Duplicate scan blocked: parcel is already Delivered.',
      );
    }
    _selectedParcelId = local.id;
    notifyListeners();
    return QrVerifyResult(verified: true, parcel: local);
  }

  Future<String?> confirmParcelScanAsync({
    required String parcelId,
    required String nextStatus,
    required String location,
    String? qrPayload,
  }) async {
    final idx = _parcels.indexWhere((p) => p.id == parcelId);
    if (idx == -1) return 'Parcel not found';
    final cur = _parcels[idx];

    final normalized = _normalizeStatusLabel(nextStatus);
    if (cur.status.toLowerCase().contains('deliver')) {
      return 'Duplicate scan blocked: parcel is already Delivered.';
    }
    if (cur.status.toLowerCase() == normalized.toLowerCase()) {
      return 'Duplicate scan blocked: parcel is already $normalized.';
    }

    if (_backendConnected) {
      try {
        await _mutationQueue;
        final pid = _resolveIntId(parcelId);
        if (pid != null) {
          final updated = await repository.scanParcel(
            parcelId: pid,
            status: nextStatus,
            location: location.trim(),
            qrPayload: qrPayload,
          );
          if (updated != null) {
            _parcels[idx] = updated;
            _appendScanNotifications(updated, normalized, location);
            notifyListeners();
            return null;
          }
        }
      } catch (e) {
        if (e is ApiException) {
          return e.message;
        }
      }
    }

    updateParcelStatusViaScan(
      parcelId: parcelId,
      nextStatus: nextStatus,
      location: location,
    );
    return null;
  }

  String _normalizeStatusLabel(String nextStatus) =>
      nextStatus.contains('Delivered')
          ? 'Delivered'
          : nextStatus.contains('Collected')
              ? 'Collected'
              : nextStatus;

  void _appendScanNotifications(
    ParcelModel cur,
    String normalizedStatus,
    String location,
  ) {
    final actor = _currentUser?.name ?? 'Aravind S.';
    final shortTime = DateFormat('hh:mm a').format(DateTime.now());
    final ts = DateTime.now().millisecondsSinceEpoch;
    _notifications.insertAll(0, [
      NotificationModel(
        id: 'n_scan_adm_$ts',
        targetRole: UserRole.admin,
        title: 'Parcel $normalizedStatus',
        subtitle: '${cur.trackingId} • $location',
        timestamp: shortTime,
        category: normalizedStatus == 'Delivered' ? 'success' : 'info',
        trackingId: cur.trackingId,
      ),
      NotificationModel(
        id: 'n_scan_$ts',
        targetRole: UserRole.manager,
        title: 'Collector updated $normalizedStatus',
        subtitle: '$actor scanned ${cur.trackingId}',
        timestamp: shortTime,
        category: 'info',
        trackingId: cur.trackingId,
      ),
    ]);
  }

  ParcelModel? updateParcelStatusViaScan({
    required String parcelId,
    required String nextStatus,
    required String location,
  }) {
    final idx = _parcels.indexWhere((p) => p.id == parcelId);
    if (idx == -1) return null;
    final cur = _parcels[idx];
    final now = _nowFormatted();
    final actor = _currentUser?.name ?? 'Aravind S.';
    final entry = ParcelStatusEntry(
      status: nextStatus,
      timestamp: now,
      location: location.trim(),
      actorName: actor,
      qrScanned: true,
    );

    final normalizedStatus = _normalizeStatusLabel(nextStatus);
    final updated = cur.copyWith(
      status: normalizedStatus,
      updatedAt: now,
      history: [entry, ...cur.history],
    );
    _parcels[idx] = updated;
    _appendScanNotifications(cur, normalizedStatus, location);
    notifyListeners();

    _enqueueSync(() async {
      final pid = _resolveIntId(parcelId);
      if (pid != null) {
        await repository.scanParcel(
          parcelId: pid,
          status: nextStatus,
          location: location.trim(),
          qrPayload: cur.qrPayload,
        );
      }
    });
    return updated;
  }

  void clearNotifications(UserRole role) {
    _notifications.removeWhere((n) => n.targetRole == role);
    notifyListeners();
    _enqueueSync(() => repository.clearNotifications());
  }

  String _nowFormatted() =>
      DateFormat('dd MMM yyyy • hh:mm a').format(DateTime.now());

  void _loadInitialData() {
    _branches.addAll(InitialSeedData.branches());
    _selectedBranchId = 'b2';
    _users.addAll(InitialSeedData.users());
    _selectedManagerId = 'u2';
    _selectedCollectorId = 'u6';
    _shops.addAll(InitialSeedData.shops());
    _hubs.addAll(InitialSeedData.hubs());
    _receivers.addAll(InitialSeedData.receivers());
    _messageTemplates.addAll(InitialSeedData.messageTemplates());
    _parcels.addAll(InitialSeedData.parcels());
    _selectedParcelId = 'p1';
    _notifications.addAll(InitialSeedData.notifications());
  }
}
