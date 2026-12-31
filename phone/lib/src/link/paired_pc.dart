// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

class PairedPc {
  const PairedPc({
    required this.phoneId,
    required this.secret,
    required this.certificateDer,
    required this.address,
    required this.port,
    required this.pcName,
    required this.streamHttpPort,
    required this.streamHttpsPort,
    required this.streamApp,
  });

  final String phoneId;
  final String secret;
  final Uint8List certificateDer;
  final String address;
  final int port;
  final String pcName;
  final int streamHttpPort;
  final int streamHttpsPort;
  final String streamApp;

  Map<String, dynamic> toJson() => {
    'phoneId': phoneId,
    'secret': secret,
    'certificate': base64.encode(certificateDer),
    'address': address,
    'port': port,
    'pcName': pcName,
    'streamHttpPort': streamHttpPort,
    'streamHttpsPort': streamHttpsPort,
    'streamApp': streamApp,
  };

  static PairedPc? fromJson(Map<String, dynamic> json) {
    try {
      final phoneId = json['phoneId'];
      final secret = json['secret'];
      final certificate = json['certificate'];
      final address = json['address'];
      final port = json['port'];
      final pcName = json['pcName'];
      final streamHttpPort = json['streamHttpPort'];
      final streamHttpsPort = json['streamHttpsPort'];
      final streamApp = json['streamApp'];
      if (phoneId is! String ||
          secret is! String ||
          certificate is! String ||
          address is! String ||
          port is! int ||
          pcName is! String ||
          streamHttpPort is! int ||
          streamHttpsPort is! int ||
          streamApp is! String) {
        return null;
      }
      return PairedPc(
        phoneId: phoneId,
        secret: secret,
        certificateDer: Uint8List.fromList(base64.decode(certificate)),
        address: address,
        port: port,
        pcName: pcName,
        streamHttpPort: streamHttpPort,
        streamHttpsPort: streamHttpsPort,
        streamApp: streamApp,
      );
    } catch (_) {
      return null;
    }
  }

  PairedPc atAddress(String address, int port) => PairedPc(
    phoneId: phoneId,
    secret: secret,
    certificateDer: certificateDer,
    address: address,
    port: port,
    pcName: pcName,
    streamHttpPort: streamHttpPort,
    streamHttpsPort: streamHttpsPort,
    streamApp: streamApp,
  );
}

class PairedPcStore {
  PairedPcStore(this.directory);

  final Directory directory;

  static const fileName = 'paired_pc.json';

  File get _file => File(p.join(directory.path, fileName));

  PairedPc? loadSync() {
    try {
      final file = _file;
      if (!file.existsSync()) {
        return null;
      }
      final json = jsonDecode(file.readAsStringSync());
      if (json is! Map<String, dynamic>) {
        return null;
      }
      return PairedPc.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(PairedPc pc) async {
    await directory.create(recursive: true);
    final temp = File(p.join(
      directory.path,
      '$fileName.tmp.${DateTime.now().microsecondsSinceEpoch}',
    ));
    await temp.writeAsString(jsonEncode(pc.toJson()), flush: true);
    await temp.rename(_file.path);
  }

  Future<void> forget() async {
    try {
      await _file.delete();
    } on PathNotFoundException {
      return;
    } catch (_) {
      return;
    }
  }
}
