// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'atomic_write.dart';
import 'host_platform.dart';
import 'paths.dart';

const phoneScreenScriptName = 'phone-screen.sh';

const _phoneDirName = 'phone';
const _nextFileName = 'next.json';

const _requestTtl = Duration(minutes: 2);

class PhoneSelection {
  PhoneSelection({required this.dir, DateTime Function()? clock})
    : clock = clock ?? (() => DateTime.now().toUtc());

  final DataDir dir;
  final DateTime Function() clock;

  Directory get _folder => Directory(p.join(dir.root, _phoneDirName));

  File get _file => File(p.join(_folder.path, _nextFileName));

  Future<void> write(String gameId) async {
    final payload = jsonEncode({
      'gameId': gameId,
      'requestedAt': clock().toUtc().toIso8601String(),
    });
    await _folder.create(recursive: true);
    await writeFileAtomically(_file, payload);
  }

  Future<String?> take() async {
    final Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(await _file.readAsString());
      if (decoded is! Map) return null;
      data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
    final gameId = data['gameId'];
    final requestedAt = data['requestedAt'];
    if (gameId is! String || requestedAt is! String) return null;
    final DateTime at;
    try {
      at = DateTime.parse(requestedAt);
    } catch (_) {
      return null;
    }
    final now = clock();
    if (at.isBefore(now.subtract(_requestTtl)) ||
        at.isAfter(now.add(_requestTtl))) {
      return null;
    }
    try {
      await writeFileAtomically(_file, '{}');
    } catch (_) {
      return null;
    }
    return gameId;
  }
}

class PhoneScreenHost {
  PhoneScreenHost({
    required this.dir,
    this.platform = const HostPlatform(HostOs.linux),
    Future<ProcessResult> Function(String, List<String>)? runCommand,
  }) : _runCommand = runCommand ?? Process.run;

  final DataDir dir;
  final HostPlatform platform;
  final Future<ProcessResult> Function(String, List<String>) _runCommand;

  String get scriptPath =>
      p.join(dir.root, _phoneDirName, phoneScreenScriptName);

  Future<int> attach() async {
    try {
      return await _runScript(const ['attach'], watchBus: true);
    } catch (_) {
      return 125;
    }
  }

  Future<bool> closeGame() async {
    try {
      return await _runScript(const ['close']) == 0;
    } catch (_) {
      return false;
    }
  }

  Future<bool> shown() async {
    try {
      return await _runScript(const ['shown']) == 0;
    } catch (_) {
      return false;
    }
  }

  Future<bool> gameRunning() async {
    try {
      return await _runScript(const ['running']) == 0;
    } catch (_) {
      return false;
    }
  }

  /// Completes only once the game has ended, never because a wait failed.
  Future<void> gameEnded() async {
    while (true) {
      try {
        if (await _runScript(const ['wait'], watchBus: true) == 0) return;
      } catch (_) {}
      await Future<void>.delayed(const Duration(seconds: 5));
    }
  }

  Future<bool> releaseGame() async {
    try {
      return await _runScript(const ['release']) == 0;
    } catch (_) {
      return false;
    }
  }

  // Inside a Flatpak the session lives on the host, so run the script there.
  Future<int> _runScript(List<String> args, {bool watchBus = false}) async {
    if (platform.inFlatpak) {
      final result = await _runCommand('flatpak-spawn', [
        '--host',
        if (watchBus) '--watch-bus',
        '--',
        scriptPath,
        ...args,
      ]);
      return result.exitCode;
    }
    final result = await _runCommand(scriptPath, args);
    return result.exitCode;
  }

  Future<String> install(String scriptText) async {
    final file = File(scriptPath);
    await file.parent.create(recursive: true);
    if (await file.exists()) {
      try {
        if ((await file.stat()).mode & 0x1FF == 0x1C0 &&
            await file.readAsString() == scriptText) {
          return file.path;
        }
      } catch (_) {}
    }
    await writeFileAtomically(file, scriptText, prepare: (tmp) async {
      final chmod = await Process.run('chmod', ['700', tmp.path]);
      if (chmod.exitCode != 0) {
        throw ProcessException('chmod', ['700', tmp.path]);
      }
    });
    return file.path;
  }
}
