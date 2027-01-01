// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'src/core/http_overrides.dart';
import 'src/core/legacy_migration.dart';
import 'src/features/library/data/library_repository.dart';
import 'src/features/library/domain/launch_actions.dart';
import 'src/features/remote_play/remote_play_controller.dart';
import 'src/features/settings/presentation/appearance/widgets/app_theme_selector/app_theme_providers.dart';
import 'src/features/settings/widgets/app_theme_mode_tile/app_theme_mode_tile.dart';
import 'src/l10n/generated/app_localizations.dart';
import 'src/routes/router.dart';
import 'src/utils/app_scroll_behavior.dart';
import 'src/utils/desktop/app_instance.dart';
import 'src/utils/desktop/desktop_fullscreen.dart';
import 'src/utils/desktop/desktop_window.dart';
import 'src/utils/desktop/linux_autostart.dart';
import 'src/utils/desktop/linux_tray.dart';
import 'src/utils/platform/platform_runtime.dart';
import 'src/utils/prefs/app_prefs.dart';
import 'src/utils/prefs/prefs_mixin.dart';
import 'src/utils/startup_time.dart';
import 'package:tsumige_shared/tsumige_shared.dart';
import 'src/widgets/app_error_app.dart';
import 'src/widgets/desktop/linux_window_frame.dart';
import 'src/widgets/tsumige_logo.dart';

const List<LocalizationsDelegate<dynamic>> _appLocalizationsDelegates = [
  AppLocalizations.delegate,
  // gen-l10n registers flutter/material's delegates, not material_ui's.
  ...GlobalMaterialLocalizations.delegates,
];

Widget tsumigeRouterBuilder(BuildContext context, Widget? child) {
  final wrapped = FToastBuilder()(context, child);
  return _DesktopWindowHost(child: wrapped);
}

class _DesktopWindowHost extends StatefulWidget {
  const _DesktopWindowHost({required this.child});

  final Widget child;

  @override
  State<_DesktopWindowHost> createState() => _DesktopWindowHostState();
}

class _DesktopWindowHostState extends State<_DesktopWindowHost> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (!isDesktopPlatform || isMacOSRuntime) return false;
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.f11) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        keys.isShiftPressed) {
      return false;
    }
    unawaited(toggleDesktopFullscreen());
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (isLinuxRuntime) {
      return LinuxWindowFrame(child: widget.child);
    }
    return widget.child;
  }
}

Future<int> playRequestedGame(
  ProviderContainer container,
  String gameId, {
  void Function(String message)? log,
}) => container.read(launchActionsProvider).playById(gameId, log: log);

Future<int> playRequestedOnPhone(
  ProviderContainer container,
  int width,
  int height, {
  void Function(String message)? log,
}) =>
    container.read(launchActionsProvider).playOnPhone(width, height, log: log);

// Installed beside the executable, not bundled as a Flutter asset.
Future<Uint8List> loadTrayIcon() async {
  try {
    return await File(
      p.join(
        p.dirname(Platform.resolvedExecutable),
        'data',
        'tsumige-256.png',
      ),
    ).readAsBytes();
  } catch (_) {
    return Uint8List(0);
  }
}

