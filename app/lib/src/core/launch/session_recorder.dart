// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../atomic_write.dart';
import '../model.dart';
import '../paths.dart';
import '../store.dart';

/// The loader/saver a session write goes through. The app passes its
/// repository behind this interface so core stays widget-free and tests
/// can fake it.
abstract class SessionStore {
  Future<LoadedLibrary> load();
  Future<void> save(LoadedLibrary loaded);
}

Game? findGame(Library library, String gameId) {
  for (final game in library.games) {
    if (game.id == gameId) return game;
  }
  return null;
}

void _report(void Function(String message)? log, String message) {
  if (log != null) {
    log(message);
  } else {
    stderr.writeln(message);
  }
}

/// Reloads the library fresh, appends the session to that game, and saves,
/// so a long play session never overwrites other changes made while the
/// game ran. Retries once after a [ChangedOnDisk]; a game that no longer
/// exists drops the session.
Future<void> recordSession(
  SessionStore store,
  String gameId,
  DateTime startedAt,
  int durationSeconds, {
  void Function(String message)? log,
}) async {
  var loaded = await store.load();
  var game = findGame(loaded.library, gameId);
  if (game == null) {
    _report(log, 'tsumige: dropping play session for missing game $gameId');
    return;
  }
  game.playSessions.add(
    PlaySession(startedAt: startedAt, durationSeconds: durationSeconds),
  );
  try {
    await store.save(loaded);
  } on ChangedOnDisk {
    loaded = await store.load();
    game = findGame(loaded.library, gameId);
    if (game == null) {
      _report(
          log, 'tsumige: dropping play session for missing game $gameId');
      return;
    }
    game.playSessions.add(
      PlaySession(startedAt: startedAt, durationSeconds: durationSeconds),
    );
    await store.save(loaded);
  }
}

Directory runningDir(DataDir dir) => Directory(p.join(dir.root, 'running'));

/// Writes `running/<gameId>.json` atomically with `{started_at, last_seen, seen}`.
/// `seen` records whether the game process was ever observed: Steam waits
/// start unseen and flip it on the first sighting.
Future<void> writeRunningMarker(
    DataDir dir, String gameId, DateTime startedAt, DateTime lastSeen,
    {bool seen = true, bool phone = false}) async {
  final folder = runningDir(dir);
  await folder.create(recursive: true);
  final payload = jsonEncode({
    'started_at': startedAt.toUtc().toIso8601String(),
    'last_seen': lastSeen.toUtc().toIso8601String(),
    'seen': seen,
    if (phone) 'phone': true,
  });
  await writeFileAtomically(
      File(p.join(folder.path, '$gameId.json')), payload);
}

Future<void> deleteRunningMarker(DataDir dir, String gameId) async {
  try {
    await File(p.join(runningDir(dir).path, '$gameId.json')).delete();
  } on PathNotFoundException {
    return;
  }
}

typedef _Marker = ({
  DateTime startedAt,
  DateTime lastSeen,
  bool seen,
  bool phone,
});

Future<List<File>> _markerFiles(DataDir dir) async {
  final folder = runningDir(dir);
  if (!await folder.exists()) return const [];
  return folder
      .list()
      .where((entry) => entry is File && entry.path.endsWith('.json'))
      .cast<File>()
      .toList();
}

Future<_Marker> _readMarker(File file) async {
  final data = jsonDecode(await file.readAsString());
  if (data is! Map) throw const FormatException('marker is not an object');
  return (
    startedAt: DateTime.parse('${data['started_at']}'),
    lastSeen: DateTime.parse('${data['last_seen']}'),
    seen: data['seen'] != false,
    phone: data['phone'] == true,
  );
}

/// Only one phone game runs at a time; older markers are unsaved sessions.
Future<({String gameId, DateTime startedAt})?> latestPhoneMarker(
    DataDir dir) async {
  ({String gameId, DateTime startedAt})? latest;
  for (final file in await _markerFiles(dir)) {
    final _Marker marker;
    try {
      marker = await _readMarker(file);
    } catch (_) {
      continue;
    }
    if (!marker.phone) continue;
    if (latest == null || marker.startedAt.isAfter(latest.startedAt)) {
      latest = (
        gameId: p.basenameWithoutExtension(file.path),
        startedAt: marker.startedAt,
      );
    }
  }
  return latest;
}

/// Turns every leftover running marker into a session lasting
/// `last_seen - started_at`, deletes the markers, and returns the count.
/// Markers that fail to save are kept for the next start, and so is the one
/// of [stillRunning].
Future<int> recoverSessions(
  DataDir dir,
  SessionStore store, {
  String? stillRunning,
  void Function(String message)? log,
}) async {
  var count = 0;
  for (final file in await _markerFiles(dir)) {
    final gameId = p.basenameWithoutExtension(file.path);
    if (gameId == stillRunning) continue;
    final _Marker marker;
    try {
      marker = await _readMarker(file);
    } catch (e) {
      _report(log, 'tsumige: ignoring unreadable running marker '
          'for $gameId: $e');
      try {
        await file.delete();
      } catch (_) {}
      continue;
    }
    if (!marker.seen) {
      try {
        await file.delete();
      } catch (_) {}
      continue;
    }
    var seconds = marker.lastSeen.difference(marker.startedAt).inSeconds;
    if (seconds < 0) seconds = 0;
    try {
      await recordSession(store, gameId, marker.startedAt, seconds, log: log);
    } catch (e) {
      _report(log, 'tsumige: could not recover session for $gameId: $e');
      continue;
    }
    try {
      await file.delete();
    } catch (_) {}
    count++;
  }
  return count;
}
