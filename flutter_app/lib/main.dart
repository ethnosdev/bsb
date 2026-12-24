import 'dart:io';

import 'package:bsb/app_state.dart';
import 'package:bsb/core/strings.dart';
import 'package:bsb/infrastructure/database.dart';
import 'package:bsb/infrastructure/reading_plan_service.dart';
import 'package:bsb/infrastructure/service_locator.dart';
import 'package:bsb/ui/home/home.dart';
import 'package:bsb/ui/settings/user_settings.dart';
import 'package:bsb/ui/tabs/tab_manager.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

@visibleForTesting
Future<void> initializeAppServices() async {
  sqfliteFfiInit();
  // Stage 1: Independent I/O initializers
  await Future.wait([
    getIt<DatabaseHelper>().init(),
    () async {
      final settings = getIt<UserSettings>();
      await settings.init();
      await settings.migrateAudioNarratorIfNeeded();
    }(),
    getIt<ReadingPlanService>().init(),
  ]);

  // Stage 2: Initializers depending on UserSettings and/or DatabaseHelper
  await Future.wait([
    getIt<TabManager>().init(),
    getIt<AppState>().init(),
    initAudioService(),
  ]);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  setupServiceLocator();
  try {
    await initializeAppServices();
    runApp(const MyApp());
  } catch (e, stack) {
    debugPrint('Fatal startup initialization error: $e\n$stack');
    runApp(
      StartupErrorApp(
        error: e,
        onRetry: () async {
          await initializeAppServices();
          runApp(const MyApp());
        },
      ),
    );
  }
}

class StartupErrorApp extends StatefulWidget {
  const StartupErrorApp({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final Future<void> Function() onRetry;

  @override
  State<StartupErrorApp> createState() => _StartupErrorAppState();
}

class _StartupErrorAppState extends State<StartupErrorApp> {
  late Object _currentError;
  bool _isRetrying = false;

  @override
  void initState() {
    super.initState();
    _currentError = widget.error;
  }

  bool _isLowStorageError(Object error) {
    return error is FileSystemException &&
        (error.osError?.errorCode == 28 ||
            error.message.toLowerCase().contains('no space'));
  }

  String _messageForError(Object error) {
    if (_isLowStorageError(error)) {
      return 'Not enough storage space to set up the Bible database. Please free up at least 70 MB of storage and try again.';
    }
    return 'Unable to load the Bible database. Please try again.';
  }

  Future<void> _handleRetry() async {
    setState(() {
      _isRetrying = true;
    });
    try {
      await widget.onRetry();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _currentError = e;
        _isRetrying = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: Strings.appName,
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      themeMode: ThemeMode.system,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline, size: 48),
                  const SizedBox(height: 16),
                  Text(
                    'Unable to Start BSB',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _messageForError(_currentError),
                    style: Theme.of(context).textTheme.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    key: const ValueKey('startup_retry_button'),
                    onPressed: _isRetrying ? null : _handleRetry,
                    child: _isRetrying
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final RouteObserver<ModalRoute<void>> routeObserver =
    RouteObserver<ModalRoute<void>>();

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final manager = getIt<AppState>();
  late final Listenable _themeListenable;

  @override
  void initState() {
    super.initState();
    _themeListenable = Listenable.merge([
      manager.themeNotifier,
      manager.appThemeIdNotifier,
      manager.customThemeNotifier,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeListenable,
      builder: (context, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorObservers: [routeObserver],
          title: Strings.appName,
          theme: manager.lightThemeData,
          darkTheme: manager.darkThemeData,
          themeMode: manager.themeMode,
          home: const HomePage(),
        );
      },
    );
  }
}
