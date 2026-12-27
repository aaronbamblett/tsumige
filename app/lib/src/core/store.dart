// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'groups.dart';
import 'json_read.dart';
import 'model.dart';
import 'paths.dart';

sealed class StoreException implements Exception {
  const StoreException();
}

class InvalidJson extends StoreException {
  final String path;
  final String message;

  const InvalidJson(this.path, this.message);

  @override
  String toString() => 'Invalid JSON in $path: $message';
}

class NewerSchema extends StoreException {
  final int found;
  final int supported;

  const NewerSchema(this.found, this.supported);

  @override
  String toString() =>
      'Unsupported schema version $found (supports $supported)';
}

class SkippedEntriesPresent extends StoreException {
  final int count;

  const SkippedEntriesPresent(this.count);

  @override
  String toString() => 'Refusing to save with $count skipped entries';
}

class ChangedOnDisk extends StoreException {
  final String path;

  const ChangedOnDisk(this.path);

  @override
  String toString() => 'Library changed on disk: $path';
}

const String changedOnDiskMessage =
    'Library changed on disk and was reloaded. Try again.';

String _backupName(DateTime u) {
  String two(int n) => n.toString().padLeft(2, '0');
  String three(int n) => n.toString().padLeft(3, '0');
  return 'library-${u.year}${two(u.month)}${two(u.day)}'
      'T${two(u.hour)}${two(u.minute)}${two(u.second)}.${three(u.millisecond)}Z.json';
}

Future<FileStamp> _stamp(File file) async {
  final stat = await file.stat();
  return FileStamp(length: stat.size, modified: stat.modified);
}

int _tmpSequence = 0;

String _uniqueTmpPath(String targetPath) =>
    '$targetPath.$pid.${++_tmpSequence}.tmp';

Future<LoadedLibrary> loadLibrary(DataDir dir) async {
  final file = dir.libraryJson;
  if (!await file.exists()) {
    return LoadedLibrary(library: Library(games: []));
  }
  // Stat before reading so a concurrent external write during read fails the
  // next save with ChangedOnDisk instead of silently overwriting it.
  final stamp = await _stamp(file);
  final bytes = await file.readAsBytes();
  Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } catch (e) {
    throw InvalidJson(file.path, '$e');
  }
  if (decoded is! Map) {
    throw InvalidJson(file.path, 'top-level JSON must be an object');
  }
  final int found;
  if (!decoded.containsKey('schema_version') ||
      decoded['schema_version'] == null) {
    found = schemaVersion;
  } else {
    final rawVersion = decoded['schema_version'];
    if (rawVersion is int) {
      found = rawVersion;
    } else if (rawVersion is num && rawVersion == rawVersion.truncate()) {
      found = rawVersion.toInt();
    } else {
      throw InvalidJson(file.path, 'schema_version must be an integer');
    }
  }
  if (found > schemaVersion) throw NewerSchema(found, schemaVersion);
  final rawGames = decoded['games'];
  if (rawGames != null && rawGames is! List) {
    throw InvalidJson(file.path, 'games must be a list');
  }
  final list = rawGames is List ? rawGames : const [];
  final games = <Game>[];
  final seenIds = <String>{};
  final skipped = <SkippedEntry>[];
  for (var i = 0; i < list.length; i++) {
    final raw = list[i];
    try {
      if (raw is! Map) throw const FormatException('game must be an object');
      final id = readString(raw, 'id');
      if (!Uuid.isValidUUID(fromString: id)) {
        skipped.add(SkippedEntry(
            index: i,
            title: readStringOrNull(raw, 'title'),
            reason: 'missing or invalid id'));
        continue;
      }
      if (!seenIds.add(id)) {
        skipped.add(SkippedEntry(
            index: i,
            title: readStringOrNull(raw, 'title'),
            reason: 'duplicate id'));
        continue;
      }
      games.add(Game.fromJson(raw));
    } catch (e) {
      skipped.add(SkippedEntry(
          index: i,
          title: raw is Map ? readStringOrNull(raw, 'title') : null,
          reason: '$e'));
    }
  }
  final rawGroups = decoded['groups'];
  final groups = <GameGroup>[];
  if (rawGroups != null && rawGroups is! List) {
    skipped.add(const SkippedEntry(
        index: -1, title: null, reason: 'groups must be a list'));
  } else if (rawGroups is List) {
    for (var i = 0; i < rawGroups.length; i++) {
      final raw = rawGroups[i];
      try {
        if (raw is! Map) throw const FormatException('group must be an object');
        groups.add(GameGroup.fromJson(raw));
      } catch (e) {
        skipped.add(SkippedEntry(
            index: i,
            title: raw is Map ? readStringOrNull(raw, 'name') : null,
            reason: 'invalid group: $e'));
      }
    }
  }
  final dismissed = decoded['dismissed_group_suggestions'];
  final library = Library(
    schemaVersion: found,
    games: games,
    groups: groups,
    dismissedGroupSuggestions: {
      if (dismissed is List)
        for (final entry in dismissed)
          if (entry is String && entry.isNotEmpty) entry,
    },
  );
  normalizeGroups(library);
  return LoadedLibrary(library: library, skipped: skipped, stamp: stamp);
}

