// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'app_update.dart';
import 'atomic_write.dart';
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

typedef PhoneHostCommandRunner = Future<ProcessResult> Function(
  String executable,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
});

String? pickBindAddress(
  String routeTable,
  Map<String, List<String>> addressesByInterface,
  Map<String, int> interfaceTypes,
) {
  String? bestIface;
  int? bestMetric;
  for (final line in const LineSplitter().convert(routeTable)) {
    final cols = line.trim().split(RegExp(r'\s+'));
    if (cols.length < 8) continue;
    if (cols[1] == 'Destination' || cols[1] != '00000000') continue;
    if (cols[7] != '00000000') continue;
    if (interfaceTypes[cols[0]] != 1) continue;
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
  final parts = address.split('.');
  if (parts.length != 4) return false;
  final octets = [for (final part in parts) int.tryParse(part)];
  if (octets.any((o) => o == null || o < 0 || o > 255)) return false;
  if (octets[0] == 10) return true;
  if (octets[0] == 172 && octets[1]! >= 16 && octets[1]! <= 31) return true;
  if (octets[0] == 192 && octets[1] == 168) return true;
  return false;
}

String _shQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

String _dq(String value) => '"$value"';

/// A phone name as Sunshine and the link server store it: trimmed, without
/// control characters, at most 64 characters, never empty.
String cleanPhoneName(String name) {
  var clean = name.trim().replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '');
  if (clean.length > 64) clean = clean.substring(0, 64);
  return clean.isEmpty ? 'Phone' : clean;
}

/// The DER bytes of one PEM certificate, or null for anything else.
/// The phone link server reuses this to check certificates and hash them.
List<int>? singleCertificateDer(String pem) {
  final text = pem.trim();
  const begin = '-----BEGIN CERTIFICATE-----';
  const end = '-----END CERTIFICATE-----';
  if (!text.startsWith(begin) || !text.endsWith(end)) return null;
  final inner = text.substring(begin.length, text.length - end.length);
  if (inner.contains('-----BEGIN') || inner.contains('-----END')) {
    return null;
  }
  try {
    return base64.decode(inner.replaceAll(RegExp(r'\s'), ''));
  } catch (_) {
    return null;
  }
}

String? _singleCertificate(String pem) {
  if (singleCertificateDer(pem) == null) return null;
  return pem.trim();
}

/// Sunshine's own certificate and key for this PC's private host.
File phoneCertificateFile(DataDir dir) => File(
  p.join(dir.root, 'phone', 'host', 'sunshine', 'credentials', 'cacert.pem'),
);

File phonePrivateKeyFile(DataDir dir) => File(
  p.join(dir.root, 'phone', 'host', 'sunshine', 'credentials', 'cakey.pem'),
);

