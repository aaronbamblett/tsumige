// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

/// Camera permission behind a provider so tests can answer without a phone.
class ScanCameraPermission {
  const ScanCameraPermission({
    required this.requestCamera,
    required this.cameraStatus,
    required this.openSettings,
  });

  /// Asks once; true when the camera is granted.
  final Future<bool> Function() requestCamera;

  /// Reads the current status without asking.
  final Future<bool> Function() cameraStatus;

  /// Opens the app settings page.
  final Future<void> Function() openSettings;
}

Future<bool> _requestCamera() async =>
    (await Permission.camera.request()).isGranted;

Future<bool> _cameraStatus() async =>
    (await Permission.camera.status).isGranted;

Future<void> _openSettings() async {
  await openAppSettings();
}

final scanCameraPermissionProvider = Provider<ScanCameraPermission>(
  (_) => const ScanCameraPermission(
    requestCamera: _requestCamera,
    cameraStatus: _cameraStatus,
    openSettings: _openSettings,
  ),
);
