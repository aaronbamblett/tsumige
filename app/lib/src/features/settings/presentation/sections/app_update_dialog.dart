// Copyright (c) 2026 Contributors to the Suwayomi project
// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../../../constants/app_distribution.dart';
import '../../../../core/app_update.dart';
import '../../../../utils/desktop/app_instance.dart';
import '../../../library/domain/running_games.dart';
import 'about_section.dart';

/// Looks up a previously downloaded, verified update file. Overridable in tests.
final pendingAppUpdateFinderProvider = Provider<
    Future<File?> Function({
      required String version,
      required AppUpdateAsset asset,
    })>(
  (ref) => ({required version, required asset}) =>
      verifiedPendingUpdate(version: version, asset: asset),
);

/// Resolves the running AppImage. Overridable in tests.
final appImageTargetForUpdateProvider = Provider<Future<File?> Function()>(
  (ref) => () => linuxAppImageFile(),
);

/// Replaces the running AppImage. Overridable in tests.
final appImageReplacerForUpdateProvider =
    Provider<Future<bool> Function(File downloaded, File target, String digest)>(
  (ref) => (downloaded, target, digest) =>
      installLinuxAppImageUpdate(downloaded, target, digest),
);

Future<void> showAppUpdateDialog({
  required BuildContext context,
  required AppUpdateInfo update,
  void Function(bool skip)? onSkipChanged,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => _AppUpdateDialog(
      update: update,
      onSkipChanged: onSkipChanged,
    ),
  );
}

bool _desktopInstallRunning = false;

enum _SelfUpdateStage { download, downloading, install, installing, failed }

class _AppUpdateDialog extends ConsumerStatefulWidget {
  const _AppUpdateDialog({
    required this.update,
    this.onSkipChanged,
  });

  final AppUpdateInfo update;
  final void Function(bool skip)? onSkipChanged;