String _newUuid() => const Uuid().v4();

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
       _resolvedExecutable = resolvedExecutable ?? Platform.resolvedExecutable,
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

  // Below 32768 to avoid Linux ephemeral ports.
  static const phonePort = 28089;
  static const phoneHttpsPort = phonePort - 5;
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
  int _stops = 0;
  Future<ProcessResult>? _launching;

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

  File get _settingsFile => File(p.join(_settingsDir.path, 'sunshine.conf'));

  File get _appsFile => File(p.join(_settingsDir.path, 'apps.json'));

  File get _stateFile => File(p.join(_settingsDir.path, 'sunshine_state.json'));

  File get _certificateFile => phoneCertificateFile(dir);

  String get _prepPath => p.join(_hostDir.path, 'sunshine-prep.sh');
  String get _playPath => p.join(_hostDir.path, 'sunshine-play.sh');
  String get _finishPath => p.join(_hostDir.path, 'sunshine-finish.sh');

  bool get isSupported => platform.isLinux && (_isX64 ?? isLinuxX64);

  bool get isInstalled => File(_sunshineBinary).existsSync();

  Future<bool> get isRunning => _enqueue(_isActive);

  Future<bool> _isActive() async {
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

  static const defaultReadyTimeout = Duration(seconds: 20);

  Future<void> start(String screenScript) {
    final stops = _stops;
    return _enqueue(() => _start(screenScript, stops: stops));
  }

  Future<String?> lookupAddress() => _addressLookup();

  /// Whether a network interface still holds [address]; true when unreadable.
  Future<bool> hasAddress(String address) async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      return interfaces.any(
        (item) => item.addresses.any((a) => a.address == address),
      );
    } catch (_) {
      return true;
    }
  }

  /// For quitting: skips the queue and does not wait for Sunshine to end.
  Future<void> stopSoon() async {
    _stops++;
    try {
      await _launching;
    } catch (_) {}
    try {
      await _runHost('systemctl', [
        '--user',
        'stop',
        '--no-block',
        unitService,
      ]);
    } catch (_) {}
  }

  /// Also ends a start that is waiting or still queued.
  Future<void> stop() {
    _stops++;
    return _enqueue(_stop);
  }

  void _throwIfStopped(int stops) {
    if (stops != _stops) {
      throw const PhoneHostException('Sunshine was stopped.');
    }
  }

  Future<PhoneDevice> addPhone(String name, String certificatePem) {
    PhoneDevice? added;
    return _editPhones((root) {
      final certificate = _singleCertificate(certificatePem);
      if (certificate == null) {
        throw const PhoneHostException('That certificate is not valid.');
      }
      final clean = cleanPhoneName(name);
      final devices = _namedDevices(root);
      for (final device in devices) {
        if (device['cert'] == certificate) {
          device['name'] = clean;
          final kept = device['uuid'];
          final id = kept is String ? kept : _newUuid();
          device['uuid'] = id;
          added = PhoneDevice(id: id, name: clean);
          return;
        }
      }
      final id = _newUuid();
      devices.add({
        'name': clean,
        'cert': certificate,
        'uuid': id,
        'enabled': true,
      });
      added = PhoneDevice(id: id, name: clean);
    }).then((_) => added!);
  }

  Future<void> removePhone(String id) {
    return _editPhones((root) {
      _namedDevices(root).removeWhere((device) => device['uuid'] == id);
    });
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

  File get certificateFile => _certificateFile;

  File get privateKeyFile => phonePrivateKeyFile(dir);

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
      final types = <String, int>{};
      for (final item in interfaces) {
        try {
          final text = await File('/sys/class/net/${item.name}/type')
              .readAsString();
          types[item.name] = int.parse(text.trim());
        } catch (_) {}
      }
      return pickBindAddress(table, byName, types);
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

  void _throwIfBadDataDir() {
    if (dir.root.contains(r'$')) {
      throw const PhoneHostException(
        'The data folder path cannot contain "\$".',
      );
    }
    if (dir.root.contains('"')) {
      throw const PhoneHostException(
        'The data folder path cannot contain a double quote.',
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
    _throwIfBadDataDir();
    if (isInstalled) return;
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
      await _ensureHostDir();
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
      if (cancelled) throw const AppUpdateCancelled();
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

  Future<void> _start(String screenScript, {required int stops}) async {
    if (!isSupported) {
      throw const PhoneHostException(
        'Phone play is not supported on this computer.',
      );
    }
    _throwIfBadDataDir();
    if (!isInstalled) {
      throw const PhoneHostException('Sunshine is not installed.');
    }
    if (await _isActive()) return;
    await _ensureHostDir();
    final address = await _addressLookup();
    if (address == null || address.isEmpty) {
      throw const PhoneHostException('This PC is not connected to a network.');
    }
    await _writeSettings(address);
    await PhoneScreenHost(dir: dir).install(screenScript);
    await _writeWrappers();
    await _writeAppsFile();
    await _ensureLogin();
    await _launch(address, stops: stops);
  }

  Uri _serverInfoUri(String address) =>
      Uri.parse('http://$address:$phonePort/serverinfo');

  Future<void> pokeAfterPhonePlay() async {
    final stops = _stops;
    try {
      if (!await _isActive()) return;
    } catch (_) {
      return;
    }
    if (stops != _stops) return;
    String? address;
    try {
      address = await _addressLookup();
    } catch (_) {
      return;
    }
    if (address == null || address.isEmpty || stops != _stops) return;
    final uri = _serverInfoUri(address);
    for (var i = 0; i < 10; i++) {
      if (stops != _stops) return;
      try {
        final response = await _httpClient
            .get(uri)
            .timeout(const Duration(seconds: 5));
        if (response.statusCode == 200 &&
            response.body.contains('<currentgame>0</currentgame>')) {
          return;
        }
      } catch (_) {}
      if (i < 9) {
        try {
          await _wait(const Duration(seconds: 1));
        } catch (_) {}
      }
    }
  }

  Future<void> _launch(String address, {required int stops}) async {
    _throwIfStopped(stops);
    final launching = _launching = _runHost('systemd-run', [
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
      PhoneScreenHost(dir: dir).scriptPath,
      'guard',
      unitService,
      '--',
      _sunshineBinary,
    ]);
    final started = await launching;
    if (started.exitCode != 0) {
      throw const PhoneHostException('Could not start Sunshine.');
    }
    final uri = _serverInfoUri(address);
    final deadline = DateTime.now().add(defaultReadyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      _throwIfStopped(stops);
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
    if (await _isActive()) {
      throw const PhoneHostException('Could not stop Sunshine.');
    }
  }

  Future<void> _writeSettings(String address) async {
    final lines = [
      'port = $phonePort',
      'bind_address = $address',
      'origin_web_ui_allowed = pc',
      'upnp = disabled',
      'system_tray = disabled',
      'sunshine_name = ${_localHostname()} (Tsumige)',
      'capture = kwin',
      'output_name = Virtual-tsumige',
      'audio_sink = tsumige-phone',
      'lan_encryption_mode = 2',
      'wan_encryption_mode = 2',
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
            {'do': _dq(_prepPath), 'undo': _dq(_finishPath)},
          ],
          'cmd': _dq(_playPath),
          'auto-detach': false,
          'wait-all': true,
          'exit-timeout': 15,
        },
      ],
    };
    await _settingsDir.create(recursive: true);
    await writeFileAtomically(_appsFile, jsonEncode(apps));
  }

  Future<bool> _hasUsername() async {
    try {
      final data = jsonDecode(await _stateFile.readAsString());
      if (data is Map) {
        final username = data['username'];
        return username is String && username.isNotEmpty;
      }
    } catch (_) {}
    return false;
  }

  Future<void> checkScreen(String screenScript) async {
    final path = await PhoneScreenHost(dir: dir).install(screenScript);
    ProcessResult result;
    try {
      result = await _runHost(path, const ['check']);
    } catch (_) {
      throw const PhoneHostException('Remote Play could not be started.');
    }
    if (result.exitCode != 0) {
      final message = '${result.stderr}'.trim();
      throw PhoneHostException(
        message.isEmpty
            ? 'Remote Play could not be started.'
            : message.split('\n').first,
      );
    }
  }

  String _randomSalt() {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    final random = Random.secure();
    return List.generate(16, (_) => chars[random.nextInt(chars.length)]).join();
  }

  Future<void> _ensureLogin() async {
    if (await _hasUsername()) return;
    try {
      Map<String, dynamic> state;
      try {
        state = await _readState();
      } catch (_) {
        if (await _stateFile.exists()) rethrow;
        state = <String, dynamic>{};
      }
      final password = _randomToken();
      final salt = _randomSalt();
      state['username'] = _randomToken();
      state['salt'] = salt;
      state['password'] =
          sha256.convert(utf8.encode('$password$salt')).toString().toUpperCase();
      await _settingsDir.create(recursive: true);
      await writeFileAtomically(
        _stateFile,
        jsonEncode(state),
        prepare: (tmp) async {
          final chmod = await Process.run('chmod', ['600', tmp.path]);
          if (chmod.exitCode != 0) {
            throw const PhoneHostException('Could not start Sunshine.');
          }
        },
      );
    } catch (_) {
      throw const PhoneHostException('Could not start Sunshine.');
    }
    if (!await _hasUsername()) {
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

  Future<void> _editPhones(void Function(Map<String, dynamic> root) mutate) {
    final stops = _stops;
    return _enqueue(() => _editPhonesNow(mutate, stops));
  }

  Future<void> _editPhonesNow(
    void Function(Map<String, dynamic> root) mutate,
    int stops,
  ) async {
    final wasRunning = await _isActive();
    if (wasRunning) await _stop();
    Object? editError;
    StackTrace? editStack;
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
    } catch (error, stack) {
      editError = error;
      editStack = stack;
    }
    if (wasRunning) {
      try {
        final address = await _addressLookup();
        if (address == null || address.isEmpty) {
          throw const PhoneHostException(
            'This PC is not connected to a network.',
          );
        }
        await _writeSettings(address);
        await _launch(address, stops: stops);
      } catch (_) {
        if (editError != null) {
          Error.throwWithStackTrace(editError, editStack!);
        }
        if (stops == _stops) rethrow;
      }
    }
    if (editError != null) Error.throwWithStackTrace(editError, editStack!);
  }
}
