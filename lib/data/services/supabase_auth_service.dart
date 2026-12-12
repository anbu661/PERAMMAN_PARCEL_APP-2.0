import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/config/supabase_config.dart';

enum SupabaseSessionEventType {
  signedIn,
  tokenRefreshed,
  signedOut,
}

class SupabaseSessionEvent {
  const SupabaseSessionEvent({
    required this.type,
    this.accessToken,
  });

  final SupabaseSessionEventType type;
  final String? accessToken;
}

class SupabaseAuthResult {
  const SupabaseAuthResult({
    this.accessToken,
    this.errorMessage,
    this.isNetworkError = false,
  });

  final String? accessToken;
  final String? errorMessage;
  final bool isNetworkError;

  bool get isSuccess => errorMessage == null && accessToken != null;
}

/// Thin wrapper around `supabase_flutter` GoTrue auth for Flutter & tests.
class SupabaseAuthService {
  bool get isActive => SupabaseConfig.isInitialized;

  bool get hasValidSession {
    if (!isActive) return false;
    final session = Supabase.instance.client.auth.currentSession;
    return session != null && !session.isExpired;
  }

  String? get currentAccessToken {
    if (!isActive) return null;
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null || session.isExpired) return null;
    return session.accessToken;
  }

  Stream<SupabaseSessionEvent> get onAuthStateChange {
    if (!isActive) {
      return const Stream<SupabaseSessionEvent>.empty();
    }
    return Supabase.instance.client.auth.onAuthStateChange.map((data) {
      final type = switch (data.event) {
        AuthChangeEvent.signedOut => SupabaseSessionEventType.signedOut,
        AuthChangeEvent.tokenRefreshed =>
          SupabaseSessionEventType.tokenRefreshed,
        _ => SupabaseSessionEventType.signedIn,
      };
      return SupabaseSessionEvent(
        type: type,
        accessToken: data.session?.accessToken,
      );
    });
  }

  Future<SupabaseAuthResult> signInWithPassword({
    required String email,
    required String password,
  }) async {
    if (!isActive) {
      return const SupabaseAuthResult(
          errorMessage: 'Supabase is not initialized.');
    }
    try {
      final res = await Supabase.instance.client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final token = res.session?.accessToken;
      if (token == null || token.isEmpty) {
        return const SupabaseAuthResult(
          errorMessage: 'Supabase session could not be established.',
        );
      }
      return SupabaseAuthResult(accessToken: token);
    } on AuthException catch (e) {
      final lower = e.message.toLowerCase();
      final isNet = lower.contains('socket') ||
          lower.contains('failed host lookup') ||
          lower.contains('clientexception') ||
          lower.contains('timeout') ||
          lower.contains('network');
      return SupabaseAuthResult(
        errorMessage: e.message,
        isNetworkError: isNet,
      );
    } catch (_) {
      return const SupabaseAuthResult(
        errorMessage: 'Unable to reach Supabase authentication server.',
        isNetworkError: true,
      );
    }
  }

  Future<String?> updatePassword(String newPassword) async {
    if (!isActive || !hasValidSession) return null;
    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: newPassword),
      );
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (_) {
      return 'Unable to update Supabase password.';
    }
  }

  Future<void> signOut() async {
    if (!isActive) return;
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {}
  }
}
