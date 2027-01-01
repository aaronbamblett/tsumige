// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../../../core/phone_host.dart';
import '../../../core/phone_link.dart';
import '../../../utils/prefs/app_prefs.dart';
import '../../settings/presentation/sections/settings_widgets.dart';
import '../remote_play_controller.dart';
import '../remote_play_qr.dart';

const _pairSteps = [
  TextSpan(text: 'Open Tsumige on your phone'),
  TextSpan(
    children: [
      TextSpan(text: 'Tap '),
      TextSpan(
        text: 'Scan QR code',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
    ],
  ),
  TextSpan(text: 'Point your phone at this screen'),
];

String _expiryText(DateTime expiresAt) {
  final seconds = expiresAt
      .difference(DateTime.now().toUtc())
      .inSeconds
      .clamp(0, 300);
  return 'Expires in ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class RemotePlaySection extends ConsumerStatefulWidget {
  const RemotePlaySection({super.key});

  @override
  ConsumerState<RemotePlaySection> createState() => _RemotePlaySectionState();
}

class _RemotePlaySectionState extends ConsumerState<RemotePlaySection> {
  PairingCode? _code;
  Timer? _tick;
  StreamSubscription<PhoneDevice>? _pairedSub;
  AppLifecycleListener? _lifecycle;
  bool _hidden = false;
  late final PhoneLink _link = ref.read(remotePlayLinkProvider);

  RemotePlayController get _controller =>
      ref.read(remotePlayControllerProvider.notifier);

  @override
  void initState() {
    super.initState();
    _pairedSub = _link.paired.listen((_) => _requestCode(force: true));
    _lifecycle = AppLifecycleListener(
      onHide: _onHidden,
      onPause: _onHidden,
      onShow: _onShown,
      onResume: _onShown,
    );
    _requestCode();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _pairedSub?.cancel();
    _lifecycle?.dispose();
    try {
      _link.cancelPairingCode();
    } catch (_) {}
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    final code = _code;
    if (code == null) {
      _requestCode();
      return;
    }
    if (!DateTime.now().toUtc().isAfter(code.expiresAt)) {
      setState(() {});
      return;
    }
    _requestCode(force: true);
  }

  void _onHidden() {
    _hidden = true;
    try {
      _link.cancelPairingCode();
    } catch (_) {}
    if (mounted && _code != null) setState(() => _code = null);
  }

  void _onShown() {
    if (!_hidden) return;
    _hidden = false;
    _requestCode(force: true);
  }

  void _requestCode({bool force = false}) {
    if (_hidden) return;
    if (!force && _code != null) return;
    if (ref.read(remotePlayControllerProvider).phase != RemotePlayPhase.on) {
      return;
    }
    try {
      final code = _link.newPairingCode();
      if (mounted) setState(() => _code = code);
    } on PhoneHostException {
      // The link dropped away; the next tick tries again.
    }
  }

  Future<void> _unpair(PhoneDevice device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Unpair ${device.name}?'),
        content: const Text('This phone will no longer connect to this PC.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Unpair'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _controller.unpair(device.id);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(remotePlayControllerProvider);
    final enabled = ref.watch(remotePlayEnabledProvider);
    ref.listen<RemotePlayState>(remotePlayControllerProvider, (_, next) {
      if (next.phase == RemotePlayPhase.on) _requestCode();
      if (next.phase != RemotePlayPhase.on && _code != null) {
        setState(() => _code = null);
      }
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroup(
          title: 'Enable Remote Play',
          subtitle: enabled
              ? 'Your phone can connect while Tsumige is open or in the system tray.'
              : 'Play your visual novels on your phone, on your home network.',
          control: Switch(
            key: const Key('remote-play-switch'),
            value: enabled,
            onChanged: (value) async {
              if (value) {
                await _controller.enable();
              } else if (state.phase == RemotePlayPhase.downloading) {
                await _controller.cancelDownload();
              } else {
                await _controller.disable();
              }
            },
          ),
        ),
        ..._body(context, state),
      ],
    );
  }

  List<Widget> _body(BuildContext context, RemotePlayState state) {
    switch (state.phase) {
      case RemotePlayPhase.off:
        return const [
          Text(
            'Remote Play uses Sunshine, a separate free program. '
            'Tsumige downloads its own copy (48 MB).',
            key: Key('remote-play-note'),
          ),
        ];
      case RemotePlayPhase.downloading:
        final progress = state.progress;
        return [
          SettingsGroup(
            title: 'Sunshine',
            divider: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(
                  key: const Key('remote-play-progress'),
                  value: progress,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        progress == null
                            ? 'Downloading…'
                            : 'Downloading ${(progress * 100).round()}%',
                      ),
                    ),
                    BrandGlassButton(
                      key: const Key('remote-play-cancel'),
                      height: 40,
                      expand: false,
                      onPressed: () => _controller.cancelDownload(),
                      label: const Text('Cancel'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ];
      case RemotePlayPhase.starting:
        return [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Starting Sunshine…',
                  key: Key('remote-play-starting'),
                ),
              ),
              BrandGlassButton(
                key: const Key('remote-play-cancel'),
                height: 40,
                expand: false,
                onPressed: () => _controller.disable(),
                label: const Text('Cancel'),
              ),
            ],
          ),
        ];
      case RemotePlayPhase.on:
        return [
          if (!state.offline) _pairGroup(context, state, code: _code),
          if (state.offline) ...[
            const SizedBox(height: 12),
            const Text(
              'This PC is not connected to a network. Trying again soon.',
              key: Key('remote-play-offline'),
            ),
          ],
          if (state.phones.isNotEmpty) ...[
            const SizedBox(height: 16),
            _devicesGroup(context, state),
          ],
        ];
      case RemotePlayPhase.failed:
        return [
          Row(
            children: [
              Expanded(
                child: Text(
                  state.message ?? 'Remote Play could not be started.',
                  key: const Key('remote-play-message'),
                ),
              ),
              BrandGlassButton(
                key: const Key('remote-play-retry'),
                height: 40,
                expand: false,
                onPressed: () => _controller.retry(),
                label: const Text('Retry'),
              ),
            ],
          ),
        ];
    }
  }

  Widget _stepText(int i) => Text.rich(_pairSteps[i]);

  Widget _pairGroup(
    BuildContext context,
    RemotePlayState state, {
    PairingCode? code,
  }) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final navFill = BrandColors.of(context).navSelectedFill;
    final numBg = navFill ?? theme.colorScheme.primaryContainer;
    final numFg = navFill != null
        ? theme.colorScheme.onSurface
        : theme.colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Pair a phone', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 12),
                  for (var i = 0; i < _pairSteps.length; i++) ...[
                    Row(
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: numBg,
                          ),
                          child: Text(
                            '${i + 1}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: numFg,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: _stepText(i)),
                      ],
                    ),
                    if (i < _pairSteps.length - 1) const SizedBox(height: 14),
                  ],
                  if (code != null) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Or enter this code on your phone',
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      code.manual,
                      key: const Key('remote-play-code'),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _expiryText(code.expiresAt),
                      key: const Key('remote-play-expiry'),
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ],
              ),
            ),
            if (code != null) ...[
              const SizedBox(width: 24),
              RemotePlayQr(text: code.text),
            ],
          ],
        ),
        if (state.phones.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Divider(
              height: 1,
              color: theme.colorScheme.outlineVariant,
            ),
          ),
      ],
    );
  }

  Widget _devicesGroup(BuildContext context, RemotePlayState state) {
    final accent = brandBrightAccent(Theme.of(context).colorScheme);
    return SettingsGroup(
      title: 'Paired devices',
      divider: false,
      child: Column(
        key: const Key('remote-play-devices'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state.message != null && !state.offline)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Text(
                state.message!,
                key: const Key('remote-play-unpair-message'),
              ),
            ),
          for (final device in state.phones)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Row(
                children: [
                  Icon(
                    FluentIcons.phone_24_regular,
                    size: 22,
                    color: accent,
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: Text(device.name)),
                  BrandGlassButton(
                    key: Key('remote-play-unpair-${device.id}'),
                    height: 40,
                    expand: false,
                    onPressed: () => _unpair(device),
                    label: const Text('Unpair'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