/// App entry. Never loads the library: the root widget does that through
/// [libraryProvider] so startup always lands on a loading, error, or library
/// screen instead of failing before the first frame.
Future<void> main() async {
  appMainEntry = DateTime.now();
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = TsumigeHttpOverrides();
  final env = Platform.environment;
  if (Platform.isLinux) {
    try {
      await migrateLegacyDataDir(env);
    } catch (e) {
      debugPrint('Legacy data migration failed: $e');
    }
    try {
      await migrateLegacyPrefsFile(env);
    } catch (e) {
      debugPrint('Legacy prefs migration failed: $e');
    }
  }
  final prefs = await SharedPreferences.getInstance();
  if (Platform.isLinux) {
    try {
      await migrateLaunchPrefix(prefs, env);
    } catch (e) {
      debugPrint('Legacy prefix migration failed: $e');
    }
  }
  final container = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
  );
  RemotePlayController remotePlay() =>
      container.read(remotePlayControllerProvider.notifier);
  var showWindowOnStartup = true;
  final appReadyToShow = Completer<void>();
  Future<void> showTsumigeWindow() async {
    await appReadyToShow.future;
    unawaited(remotePlay().startup());
    await showDesktopWindow();
  }

  AppInstance? appInstance;
  LinuxTray? tray;
  if (Platform.isLinux) {
    appInstance = AppInstance(
      onPlayWithLog: (gameId, log) =>
          playRequestedGame(container, gameId, log: log),
      onPhonePlay: (width, height, log) async {
        final code = await playRequestedOnPhone(
          container,
          width,
          height,
          log: log,
        );
        unawaited(remotePlay().pokeAfterPhonePlay());
        return code;
      },
      onShowWindow: showTsumigeWindow,
      onPendingChanged: (count) =>
          container.read(pendingPlayCountProvider.notifier).setCount(count),
      onAppQuit: () => remotePlay().shutdown(),
    );
    showWindowOnStartup = await appInstance.init();
    tray = LinuxTray(
      iconPng: await loadTrayIcon(),
      onOpen: (_) => showTsumigeWindow(),
      onQuit: () => quitDesktopApp(),
    );
    unawaited(tray.start());
    final startupEntry = StartupEntry(
      prefs: prefs,
      autostart: LinuxAutostart(
        platform: container.read(hostPlatformProvider),
      ),
      wanted: () => container.read(runAtStartupProvider),
      onRefused: () =>
          container.read(runAtStartupProvider.notifier).set(false),
    );
    unawaited(startupEntry.sync());
    container.listen(runAtStartupProvider, (_, _) {
      unawaited(startupEntry.sync());
    });
  }
  bool staysInTray() =>
      !desktopQuitRequested &&
      container.read(minimizeToTrayProvider) &&
      ((tray?.isShown ?? false) || container.read(remotePlayEnabledProvider));
  await initDesktopWindow(
    prefs,
    showOnStartup: showWindowOnStartup,
    shouldHideOnClose: appInstance == null
        ? null
        : () =>
              appInstance!.hasPendingPlay ||
              container.read(launchActionsProvider).phoneGameId != null ||
              staysInTray(),
    onAppQuit: () => remotePlay().shutdown(),
    onHide: appInstance == null
        ? null
        : () => appInstance!.setResident(staysInTray()),
  );
  registerFontLicenses();
  runApp(
    UncontrolledProviderScope(container: container, child: const TsumigeApp()),
  );
  unawaited(() async {
    if (Platform.isLinux) {
      // The library screen recovers too, but a hidden start may not build it.
      try {
        await container.read(startupRecoveryProvider.future);
      } catch (e) {
        debugPrint('Startup recovery failed: $e');
      }
    }
    await remotePlay().startup();
  }());
  appReadyToShow.complete();
  if (Platform.isLinux && showWindowOnStartup) {
    await ensureDesktopWindowVisible();
  }
}

class TsumigeApp extends ConsumerWidget {
  const TsumigeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider);
    final appTheme = ref.watch(appThemeKeyProvider) ?? kDefaultAppTheme;
    final customSeed = ref.watch(customThemeColorProvider) ?? 0xFF7C7BFF;
    final theme = buildAppTheme(
      theme: appTheme,
      brightness: Brightness.light,
      customSeed: Color(customSeed),
    );
    final darkTheme = buildAppTheme(
      theme: appTheme,
      brightness: Brightness.dark,
      customSeed: Color(customSeed),
    );
    final themeMode = ref.watch(appThemeModeProvider) ?? ThemeMode.system;
    // Show the error screen while a retry is pending too: Riverpod re-runs a
    // failed load on a timer, during which the state is loading-with-error,
    // and a corrupt library would otherwise sit on an empty window.
    if (library.hasError) {
      return AppErrorApp(error: library.error!);
    }
    return library.when(
      loading: () => MaterialApp(
        builder: (context, child) =>
            _DesktopWindowHost(child: child ?? const SizedBox.shrink()),
        theme: theme,
        darkTheme: darkTheme,
        themeMode: themeMode,
        scrollBehavior: const AppScrollBehavior(),
        localizationsDelegates: _appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TsumigeLogoShimmer(
                size: MediaQuery.sizeOf(context).shortestSide * 0.35,
              ),
            ),
          ),
        ),
      ),
      error: (error, _) => AppErrorApp(error: error),
      data: (_) => MaterialApp.router(
        builder: tsumigeRouterBuilder,
        theme: theme,
        darkTheme: darkTheme,
        themeMode: themeMode,
        scrollBehavior: const AppScrollBehavior(),
        localizationsDelegates: _appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: ref.watch(routerProvider),
      ),
    );
  }
}
