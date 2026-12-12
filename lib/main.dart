import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app.dart';
import 'core/config/supabase_config.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (SupabaseConfig.isConfigured) {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
    );
    SupabaseConfig.markInitialized();
  }

  final appState = AppState();
  await appState.restoreSession();

  runApp(
    ChangeNotifierProvider<AppState>.value(
      value: appState,
      child: const PerammanParcelApp(),
    ),
  );
}
