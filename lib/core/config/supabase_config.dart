/// Public client configuration for Supabase Auth.
/// Supply at build/run time with:
///   --dart-define=SUPABASE_URL=https://llarhagjvpdhwrzqkegk.supabase.co
///   --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_...
///
/// Never embed Supabase secret keys or database passwords in Flutter.
class SupabaseConfig {
  SupabaseConfig._();

  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://llarhagjvpdhwrzqkegk.supabase.co',
  );
  static const String _publishableEnv =
      String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_oyZQE5na6MCiZIOrjmrUqw_pcxGx9-d',
  );
  static const String _legacyAnonEnv =
      String.fromEnvironment('SUPABASE_ANON_KEY');

  static String get publishableKey =>
      _publishableEnv.isNotEmpty ? _publishableEnv : _legacyAnonEnv;

  static bool get isConfigured => url.isNotEmpty && publishableKey.isNotEmpty;

  static bool _initialized = false;

  static bool get isInitialized => _initialized;

  static void markInitialized() {
    _initialized = true;
  }
}
