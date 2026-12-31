// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'app_update.dart';
import 'host_platform.dart';
import 'paths.dart';
import 'phone_play.dart';

class PhoneHostException implements Exception {
  const PhoneHostException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PhoneDevice {
  const PhoneDevice({required this.id, required this.name});

  final String id;
  final String name;
}

typedef PhoneHostCommandRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> args, {
      String? workingDirectory,
      Map<String, String>? environment,
    });

String? pickBindAddress(
  String routeTable,
  Map<String, List<String>> addressesByInterface,
) {
  String? bestIface;
  int? bestMetric;
  for (final line in const LineSplitter().convert(routeTable)) {
    final cols = line.trim().split(RegExp(r'\s+'));
    if (cols.length < 7) continue;
    if (cols[1] == 'Destination' || cols[1] != '00000000') continue;
    final metric = int.tryParse(cols[6]);
    if (metric == null) continue;
    if (bestMetric == null || metric < bestMetric) {
      bestMetric = metric;
      bestIface = cols[0];
    }
  }
  if (bestIface == null) return null;
  final addresses = addressesByInterface[bestIface];
  if (addresses == null) return null;
  for (final address in addresses) {
    if (_isUsableIPv4(address)) return address;
  }
  return null;
}

bool _isUsableIPv4(String address) {
  if (address.startsWith('127.')) return false;
  final parts = address.split('.');
  if (parts.length != 4) return false;
  for (final part in parts) {
    final value = int.tryParse(part);
    if (value == null || value < 0 || value > 255) return false;
  }
  return true;
}

String _shQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

String _cleanPhoneName(String name) {
  var clean = name.trim().replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '');
  if (clean.length > 64) clean = clean.substring(0, 64);
  return clean.isEmpty ? 'Phone' : clean;
}

String? _singleCertificate(String pem) {
  final text = pem.trim();
  const begin = '-----BEGIN CERTIFICATE-----';
  const end = '-----END CERTIFICATE-----';
  if (!text.startsWith(begin) || !text.endsWith(end)) return null;
  final inner = text.substring(begin.length, text.length - end.length);
  if (inner.contains('-----BEGIN') || inner.contains('-----END')) {
    return null;
  }
  try {
    base64.decode(inner.replaceAll(RegExp(r'\s'), ''));
  } catch (_) {
    return null;
  }
  return text;
}

String _newUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0F) | 0x40;
  bytes[8] = (bytes[8] & 0x3F) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}'
      '-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _randomToken() {
  const chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final random = Random.secure();
  return List.generate(32, (_) => chars[random.nextInt(chars.length)]).join();
}

/// Tsumige's own private copy of Sunshine, kept away from the user's own
/// Sunshine install, settings and ports.
class PhoneHost {
  PhoneHost({
    required this.dir,
    required this.platform,
    PhoneHostCommandRunner? runCommand,
    http.Client? httpClient,
    http.Client Function()? downloadClientFactory,
    Future<String?> Function()? addressLookup,
    Future<void> Function(Duration)? wait,
    Map<String, String>? environment,
    String? resolvedExecutable,
    String Function()? localHostname,
    bool? isX64,
    this.sunshineVersion = PhoneHost.pinnedVersion,
    this.sunshineUrl = PhoneHost.pinnedUrl,
    this.sunshineSize = PhoneHost.pinnedSize,
    this.sunshineDigest = PhoneHost.pinnedDigest,
  }) : _runner = runCommand ?? Process.run,
       _httpClient = httpClient ?? http.Client(),
       _downloadClientFactory = downloadClientFactory ?? http.Client.new,
       _addressLookup = addressLookup ?? _defaultAddressLookup,
       _wait = wait ?? Future.delayed,
       _environment = environment ?? Platform.environment,
       _resolvedExecutable =
           resolvedExecutable ?? Platform.resolvedExecutable,
       _localHostname = localHostname ?? (() => Platform.localHostname) {
    _isX64 = isX64;
  }

