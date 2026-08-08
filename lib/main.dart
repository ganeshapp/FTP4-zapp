import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'screens/home_shell.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Portrait-only on phones: the live-ride layout (fixed visualizer +
  // metric grid + controls) does not fit a ~390 px landscape height.
  // No-op on desktop.
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // Strava credentials (optional — the app runs fine without them; only
  // the Strava link/upload features need it).
  try {
    await dotenv.load(fileName: '.env');
  } catch (_) {
    // No .env bundled; StravaService.launchOAuth throws a helpful message.
  }

  // Desktop: sqflite needs the FFI factory.
  if (!kIsWeb && (Platform.isLinux || Platform.isMacOS || Platform.isWindows)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  runApp(const ProviderScope(child: Ftp4App()));
}

class Ftp4App extends StatelessWidget {
  const Ftp4App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FTP4',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: const HomeShell(),
    );
  }
}
