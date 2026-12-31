// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../link/link_providers.dart';
import 'code_screen.dart';
import 'connecting_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'setup_screen.dart';

/// Route paths for first setup and settings. The main app mounts these
/// next to the library (which lives at `/`).
abstract final class SetupPaths {
  static const setup = '/setup';
  static const scan = '/setup/scan';
  static const code = '/setup/code';
  static const connecting = '/setup/connecting';
  static const settings = '/settings';
}

/// What the connecting screen pairs with: the scanned QR text or a typed code.
class PairingRequest {
  const PairingRequest.text(this.value) : isCode = false;
  const PairingRequest.code(this.value) : isCode = true;

  final String value;
  final bool isCode;
}

/// Redirect rule for the main app's router: no paired PC, or the PC answered
/// "not paired", leads to setup. A paired phone never stays on a setup page.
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