  static const pinnedVersion = '2026.1230.171251';
  static const pinnedUrl =
      'https://github.com/LizardByte/Sunshine/releases/download/'
      'v2026.1230.171251/Sunshine_2026.1230.171251_x86_64.AppImage';
  static const pinnedSize = 47757816;
  static const pinnedDigest =
      'sha256:fcd0c912ebe93e0e5a06903062588bdabd6b7c3970b05e968c66fc64a1a929a8';

  static const phonePort = 48189;
  static const unitName = 'tsumige-sunshine';
  static const unitService = 'tsumige-sunshine.service';

  final DataDir dir;
  final HostPlatform platform;
  final String sunshineVersion;
  final String sunshineUrl;
  final int sunshineSize;
  final String sunshineDigest;

  final PhoneHostCommandRunner _runner;
  final http.Client _httpClient;
  final http.Client Function() _downloadClientFactory;
  final Future<String?> Function() _addressLookup;
  final Future<void> Function(Duration) _wait;
  final Map<String, String> _environment;
  final String _resolvedExecutable;
  final String Function() _localHostname;
  bool? _isX64;

  static var _extractSeq = 0;

  Future<void> _tail = Future<void>.value();
  void Function()? _cancelInstall;

  Future<T> _enqueue<T>(Future<T> Function() work) {
    final done = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        done.complete(await work());
      } catch (error, stack) {
        done.completeError(error, stack);
      }
    });
    return done.future;
  }

  Directory get _hostDir => Directory(p.join(dir.root, 'phone', 'host'));

  Directory get _settingsDir => Directory(p.join(_hostDir.path, 'sunshine'));

  Directory get _appDir =>
      Directory(p.join(_hostDir.path, 'app-$sunshineVersion'));

  Directory get _unpackedDir =>
      Directory(p.join(_appDir.path, 'squashfs-root'));

  String get _sunshineBinary =>
      p.join(_unpackedDir.path, 'usr', 'bin', 'sunshine');

  File get _settingsFile =>
      File(p.join(_settingsDir.path, 'sunshine.conf'));

  File get _appsFile => File(p.join(_settingsDir.path, 'apps.json'));

  File get _stateFile =>
      File(p.join(_settingsDir.path, 'sunshine_state.json'));

  File get _certificateFile =>
      File(p.join(_settingsDir.path, 'credentials', 'cacert.pem'));

  String get _prepPath => p.join(_hostDir.path, 'sunshine-prep.sh');
  String get _playPath => p.join(_hostDir.path, 'sunshine-play.sh');
  String get _finishPath => p.join(_hostDir.path, 'sunshine-finish.sh');

  bool get isSupported => platform.isLinux && (_isX64 ?? isLinuxX64);

  bool get isInstalled => File(_sunshineBinary).existsSync();

  Future<bool> get isRunning async {
    try {
      final result = await _runHost('systemctl', [
        '--user',
        'is-active',
        '--quiet',
        unitService,
      ]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  void cancelInstall() => _cancelInstall?.call();

  Future<void> install({void Function(int received, int total)? onProgress}) {
    return _enqueue(() => _install(onProgress: onProgress));
  }

  Future<void> start(String screenScript) {
    return _enqueue(() => _start(screenScript));
  }

  Future<void> stop() => _enqueue(_stop);

  Future<void> addPhone(String name, String certificatePem) {
    return _enqueue(() => _editPhones((root) {
      final certificate = _singleCertificate(certificatePem);
      if (certificate == null) {
        throw const PhoneHostException('That certificate is not valid.');
      }
      final clean = _cleanPhoneName(name);
      final devices = _namedDevices(root);
      for (final device in devices) {
        if (device['cert'] == certificate) {
          device['name'] = clean;
          device['uuid'] ??= _newUuid();
          return;
        }
      }
      devices.add({
        'name': clean,
        'cert': certificate,
        'uuid': _newUuid(),
        'enabled': true,
      });
    }));
  }

  Future<void> removePhone(String id) {
    return _enqueue(() => _editPhones((root) {
      _namedDevices(root).removeWhere((device) => device['uuid'] == id);
    }));
  }

  Future<List<PhoneDevice>> phones() async {
    late Map<String, dynamic> state;
    try {
      state = await _readState();
    } catch (_) {
      return [];
    }
    final root = state['root'];
    if (root is! Map) return [];
    final devices = root['named_devices'];
    if (devices is! List) return [];
    final found = <PhoneDevice>[];
    for (final entry in devices) {
      if (entry is! Map) continue;
      final id = entry['uuid'];
      final name = entry['name'];
      if (id is String && name is String) {
        found.add(PhoneDevice(id: id, name: name));
      }
    }
    return found;
  }

  Future<String?> serverCertificate() async {
    try {
      return await _certificateFile.readAsString();
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _defaultAddressLookup() async {
    try {
      final table = await File('/proc/net/route').readAsString();
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      final byName = <String, List<String>>{
        for (final item in interfaces)
          item.name: [for (final a in item.addresses) a.address],
      };
      return pickBindAddress(table, byName);
    } catch (_) {
      return null;
    }
  }

  Future<ProcessResult> _runHost(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) {
    if (!platform.inFlatpak) {
      return _runner(
        executable,
        args,
        workingDirectory: workingDirectory,
        environment: environment,
      );
    }
    final wrapped = <String>['--host'];
    if (workingDirectory != null) {
      wrapped.add('--directory=$workingDirectory');
    }
    for (final entry in (environment ?? const {}).entries) {
      wrapped.add('--env=${entry.key}=${entry.value}');
    }
    wrapped.add('--');
    wrapped.add(executable);
    wrapped.addAll(args);
    return _runner('flatpak-spawn', wrapped);
  }

  void _throwIfDollar() {
    if (dir.root.contains(r'$')) {
      throw const PhoneHostException(
        'The data folder path cannot contain "\$".',
      );
    }
  }

  Future<void> _ensureHostDir() async {
    await _hostDir.create(recursive: true);
    final chmod = await Process.run('chmod', ['700', _hostDir.path]);
    if (chmod.exitCode != 0) {
      throw const PhoneHostException('Could not prepare the Sunshine folder.');
    }
  }

  Future<void> _install({void Function(int, int)? onProgress}) async {
    if (!isSupported) {
      throw const PhoneHostException(
        'Phone play is not supported on this computer.',
      );
    }
    _throwIfDollar();
    if (isInstalled) return;
    await _ensureHostDir();
    final target = File(
      p.join(_hostDir.path, 'sunshine-$sunshineVersion.AppImage'),
    );
    final part = File('${target.path}.part');
    Directory? staged;
    var createdTarget = false;
    final client = _downloadClientFactory();
    var cancelled = false;
    late void Function() cancelThis;
    cancelThis = () {
      cancelled = true;
      try {
        client.close();
      } catch (_) {}
    };
    _cancelInstall = cancelThis;
    try {
      final output = part.openWrite();
      try {
        await streamVerifiedDownload(
          client: client,
          url: Uri.parse(sunshineUrl),
          expectedSize: sunshineSize,
          expectedDigest: sunshineDigest,
          output: output,
          onProgress: onProgress ?? (_, _) {},
          throwIfCancelled: () {
            if (cancelled) throw const AppUpdateCancelled();
          },
        );
        await output.close();
      } catch (_) {
        await output.close();
        rethrow;
      }
      final file = await part.rename(target.path);
      createdTarget = true;
      final chmod = await Process.run('chmod', ['700', file.path]);
      if (chmod.exitCode != 0) {
        throw const PhoneHostException('Could not install Sunshine.');
      }
      staged = Directory(
        p.join(_hostDir.path, '.extract-$pid.${_extractSeq++}'),
      );
      await staged.create(recursive: true);
      final extracted = await _runHost(file.path, const [
        '--appimage-extract',
      ], workingDirectory: staged.path);
      if (extracted.exitCode != 0) {
        throw const PhoneHostException('Could not install Sunshine.');
      }
      if (!File(_stagedBinary(staged)).existsSync()) {
        throw const PhoneHostException('Could not install Sunshine.');
      }
      await staged.rename(_appDir.path);
      staged = null;
      await file.delete();
      createdTarget = false;
    } catch (error) {
      if (cancelled) {
        throw const PhoneHostException('Sunshine install was cancelled.');
      }
      if (error is PhoneHostException) rethrow;
      throw const PhoneHostException('Could not install Sunshine.');
    } finally {
      if (_cancelInstall == cancelThis) _cancelInstall = null;
      try {
        client.close();
      } catch (_) {}
      if (staged != null) {
        try {
          if (await staged.exists()) {
            await staged.delete(recursive: true);
          }
        } catch (_) {}
      }
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      if (createdTarget) {
        try {
          if (await target.exists()) await target.delete();
        } catch (_) {}
      }
    }
  }

  String _stagedBinary(Directory staged) =>
      p.join(staged.path, 'squashfs-root', 'usr', 'bin', 'sunshine');

  Future<void> _start(String screenScript) async {
    if (!isSupported) {
      throw const PhoneHostException(
        'Phone play is not supported on this computer.',
      );
    }
    _throwIfDollar();
    if (await isRunning) return;
    await _ensureHostDir();
    final address = await _addressLookup();
    if (address == null || address.isEmpty) {
      throw const PhoneHostException(
        'This PC is not connected to a network.',
      );
    }
    await _writeSettings(address);
    await PhoneScreenHost(dir: dir).install(screenScript);
    await _writeWrappers();
    await _writeAppsFile();
    await _ensureLogin();
    await _launch(address);
  }

  Future<void> _launch(String address) async {
    final started = await _runHost('systemd-run', [
      '--user',
      '--quiet',
      '--collect',
      '--unit=$unitName',
      '-p',
      'TimeoutStopSec=30',
      '-p',
      'WorkingDirectory=${_unpackedDir.path}',
      '--setenv=CONFIGURATION_DIRECTORY=${_hostDir.path}',
      // With 1, Sunshine copies the user's own settings folder and deletes it.
      '--setenv=SUNSHINE_MIGRATE_CONFIG=0',
      _sunshineBinary,
    ]);
    if (started.exitCode != 0) {
      throw const PhoneHostException('Could not start Sunshine.');
    }
    final uri = Uri.parse('http://$address:$phonePort/serverinfo');
    for (var i = 0; i < 40; i++) {
      try {
        final response = await _httpClient
            .get(uri)
            .timeout(const Duration(seconds: 5));
        if (response.statusCode == 200) return;
      } catch (_) {}
      await _wait(const Duration(milliseconds: 500));
    }
    try {
      await _stop();
    } catch (_) {}
    throw const PhoneHostException('Sunshine did not start in time.');
  }

  Future<void> _stop() async {
    try {
      await _runHost('systemctl', ['--user', 'stop', unitService]);
    } catch (_) {}
  }

  Future<void> _writeSettings(String address) async {
    final lines = [
      'port = $phonePort',
      'bind_address = $address',
      'origin_web_ui_allowed = pc',
      'upnp = disabled',
      'system_tray = disabled',
      'sunshine_name = ${_localHostname()} (Tsumige)',
      'capture = portal',
      'output_name = Virtual-tsumige',
    ];
    await _settingsDir.create(recursive: true);
    await writeFileAtomically(_settingsFile, '${lines.join('\n')}\n');
  }

  String _tsumigeCommand() {
    if (platform.inFlatpak) return 'flatpak run app.tsumige.Tsumige';
    if (platform.inAppImage) {
      final image = _environment['APPIMAGE'];
      if (image != null && image.isNotEmpty) return _shQuote(image);
    }
    return _shQuote(_resolvedExecutable);
  }

  Future<void> _writeWrappers() async {
    final screen = PhoneScreenHost(dir: dir).scriptPath;
    final tsumige = _tsumigeCommand();
    final files = {
      _prepPath:
          '#!/usr/bin/env bash\n'
          'TSUMIGE_SUNSHINE_UNIT=$unitService exec ${_shQuote(screen)} up '
          r'"$SUNSHINE_CLIENT_WIDTH" "$SUNSHINE_CLIENT_HEIGHT"'
          '\n',
      _playPath:
          '#!/usr/bin/env bash\n'
          'exec $tsumige --phone-play '
          r'"${SUNSHINE_CLIENT_WIDTH}x${SUNSHINE_CLIENT_HEIGHT}"'
          '\n',
      _finishPath:
          '#!/usr/bin/env bash\n'
          'exec ${_shQuote(screen)} finish\n',
    };
    for (final entry in files.entries) {
      await writeFileAtomically(File(entry.key), entry.value);
      final chmod = await Process.run('chmod', ['700', entry.key]);
      if (chmod.exitCode != 0) {
        throw const PhoneHostException('Could not start Sunshine.');
      }
    }
  }

  Future<void> _writeAppsFile() async {
    final apps = {
      'env': <String, String>{},
      'apps': [
        {
          'name': 'Tsumige',
          'prep-cmd': [
            {
              'do': _shQuote(_prepPath),
              'undo': _shQuote(_finishPath),
            },
          ],
          'cmd': _shQuote(_playPath),
          'auto-detach': false,
          'wait-all': true,
          'exit-timeout': 15,
        },
      ],
    };
    await _settingsDir.create(recursive: true);
    await writeFileAtomically(_appsFile, jsonEncode(apps));
  }

  Future<void> _ensureLogin() async {
    var hasUsername = false;
    try {
      final data = jsonDecode(await _stateFile.readAsString());
      if (data is Map) {
        final username = data['username'];
        hasUsername = username is String && username.isNotEmpty;
      }
    } catch (_) {}
    if (hasUsername) return;
    try {
      await _runHost(_sunshineBinary, [
        '--creds',
        _randomToken(),
        _randomToken(),
      ], workingDirectory: _unpackedDir.path, environment: {
        'CONFIGURATION_DIRECTORY': _hostDir.path,
        'SUNSHINE_MIGRATE_CONFIG': '0',
      });
    } catch (_) {
      throw const PhoneHostException('Could not start Sunshine.');
    }
  }

  Future<Map<String, dynamic>> _readState() async {
    final text = await _stateFile.readAsString();
    final data = jsonDecode(text);
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    throw const PhoneHostException('Could not read the phone list.');
  }

  List<Map<String, dynamic>> _namedDevices(Map<String, dynamic> root) {
    final live = <Map<String, dynamic>>[];
    final current = root['named_devices'];
    if (current is List) {
      for (final entry in current) {
        if (entry is Map<String, dynamic>) {
          live.add(entry);
        } else if (entry is Map) {
          live.add(Map<String, dynamic>.from(entry));
        }
      }
    }
    root['named_devices'] = live;
    return live;
  }

  Future<void> _writeState(Map<String, dynamic> state) async {
    await _settingsDir.create(recursive: true);
    await writeFileAtomically(_stateFile, jsonEncode(state));
    final chmod = await Process.run('chmod', ['600', _stateFile.path]);
    if (chmod.exitCode != 0) {
      throw const PhoneHostException('Could not save the phone list.');
    }
  }

  Future<void> _editPhones(
    void Function(Map<String, dynamic> root) mutate,
  ) async {
    final wasRunning = await isRunning;
    if (wasRunning) await _stop();
    try {
      Map<String, dynamic> state;
      try {
        state = await _readState();
      } catch (_) {
        if (await _stateFile.exists()) rethrow;
        state = <String, dynamic>{};
      }
      final stored = state['root'];
      late Map<String, dynamic> rootMap;
      if (stored is Map<String, dynamic>) {
        rootMap = stored;
      } else if (stored is Map) {
        rootMap = Map<String, dynamic>.from(stored);
        state['root'] = rootMap;
      } else {
        rootMap = <String, dynamic>{
          'uniqueid': _newUuid(),
          'named_devices': <Map<String, dynamic>>[],
        };
        state['root'] = rootMap;
      }
      mutate(rootMap);
      await _writeState(state);
    } finally {
      if (wasRunning) {
        final address = await _addressLookup();
        if (address == null || address.isEmpty) {
          throw const PhoneHostException(
            'This PC is not connected to a network.',
          );
        }
        await _launch(address);
      }
    }
  }
}
