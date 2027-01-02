// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:qr_code_scanner_plus/qr_code_scanner_plus.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../link/link_error.dart';
import '../link/link_providers.dart';
import '../link/pairing_text.dart';
import 'scan_permission.dart';
import 'setup_routes.dart';

/// Camera picture for tests; null means the screen shows the real scanner.
typedef QrViewBuilder =
    Widget Function(
      ValueChanged<String> onScan,
      ValueChanged<bool> onPermission, [
      ScanCamera? camera,
    ]);

/// Pause/resume handle the scanner view fills in. The screen calls it when
/// leaving for pairing or manual entry; the test stand-in records instead.
class ScanCamera {
  Future<void> Function()? pauseView;
  Future<void> Function()? resumeView;

  Future<void> pause() => pauseView?.call() ?? Future.value();

  Future<void> resume() => resumeView?.call() ?? Future.value();
}

final scanQrViewBuilderProvider = Provider<QrViewBuilder?>((_) => null);

/// Foreign codes are ignored silently; ours pause the camera and move to pairing.
class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key});

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen>
    with WidgetsBindingObserver {
  final _camera = ScanCamera();
  bool? _granted;
  bool _leaving = false;
  bool _settingsOpened = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _askOnce());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _askOnce() async {
    final granted = await ref.read(scanCameraPermissionProvider).requestCamera();
    if (!mounted) {
      return;
    }
    setState(() => _granted = granted);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _settingsOpened) {
      _settingsOpened = false;
      unawaited(_recheckAfterSettings());
    }
  }

  Future<void> _recheckAfterSettings() async {
    final granted = await ref.read(scanCameraPermissionProvider).cameraStatus();
    if (!mounted) {
      return;
    }
    setState(() => _granted = granted);
  }

  Future<void> _leaveFor(Future<dynamic> Function() push) async {
    try {
      await _camera.pause();
    } catch (_) {
      // A failing pause must not swallow a good scan.
    }
    if (!mounted) {
      return;
    }
    try {
      await push();
    } finally {
      try {
        await _camera.resume();
      } catch (_) {
        // The camera may be gone; stay usable and accept new scans anyway.
      } finally {
        if (mounted) {
          setState(() => _leaving = false);
        } else {
          _leaving = false;
        }
      }
    }
  }

  void _onScan(String text) {
    if (_leaving || _granted != true) {
      return;
    }
    final env = ref.read(linkEnvironmentProvider);
    try {
      PairingInfo.parse(text, allowLoopback: env.allowLoopback);
    } on LinkError {
      return;
    }
    _leaving = true;
    unawaited(
      _leaveFor(
        () => context.push(
          SetupPaths.connecting,
          extra: PairingRequest.text(text),
        ),
      ),
    );
  }

  void _openCode() {
    if (_leaving) {
      return;
    }
    _leaving = true;
    unawaited(_leaveFor(() => context.push(SetupPaths.code)));
  }

  void _onPermission(bool granted) {
    if (!granted && mounted && _granted != false) {
      setState(() => _granted = false);
    }
  }

  Future<void> _openSettings() async {
    _settingsOpened = true;
    await ref.read(scanCameraPermissionProvider).openSettings();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final qrViewBuilder = ref.watch(scanQrViewBuilderProvider);
    final granted = _granted;
    final denied = granted == false;
    final scanning = granted == true;
    return Scaffold(
      backgroundColor: const Color(0xFF100E1A),
      body: Stack(
        children: [
          if (scanning)
            Positioned.fill(
              child:
                  qrViewBuilder?.call(_onScan, _onPermission, _camera) ??
                  _RealQrView(
                    onScan: _onScan,
                    onPermission: _onPermission,
                    camera: _camera,
                  ),
            ),
          if (scanning) ...[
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
                      : scanning
                      ? const Column(
                          children: [
                            Spacer(),
                            IgnorePointer(child: _Frame()),
                            Spacer(),
                          ],
                        )
                      : const SizedBox.shrink(),
                ),
                if (scanning)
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
                    onPressed: _openCode,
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
    required this.onScan,
    required this.onPermission,
    required this.camera,
  });

  final ValueChanged<String> onScan;
  final ValueChanged<bool> onPermission;
  final ScanCamera? camera;

  @override
  State<_RealQrView> createState() => _RealQrViewState();
}

class _RealQrViewState extends State<_RealQrView> {
  final _qrKey = GlobalKey(debugLabel: 'setup-scanner');
  QRViewController? _controller;
  StreamSubscription<Barcode>? _scanSub;

  @override
  void initState() {
    super.initState();
    widget.camera?.pauseView = pause;
    widget.camera?.resumeView = resume;
  }

  Future<void> pause() async {
    await _scanSub?.cancel();
    _scanSub = null;
    await _controller?.pauseCamera();
  }

  Future<void> resume() async {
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
    if (widget.camera?.pauseView == pause) {
      widget.camera?.pauseView = null;
    }
    if (widget.camera?.resumeView == resume) {
      widget.camera?.resumeView = null;
    }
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
