// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'host_platform.dart';
import 'paths.dart';

const phoneRunTag = 'phone';

const phoneScreenScriptName = 'phone-screen.sh';

const _phoneDirName = 'phone';
const _nextFileName = 'next.json';

const _requestTtl = Duration(minutes: 2);

int _tmpSeq = 0;

String _uniqueTmp(String path) => '$path.$pid.${++_tmpSeq}.tmp';

Future<void> _writeAtomically(File target, String content) async {
  final tmp = File(_uniqueTmp(target.path));
  try {
    await tmp.writeAsString(content, flush: true);
    await tmp.rename(target.path);
  } catch (_) {
    try {
      await tmp.delete();
    } catch (_) {}
    rethrow;
  }
}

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
    await _writeAtomically(_file, payload);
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
      await _writeAtomically(_file, '{}');
    } catch (_) {
      return null;
    }
    return gameId;
  }
}

class PhoneScreenResult {
  const PhoneScreenResult({required this.success, required this.stderr});

  final bool success;
  final String stderr;
}

class PhoneScreenHost {
  PhoneScreenHost({
    required this.dir,
    required this.platform,
    Future<ProcessResult> Function(String executable, List<String> args)?
    runProcess,
  }) : runProcess = runProcess ?? Process.run;

  final DataDir dir;
  final HostPlatform platform;
  final Future<ProcessResult> Function(String executable, List<String> args)
  runProcess;

  String get scriptPath =>
      p.join(dir.root, _phoneDirName, phoneScreenScriptName);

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
    await _writeAtomically(file, scriptText);
    final chmod = await Process.run('chmod', ['700', file.path]);
    if (chmod.exitCode != 0) {
      throw ProcessException('chmod', ['700', file.path]);
    }
    return file.path;
  }

  Future<PhoneScreenResult> place() => _run('place');

  Future<PhoneScreenResult> close() => _run('close');

  Future<PhoneScreenResult> _run(String action) async {
    final String executable;
    final List<String> args;
    if (platform.inFlatpak) {
      executable = 'flatpak-spawn';
      args = ['--host', scriptPath, action, phoneRunTag];
    } else {
      executable = scriptPath;
      args = [action, phoneRunTag];
    }
    try {
      final result = await runProcess(executable, args);
      if (result.exitCode != 0) {
        return PhoneScreenResult(
          success: false,
          stderr: '${result.stderr}'.trim(),
        );
      }
      return PhoneScreenResult(
        success: true,
        stderr: '${result.stderr}'.trim(),
      );
    } catch (e) {
      return PhoneScreenResult(success: false, stderr: '$e'.trim());
    }
  }
}
