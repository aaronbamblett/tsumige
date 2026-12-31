// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../link/link_providers.dart';
import '../link/paired_pc.dart';
import 'code_screen.dart';
import 'connecting_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'setup_screen.dart';

/// Route paths for first setup and settings, mounted next to the library at `/`.
abstract final class SetupPaths {
  static const setup = '/setup';
  static const scan = '/setup/scan';
  static const code = '/setup/code';
  static const connecting = '/setup/connecting';
  static const settings = '/settings';
}

/// The scanned QR text or the typed code that the connecting screen pairs with.
class PairingRequest {
  const PairingRequest.text(this.value) : isCode = false;
  const PairingRequest.code(this.value) : isCode = true;

  final String value;
  final bool isCode;
}

/// Without a paired PC, or after the PC answered "not paired", any page is setup.
String? setupRedirect(BuildContext context, GoRouterState state) {
  final container = ProviderScope.containerOf(context);
  final paired = container.read(pairedPcProvider);
  final notPaired = container.read(libraryProvider).notPaired;
  final loc = state.uri.path;
  final inSetup =
      loc == SetupPaths.setup || loc.startsWith('${SetupPaths.setup}/');
  if (paired == null || notPaired) {
    return inSetup ? null : SetupPaths.setup;
  }
  if (inSetup) {
    return '/';
  }
  return null;
}

/// Notifies the router when the paired PC or the "not paired" flag changes.
class SetupRefreshListenable extends ChangeNotifier {
  SetupRefreshListenable(ProviderContainer container) {
    _paired = container.listen<PairedPc?>(
      pairedPcProvider,
      (_, _) => notifyListeners(),
    );
    _notPaired = container.listen<bool>(
      libraryProvider.select((library) => library.notPaired),
      (_, _) => notifyListeners(),
    );
  }

  late final ProviderSubscription<PairedPc?> _paired;
  late final ProviderSubscription<bool> _notPaired;

  @override
  void dispose() {
    _paired.close();
    _notPaired.close();
    super.dispose();
  }
}

/// The setup, scanner, code entry and settings routes.
List<GoRoute> setupRoutes() => [
  GoRoute(path: SetupPaths.setup, builder: (context, state) => const SetupScreen()),
  GoRoute(path: SetupPaths.scan, builder: (context, state) => const ScanScreen()),
  GoRoute(path: SetupPaths.code, builder: (context, state) => const CodeScreen()),
  GoRoute(
    path: SetupPaths.connecting,
    redirect: (context, state) =>
        state.extra is PairingRequest ? null : SetupPaths.setup,
    builder: (context, state) =>
        ConnectingScreen(request: state.extra as PairingRequest),
  ),
  GoRoute(
    path: SetupPaths.settings,
    builder: (context, state) => const SettingsScreen(),
  ),
];
