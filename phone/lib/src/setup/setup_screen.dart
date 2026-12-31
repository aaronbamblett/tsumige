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

import '../link/link_providers.dart';
import 'setup_routes.dart';

/// First screen: what to do on the PC, then the scan button. When the PC
/// answered "not paired", one line above the steps says so.
class SetupScreen extends ConsumerWidget {
  const SetupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final notPaired = ref.watch(libraryProvider).notPaired;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 92, left: 32, right: 32),
                child: Column(
                  children: [
                    Image.asset(
                      'assets/icon/tsumige_mark.png',
                      package: 'tsumige_shared',
                      width: 132,
                      height: 132,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Tsumige',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: Text(
                        'Stream games from your computer with Tsumige.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.45,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (notPaired) ...[
                      const SizedBox(height: 16),
                      Text(
                        'This phone is no longer paired with your computer.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: scheme.error),
                      ),
                    ],
                    const SizedBox(height: 52),
                    _Step(
                      number: '1',
                      child: Text(
                        'Open Tsumige on your computer',
                        style: TextStyle(
                          fontSize: 15.5,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _Step(
                      number: '2',
                      child: Text.rich(
                        TextSpan(
                          style: TextStyle(
                            fontSize: 15.5,
                            color: scheme.onSurface,
                          ),
                          children: const [
                            TextSpan(text: 'Go to '),
                            TextSpan(
                              text: 'Settings',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            TextSpan(text: ' > '),
                            TextSpan(
                              text: 'Remote Play',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            TextSpan(text: ' and turn it on'),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _Step(
                      number: '3',
                      child: Text(
                        'Scan the QR code',
                        style: TextStyle(
                          fontSize: 15.5,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
              child: BrandButton(
                height: 52,
                icon: const Icon(FluentIcons.scan_qr_code_24_regular),
                onPressed: () => context.push(SetupPaths.scan),
                label: const Text('Scan QR code', style: TextStyle(fontSize: 15)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.child});

  final String number;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill =
        BrandColors.of(context).navSelectedFill ?? scheme.primaryContainer;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
            child: Text(
              number,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: child),
        ],
      ),
    );
  }
}
