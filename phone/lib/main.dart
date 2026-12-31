// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import 'src/library/library_preferences.dart';
import 'src/library/router.dart';
import 'src/link/link_providers.dart';
import 'src/player/channel_player.dart';
import 'src/player/player.dart';
import 'src/setup/setup_routes.dart';

const _playerChannel = MethodChannel('tsumige/player');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  final identity = await _playerChannel.invokeMethod<Map>('identity');
  final certificatePem = identity?['certificatePem'] as String? ?? '';
  final deviceName = identity?['deviceName'] as String? ?? '';
  final environment = await loadDefaultLinkEnvironment(
    deviceName: deviceName,
    certificatePem: certificatePem,
    discover: () async {
      final found = await _playerChannel.invokeMethod<List>('discover');
      return [for (final entry in found ?? []) if (entry is String) entry];
    },
  );
  final container = ProviderContainer(
    overrides: [
      ...await libraryPreferenceOverrides(),
      linkEnvironmentProvider.overrideWithValue(environment),
    ],
  );
  final player = ChannelPlayer(
    channel: _playerChannel,
    service: container.read(linkServiceProvider),
    playController: container.read(playProvider),
    onNotPaired: () => container.read(libraryProvider.notifier).refresh(),
  );
  player.bind();
  container.updateOverrides([
    playerClientProvider.overrideWithValue(player),
  ]);
  final refresh = SetupRefreshListenable(container);
  final router = buildPhoneRouter(refresh: refresh);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: _PhoneApp(router: router),
    ),
  );
}

class TsumigePhoneApp extends StatefulWidget {
  const TsumigePhoneApp({super.key});

  @override
  State<TsumigePhoneApp> createState() => _TsumigePhoneAppState();
}

class _TsumigePhoneAppState extends State<TsumigePhoneApp> {
  GoRouter? _router;
  SetupRefreshListenable? _refresh;
  ProviderContainer? _container;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final container = ProviderScope.containerOf(context);
    if (_container != container) {
      _refresh?.dispose();
      _router?.dispose();
      _container = container;
      SetupRefreshListenable? refresh;
      try {
        refresh = SetupRefreshListenable(container);
      } catch (_) {
        refresh = null;
      }
      _refresh = refresh;
      _router = buildPhoneRouter(refresh: refresh);
    }
  }

  @override
  void dispose() {
    _router?.dispose();
    _refresh?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = buildAppTheme(
      theme: kDefaultAppTheme,
      brightness: Brightness.dark,
      customSeed: const Color(0xFF7C7BFF),
    );
    return MaterialApp.router(
      title: 'Tsumige',
      theme: theme,
      darkTheme: theme,
      themeMode: ThemeMode.dark,
      routerConfig: _router ??= buildPhoneRouter(),
    );
  }
}

class _PhoneApp extends StatelessWidget {
  const _PhoneApp({required this.router});

  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    final theme = buildAppTheme(
      theme: kDefaultAppTheme,
      brightness: Brightness.dark,
      customSeed: const Color(0xFF7C7BFF),
    );
    return MaterialApp.router(
      title: 'Tsumige',
      theme: theme,
      darkTheme: theme,
      themeMode: ThemeMode.dark,
      routerConfig: router,
    );
  }
}