final Set<String> _backedUpRoots = <String>{};

@visibleForTesting
void resetBackupSessionForTest() => _backedUpRoots.clear();

String _backupSortKey(String name) =>
    name.endsWith('.json') ? name.substring(0, name.length - 5) : name;

Future<void> _pruneBackups(DataDir dir) async {
  final names = <String>[];
  await for (final entry in dir.backups.list()) {
    if (entry is! File) continue;
    final name = p.basename(entry.path);
    if (name.startsWith('library-') && name.endsWith('.json')) {
      names.add(name);
    }
  }
  // Compare without `.json` so `...-2.json` sorts after `....json` (`-` > EOF).
  names.sort((a, b) => _backupSortKey(a).compareTo(_backupSortKey(b)));
  while (names.length > 10) {
    await File(p.join(dir.backups.path, names.removeAt(0))).delete();
  }
}

final Map<String, Future<void>> _saveLocks = <String, Future<void>>{};

Future<T> _serialized<T>(String key, Future<T> Function() action) {
  final previous = _saveLocks[key] ?? Future<void>.value();
  final completer = Completer<void>();
  _saveLocks[key] = completer.future;
  return previous.then((_) async {
    try {
      return await action();
    } finally {
      completer.complete();
      if (identical(_saveLocks[key], completer.future)) {
        _saveLocks.remove(key);
      }
    }
  });
}

Future<void> saveLibrary(DataDir dir, LoadedLibrary loaded) =>
    _serialized(dir.root, () => _saveLibraryLocked(dir, loaded));

Future<void> _saveLibraryLocked(DataDir dir, LoadedLibrary loaded) async {
  if (loaded.skipped.isNotEmpty) {
    throw SkippedEntriesPresent(loaded.skipped.length);
  }
  final file = dir.libraryJson;
  final stamp = loaded.stamp;
  if (stamp == null) {
    if (await file.exists()) throw ChangedOnDisk(file.path);
  } else {
    if (!await file.exists()) throw ChangedOnDisk(file.path);
    if (await _stamp(file) != stamp) throw ChangedOnDisk(file.path);
  }
  if (await file.exists()) {
    if (!_backedUpRoots.contains(dir.root)) {
      await dir.backups.create(recursive: true);
      final base = _backupName(DateTime.now().toUtc());
      var name = base;
      var n = 2;
      while (await File(p.join(dir.backups.path, name)).exists()) {
        name = base.replaceFirst('.json', '-${n.toString().padLeft(2, '0')}.json');
        n++;
      }
      final backupDest = File(p.join(dir.backups.path, name));
      final backupTmp = File(_uniqueTmpPath(backupDest.path));
      await backupTmp.writeAsBytes(await file.readAsBytes(), flush: true);
      await backupTmp.rename(backupDest.path);
      await _pruneBackups(dir);
      _backedUpRoots.add(dir.root);
    }
  } else {
    await file.parent.create(recursive: true);
  }
  normalizeGroups(loaded.library);
  final dismissed = loaded.library.dismissedGroupSuggestions.toList()..sort();
  final payload = jsonEncode({
    'schema_version': schemaVersion,
    'games': [for (final g in loaded.library.games) g.toJson()],
    if (loaded.library.groups.isNotEmpty)
      'groups': [for (final gr in loaded.library.groups) gr.toJson()],
    if (dismissed.isNotEmpty) 'dismissed_group_suggestions': dismissed,
  });
  final tmp = File(_uniqueTmpPath(file.path));
  await tmp.writeAsString(payload, flush: true);
  await tmp.rename(file.path);
  loaded.stamp = await _stamp(file);
}

