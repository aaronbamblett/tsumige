// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../link/link_error.dart';
import '../link/link_providers.dart';
import 'setup_routes.dart';

/// Runs the pairing and waits: it can take 20 seconds. On success the
/// redirect sends the phone to the library. Each failure is one line with
/// a Try again button; the system back gesture leaves at any time.
class ConnectingScreen extends ConsumerStatefulWidget {
  const ConnectingScreen({super.key, required this.request});

  final PairingRequest request;

  @override
  ConsumerState<ConnectingScreen> createState() => _ConnectingScreenState();
}

class _ConnectingScreenState extends ConsumerState<ConnectingScreen> {
  String? _error;
  bool _running = true;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  Future<void> _connect() async {
    setState(() {
      _error = null;
      _running = true;
    });
    final request = widget.request;
    String? failure;
    try {
      final env = ref.read(linkEnvironmentProvider);
      final pairing = ref.read(pairedPcProvider.notifier);
      if (request.isCode) {
        await pairing.pairWithCode(
          request.value,
          env.deviceName,
          env.certificatePem,
        );
      } else {
        await pairing.pairWithText(
          request.value,
          env.deviceName,
          env.certificatePem,
        );
      }
    } on LinkCodeExpired {
      failure = 'That code has expired.';
    } on LinkOffline {
      failure = "Your PC can't be reached.";
    } on LinkError {
      failure = 'Pairing failed.';
    }
    if (!mounted) {
      return;
    }
    if (failure == null) {
      context.go('/');
      return;
    }
    setState(() {
      _error = failure;
      _running = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final error = _error;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 48),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (error == null) ...[
                CircularProgressIndicator(color: scheme.primary),
                const SizedBox(height: 26),
                Text(
                  'Connecting to your PC…',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 17, color: scheme.onSurface),
                ),
              ] else ...[
                Icon(
                  FluentIcons.error_circle_24_regular,
                  size: 40,
                  color: scheme.error,
                ),
                const SizedBox(height: 16),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, color: scheme.onSurface),
                ),
                const SizedBox(height: 26),
                BrandButton(
                  onPressed: _running ? null : _connect,
                  label: const Text(
                    'Try again',
                    style: TextStyle(fontSize: 15),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
