// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'link_models.dart';
import 'pairing_code.dart';

enum ArtKind { cover256, cover512, background }

extension ArtKindPath on ArtKind {
  String get fileName => switch (this) {
    ArtKind.cover256 => 'cover-256',
    ArtKind.cover512 => 'cover-512',
    ArtKind.background => 'background',
  };

  String get path => switch (this) {
    ArtKind.cover256 => '/v1/art/cover',
    ArtKind.cover512 => '/v1/art/cover',
    ArtKind.background => '/v1/art/background',
  };

  Map<String, String>? get query => switch (this) {
    ArtKind.cover256 => const {'w': '256'},
    ArtKind.cover512 => const {'w': '512'},
    ArtKind.background => null,
  };
}

class CachedLibrary {
  const CachedLibrary({required this.library, required this.etag});

  final LinkLibrary library;
  final String? etag;
}

class LinkCache {
  LinkCache(this.directory);

  final Directory directory;

  File get _bodyFile => File(p.join(directory.path, 'library.json'));

  CachedLibrary? loadSync() {
    try {
      final bodyFile = _bodyFile;
      if (!bodyFile.existsSync()) {
        return null;
      }
      final json = jsonDecode(bodyFile.readAsStringSync());
      if (json is! Map<String, dynamic>) {
        return null;
      }
      final bodyText = json['body'];
      if (bodyText is! String) {
        return null;
      }
      final libraryJson = jsonDecode(utf8.decode(base64.decode(bodyText)));
      if (libraryJson is! Map<String, dynamic>) {
        return null;
      }
      final etag = json['etag'];
      return CachedLibrary(
        library: LinkLibrary.fromJson(libraryJson),
        etag: etag is String ? etag : null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> clear() async {
    try {
      await _bodyFile.delete();
    } catch (_) {}
    try {
      await Directory(
        p.join(directory.path, 'art'),
      ).delete(recursive: true);
    } catch (_) {}
  }

  Future<void> save(Uint8List body, String? etag) async {
    await directory.create(recursive: true);
    final payload = jsonEncode({
      'etag': etag,
      'body': base64.encode(body),
    });
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final temp = File(p.join(directory.path, 'library.json.tmp.$stamp'));
    await temp.writeAsString(payload, flush: true);
    await temp.rename(_bodyFile.path);
  }

  String _safeSegment(String value) =>
      PairingCodeCrypto.encodeUnpadded(utf8.encode(value));

  Future<void> _removeSameKind(Directory versionDir, ArtKind kind) async {
    try {
      final sibling = File(p.join(versionDir.path, kind.fileName));
      if (await sibling.exists()) {
        await sibling.delete();
      }
      if (await versionDir.list().isEmpty) {
        await versionDir.delete();
      }
    } on PathNotFoundException {
      return;
    }
  }

  File artFile(String gameId, ArtKind kind, String version) => File(
    p.joinAll([
      directory.path,
      'art',
      _safeSegment(gameId),
      _safeSegment(version),
      kind.fileName,
    ]),
  );

  Future<void> saveArt(
    String gameId,
    ArtKind kind,
    String version,
    Uint8List bytes,
  ) async {
    final file = artFile(gameId, kind, version);
    await file.parent.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final temp = File('${file.path}.tmp.$stamp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
    final gameDir = Directory(
      p.join(directory.path, 'art', _safeSegment(gameId)),
    );
    try {
      await for (final entry in gameDir.list()) {
        if (entry is Directory && entry.path != file.parent.path) {
          await _removeSameKind(entry, kind);
        }
      }
    } on PathNotFoundException {
      return;
    }
  }
}
