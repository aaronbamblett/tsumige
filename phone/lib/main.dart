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
import 'src/phone_theme.dart';
import 'src/player/channel_player.dart';
import 'src/player/player.dart';
import 'src/setup/setup_routes.dart';

const _playerChannel = MethodChannel('tsumige/player');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  runApp(await buildPhoneApp());
}

// Everything between reading the identity and runApp; tests start here too.
Future<Widget> buildPhoneApp({
  MethodChannel channel = _playerChannel,
  LinkEnvironment? environment,
}) async {
  final identity = await channel.invokeMethod<Map>('identity');
  final certificatePem = identity?['certificatePem'] as String? ?? '';
  final deviceName = identity?['deviceName'] as String? ?? '';
  final env =
      environment ??
      await loadDefaultLinkEnvironment(
        deviceName: deviceName,
        certificatePem: certificatePem,
        discover: () async {
          final found = await channel.invokeMethod<List>('discover');
          return [for (final entry in found ?? []) if (entry is String) entry];
        },
      );
  final container = ProviderContainer(
    overrides: [
      ...await libraryPreferenceOverrides(),
      linkEnvironmentProvider.overrideWithValue(env),
      playerClientProvider.overrideWith((ref) {
        final player = ChannelPlayer(
          channel: channel,
          service: ref.watch(linkServiceProvider),
          playController: ref.watch(playProvider),
          onNotPaired: () => ref.read(libraryProvider.notifier).refresh(),
        );
        player.bind();
        return player;
      }),
    ],
  );
  container.read(playerClientProvider);
  final refresh = SetupRefreshListenable(container);
  final router = buildPhoneRouter(refresh: refresh);
  return UncontrolledProviderScope(
    container: container,
    child: TsumigePhoneApp(router: router),
  );
}

class TsumigePhoneApp extends StatelessWidget {
  const TsumigePhoneApp({super.key, required this.router});

  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    final theme = phoneTheme();
    return MaterialApp.router(
      title: 'Tsumige',
      theme: theme,
      darkTheme: theme,
      themeMode: ThemeMode.dark,
      routerConfig: router,
    );
  }
}