  @override
  ConsumerState<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends ConsumerState<_AppUpdateDialog> {
  var _stage = _SelfUpdateStage.download;
  var _skip = false;
  double? _progress;
  AppUpdateDownloadTask? _task;
  File? _file;
  var _installing = false;

  @override
  void initState() {
    super.initState();
    _reuseVerifiedDownload();
  }

  @override
  void dispose() {
    _task?.cancel();
    _task = null;
    super.dispose();
  }

  Future<void> _reuseVerifiedDownload() async {
    final asset = widget.update.asset;
    if (asset?.digest == null || isFlatpakEnvironment()) return;
    bool gate = false;
    try {
      gate = await ref.read(inAppSelfUpdateProvider.future);
    } catch (_) {
      return;
    }
    if (!gate || !mounted) return;
    final file = await ref.read(pendingAppUpdateFinderProvider)(
      version: widget.update.version.toString(),
      asset: asset!,
    );
    if (!mounted || file == null) return;
    if (_stage != _SelfUpdateStage.download || _task != null) return;
    setState(() {
      _file = file;
      _stage = _SelfUpdateStage.install;
    });
  }

  bool get _staged =>
      !isFlatpakEnvironment() &&
      widget.update.asset?.digest != null &&
      ref.watch(inAppSelfUpdateProvider).value == true;

  Future<void> _startDownload() async {
    final asset = widget.update.asset!;
    final task = _task = AppUpdateDownloadTask();
    setState(() {
      _stage = _SelfUpdateStage.downloading;
      _progress = null;
    });
    try {
      final file = await task.download(
        url: Uri.parse(asset.downloadUrl),
        version: widget.update.version.toString(),
        expectedSize: asset.size,
        expectedDigest: asset.digest!,
        dir: await appUpdateDir(),
        onProgress: (received, total) {
          if (!mounted || total <= 0) return;
          final percent = (received / total * 100).floor();
          final shown = _progress == null ? -1 : (_progress! * 100).floor();
          if (percent != shown) {
            setState(() => _progress = received / total);
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _file = file;
        _stage = _SelfUpdateStage.install;
      });
    } on AppUpdateCancelled {
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() => _stage = _SelfUpdateStage.failed);
    } finally {
      if (_task == task) _task = null;
    }
  }

  bool get _hasBlockingActivity =>
      ref.read(runningGamesProvider).isNotEmpty ||
      ref.read(pendingPlayCountProvider) > 0;

  void _stopBlocked() {
    if (mounted) setState(() => _stage = _SelfUpdateStage.install);
  }

  Future<void> _install() async {
    if (_installing) return;
    if (_hasBlockingActivity) {
      if (mounted) setState(() {});
      return;
    }
    final file = _file;
    if (file == null) return;
    final isWindows = !kIsWeb && Platform.isWindows;
    final isLinux = !kIsWeb && Platform.isLinux;
    if (!isWindows && !isLinux) return;
    if (_desktopInstallRunning) return;
    _installing = true;
    _desktopInstallRunning = true;
    var launched = false;
    try {
      if (isWindows) {
        setState(() => _stage = _SelfUpdateStage.installing);
        if (_hasBlockingActivity) {
          _stopBlocked();
          return;
        }
        final install = windowsInstallDir();
        final staging = await stageWindowsUpdate(
          file,
          install,
          widget.update.asset!.digest!,
        );
        if (staging == null) throw StateError('Staging failed');
        if (_hasBlockingActivity) {
          _stopBlocked();
          return;
        }
        await Process.start(
          p.join(staging.path, 'tsumige.exe'),
          const ['--finish-update'],
          mode: ProcessStartMode.detached,
        );
        await windowManager.close();
        launched = true;
        return;
      }
      if (isLinux) {
        setState(() => _stage = _SelfUpdateStage.installing);
        final target =
            await ref.read(appImageTargetForUpdateProvider)();
        if (target == null) throw StateError('AppImage path unavailable');
        if (_hasBlockingActivity) {
          _stopBlocked();
          return;
        }
        final replaced =
            await ref.read(appImageReplacerForUpdateProvider)(
          file,
          target,
          widget.update.asset!.digest!,
        );
        if (!replaced) throw StateError('AppImage install failed');
        if (_hasBlockingActivity) {
          _stopBlocked();
          return;
        }
        await deletePendingAppUpdate();
        await launchLinuxAppImageAfterExit(target);
        await windowManager.close();
        launched = true;
        return;
      }
    } catch (_) {
      await deletePendingAppUpdate();
      if (mounted) setState(() => _stage = _SelfUpdateStage.failed);
    } finally {
      if (!launched) {
        _installing = false;
        _desktopInstallRunning = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final staged = _staged;
    final blockedByPlay =
        ref.watch(runningGamesProvider).isNotEmpty ||
        ref.watch(pendingPlayCountProvider) > 0;
    final busy =
        staged &&
        (_stage == _SelfUpdateStage.downloading ||
            _stage == _SelfUpdateStage.installing);
    final releaseUri = Uri.parse(
      widget.update.releaseUrl ?? kLatestReleasePageUrl,
    );
    return PopScope(
      canPop: _stage != _SelfUpdateStage.installing,
      child: AlertDialog(
        title: const Text('Update available'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Tsumige v${widget.update.version} is available.'),
            if (busy)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(
                  value:
                      _stage == _SelfUpdateStage.installing ? null : _progress,
                ),
              ),
            if (staged && _stage == _SelfUpdateStage.failed)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Could not download or install the update. You can retry or download it from GitHub.',
                ),
              ),
            if (staged && _stage == _SelfUpdateStage.install && blockedByPlay)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Close the running game before updating.'),
              ),
            if (widget.onSkipChanged != null)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _skip,
                onChanged: (v) {
                  setState(() => _skip = v ?? false);
                  widget.onSkipChanged!(_skip);
                },
                title: const Text('Skip this version'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _stage == _SelfUpdateStage.installing
                ? null
                : () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
          if (!busy)
            staged
                ? IconButton(
                    icon: const Icon(FluentIcons.open_20_regular),
                    tooltip: 'Open on GitHub',
                    onPressed: () {
                      ref.read(githubUrlOpenerProvider)(releaseUri);
                      Navigator.of(context).pop();
                    },
                  )
                : FilledButton.icon(
                    onPressed: () {
                      ref.read(githubUrlOpenerProvider)(releaseUri);
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(FluentIcons.open_20_regular, size: 18),
                    label: const Text('GitHub'),
                  ),
          if (staged) _stagedAction(),
        ],
      ),
    );
  }

  Widget _stagedAction() {
    switch (_stage) {
      case _SelfUpdateStage.download:
        return FilledButton(
          onPressed: _startDownload,
          child: const Text('Download'),
        );
      case _SelfUpdateStage.downloading:
        final progress = _progress;
        return FilledButton(
          onPressed: null,
          child: Text(
            progress == null
                ? 'Downloading…'
                : 'Downloading ${(progress * 100).floor()}%',
          ),
        );
      case _SelfUpdateStage.install:
      case _SelfUpdateStage.installing:
        return FilledButton(
          onPressed: _stage == _SelfUpdateStage.installing ? null : _install,
          child: const Text('Install and restart'),
        );
      case _SelfUpdateStage.failed:
        return FilledButton(
          onPressed: _startDownload,
          child: const Text('Retry'),
        );
    }
  }
}
