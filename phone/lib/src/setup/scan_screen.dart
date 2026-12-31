// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:app_settings/app_settings.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../link/link_error.dart';
import '../link/link_providers.dart';
import '../link/pairing_text.dart';
import 'setup_routes.dart';

/// Camera picture for tests; null means the screen shows the real scanner.
typedef QrViewBuilder =
    Widget Function(ValueChanged<String> onScan, ValueChanged<bool> onPermission);

Future<void> openAppSettingsPage() =>
    AppSettings.openAppSettings(asAnotherTask: true);

final scanQrViewBuilderProvider = Provider<QrViewBuilder?>((_) => null);

final scanOpenSettingsProvider = Provider<Future<void> Function()>(
  (_) => openAppSettingsPage,
);

/// Foreign codes are ignored silently; ours stop the camera and move to pairing.
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen>
    with WidgetsBindingObserver {
  final _viewKey = GlobalKey<_RealQrViewState>();
  bool _denied = false;
  bool _leaving = false;
  bool _settingsOpened = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _denied && _settingsOpened) {
      _settingsOpened = false;
      setState(() => _denied = false);
    }
  }

  void _onScan(String text) {
    if (_leaving || _denied) {
      return;
    }
    final env = ref.read(linkEnvironmentProvider);
    try {
      PairingInfo.parse(text, allowLoopback: env.allowLoopback);
    } on LinkError {
      return;
    }
    _leaving = true;
    unawaited(() async {
      await _viewKey.currentState?.stop();
      if (!mounted) {
        return;
      }
      await context.push(
        SetupPaths.connecting,
        extra: PairingRequest.text(text),
      );
      if (!mounted) {
        return;
      }
      await _viewKey.currentState?.start();
      setState(() {
        _leaving = false;
        _generation++;
      });
    }());
  }

  void _onPermission(bool granted) {
    if (!granted && mounted && !_denied) {
      setState(() => _denied = true);
    }
  }

  Future<void> _openSettings() async {
    _settingsOpened = true;
    await ref.read(scanOpenSettingsProvider)();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final qrViewBuilder = ref.watch(scanQrViewBuilderProvider);
    final denied = _denied;
    return Scaffold(
      backgroundColor: const Color(0xFF100E1A),
      body: Stack(
        children: [
          if (!denied)
            Positioned.fill(
              child: KeyedSubtree(
                key: ValueKey(_generation),
                child:
                    qrViewBuilder?.call(_onScan, _onPermission) ??
                    _RealQrView(
                      key: _viewKey,
                      onScan: _onScan,
                      onPermission: _onPermission,
                    ),
              ),
            ),
          if (!denied) ...[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Container(
                  height: 200,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.72),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Container(
                  height: 340,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.72),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _RoundButton(
                      icon: FluentIcons.arrow_left_24_regular,
                      label: 'Back',
                      onPressed: () => context.pop(),
                    ),
                  ),
                ),
                Expanded(
                  child: denied
                      ? _Denied(openSettings: _openSettings)
                      : const Column(
                          children: [
                            Spacer(),
                            IgnorePointer(child: _Frame()),
                            Spacer(),
                          ],
                        ),
                ),
                if (!denied)
                  Text(
                    'Scan the QR code',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
                  child: BrandGlassButton(
                    icon: const Icon(FluentIcons.keyboard_24_regular),
                    onPressed: () => context.push(SetupPaths.code),
                    label: const Text(
                      'Enter code manually',
                      style: TextStyle(fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RealQrView extends StatefulWidget {
  const _RealQrView({
    super.key,
    required this.onScan,
    required this.onPermission,
  });

  final ValueChanged<String> onScan;
  final ValueChanged<bool> onPermission;

  @override
  State<_RealQrView> createState() => _RealQrViewState();
}

class _RealQrViewState extends State<_RealQrView> {
  final _qrKey = GlobalKey(debugLabel: 'setup-scanner');
  QRViewController? _controller;
  StreamSubscription<Barcode>? _scanSub;

  Future<void> stop() async {
    await _scanSub?.cancel();
    _scanSub = null;
    await _controller?.stopCamera();
  }

  Future<void> start() async {
    if (_scanSub != null) {
      return;
    }
    await _controller?.resumeCamera();
    final controller = _controller;
    if (controller != null) {
      _scanSub = controller.scannedDataStream.listen(_report);
    }
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => QRView(
    key: _qrKey,
    formatsAllowed: const [BarcodeFormat.qrcode],
    onQRViewCreated: _onView,
    onPermissionSet: (controller, granted) =>
        widget.onPermission(granted),
  );

  void _onView(QRViewController controller) {
    _controller = controller;
    _scanSub?.cancel();
    _scanSub = controller.scannedDataStream.listen(_report);
  }

  void _report(Barcode scan) {
    final code = scan.code;
    if (code != null) {
      widget.onScan(code);
    }
  }
}

class _Frame extends StatelessWidget {
  const _Frame();

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    Widget corner(Border border, Alignment alignment) => Align(
      alignment: alignment,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(border: border),
      ),
    );
    BorderSide side() => BorderSide(color: accent, width: 4);
    return SizedBox(
      width: 280,
      height: 280,
      child: Stack(
        children: [
          Center(
            child: Container(
              height: 2,
              margin: const EdgeInsets.symmetric(horizontal: 34),
              color: accent,
            ),
          ),
          corner(
            Border(top: side(), left: side()),
            Alignment.topLeft,
          ),
          corner(
            Border(top: side(), right: side()),
            Alignment.topRight,
          ),
          corner(
            Border(bottom: side(), left: side()),
            Alignment.bottomLeft,
          ),
          corner(
            Border(bottom: side(), right: side()),
            Alignment.bottomRight,
          ),
        ],
      ),
    );
  }
}

class _Denied extends StatelessWidget {
  const _Denied({required this.openSettings});

  final Future<void> Function() openSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        const Spacer(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 48),
          child: Text(
            'The camera is needed to scan the QR code. Allow it in the settings, or enter the code by hand.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, height: 1.5, color: scheme.onSurface),
          ),
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 48),
          child: BrandButton(
            onPressed: openSettings,
            label: const Text('Open settings', style: TextStyle(fontSize: 15)),
          ),
        ),
        const Spacer(),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.onSurface.withValues(alpha: 0.06),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: IconButton(
              padding: EdgeInsets.zero,
              iconSize: 22,
              color: scheme.onSurface,
              icon: Icon(icon),
              onPressed: onPressed,
            ),
          ),
        ),
      ),
    );
  }
}
