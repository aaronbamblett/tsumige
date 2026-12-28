// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/covers.dart';
import '../../../core/model.dart';
import '../../../core/paths.dart';
import '../../../core/vndb.dart';

part 'add_game.g.dart';

/// HTTP client for VNDB search and cover downloads. Tests override this with
/// a MockClient so the real VNDB API is never called.
@Riverpod(keepAlive: true)
http.Client addGameHttpClient(Ref ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
}

/// VNDB client built on the overridable HTTP client above.
@riverpod
VndbClient vndbSearchClient(Ref ref) =>
    VndbClient(client: ref.watch(addGameHttpClientProvider));

Game gameFromVn(VnSearchResult r,
    {required String exe, LaunchMode? mode, DateTime? now}) {
  final at = (now ?? DateTime.now()).toUtc();
  return Game(
    id: const Uuid().v4(),
    title: r.title,
    description: r.description,
    tags: const <String>[],
    addedAt: at,
    vndbId: r.id,
    released: r.released,
    vndbRating: r.rating,
    vndbVotecount: r.votecount,
    vndbFetchedAt: at,
    launch: LaunchOverrides(
      mode: mode,
      executable: exe.isEmpty ? null : realPath(exe),
    ),
  );
}

/// A game with no VNDB entry: the folder name or typed title, and an exe.
Game plainGame({
  required String title,
  String description = '',
  List<String> tags = const [],
  required String exe,
  LaunchMode? mode,
  DateTime? now,
}) {
  return Game(
    id: const Uuid().v4(),
    title: title,
    description: description,
    tags: [...tags],
    addedAt: (now ?? DateTime.now()).toUtc(),
    launch: LaunchOverrides(
      mode: mode,
      executable: exe.isEmpty ? null : realPath(exe),
    ),
  );
}

/// Builds a game from a picked VNDB result: its VNDB metadata, then its
/// cover. A failed cover download leaves the game without one and sets
/// [coverFailed].
Future<({Game game, bool coverFailed})> buildVnGame({
  required VnSearchResult result,
  required String title,
  required String description,
  required List<String> tags,
  required String exe,
  required LaunchMode? mode,
  required int? steamAppId,
  required VndbClient vndb,
  required http.Client httpClient,
  required DataDir dataDir,
  bool fetchMetadata = true,
}) async {
  final game = gameFromVn(result, exe: exe, mode: mode);
  if (title != result.title) {
    game.vndbOriginals[vndbTitleKey] = result.title;
  }
  game.title = title;
  game.description = description;
  game.tags = [...tags];
  if (fetchMetadata) {
    await fillVndbMetadata(game, vndb);
  }
  game.launch.steamAppId = steamAppId;
  var coverFailed = false;
  final imageUrl = result.imageUrl;
  if (imageUrl != null && imageUrl.isNotEmpty) {
    try {
      final response = await httpClient
          .get(Uri.parse(imageUrl))
          .timeout(VndbClient.defaultTimeout);
      if (response.statusCode != 200) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final name = await storeOriginal(dataDir, game.id, response.bodyBytes);
      final report = await generateThumbnails(dataDir, [(game.id, name)]);
      if (report.failed.isNotEmpty) {
        throw CoverException.decodeFailed(report.failed.first.$2);
      }
      game.cover = name;
    } catch (_) {
      coverFailed = true;
    }
  }
  return (game: game, coverFailed: coverFailed);
}

/// Orders VNDB search results: an exact title match first, then titles that
/// start with the query, keeping VNDB's order within each group.
List<VnSearchResult> rankSearchResults(
    List<VnSearchResult> results, String query) {
  final q = query.trim().toLowerCase();
  int rank(VnSearchResult result) {
    final title = result.title.trim().toLowerCase();
    if (title == q) return 0;
    return title.startsWith(q) ? 1 : 2;
  }

  final order = List<int>.generate(results.length, (i) => i)
    ..sort((a, b) {
      final byRank = rank(results[a]).compareTo(rank(results[b]));
      return byRank != 0 ? byRank : a.compareTo(b);
    });
  return [for (final i in order) results[i]];
}

/// Fills the VNDB data for a batch of games in chunked requests (up to 100 ids
/// per call) instead of firing per-game requests during batch imports.
Future<void> fillVndbMetadataBatch(
  List<Game> games,
  VndbClient client, {
  DateTime? now,
}) async {
  final ids = {
    for (final g in games)
      if (g.vndbId != null && g.vndbId!.isNotEmpty) g.vndbId!,
  }.toList();
  if (ids.isEmpty) return;
  final at = (now ?? DateTime.now()).toUtc();
  try {
    final vns = await client.fetchVnData(ids);
    final adult = await client.fetchAdultVnIds(ids);
    final byId = {for (final vn in vns) vn.id: vn};
    for (final game in games) {
      final id = game.vndbId;
      if (id == null) continue;
      final vn = byId[id];
      if (vn != null) {
        applyVnData(game, vn, adult: adult.contains(id), fetchedAt: at);
      }
    }
  } catch (_) {}
}

/// Fills the VNDB data for a game just picked from search. A failed fetch
/// leaves the basic fields from the search result in place.
Future<void> fillVndbMetadata(Game game, VndbClient client,
    {DateTime? now}) =>
    fillVndbMetadataBatch([game], client, now: now);

List<String> parseTagsField(String raw) {
  final out = <String>[];
  final seen = <String>{};
  for (final part in raw.split(',')) {
    final tag = part.trim();
    if (tag.isEmpty || !seen.add(tag.toLowerCase())) continue;
    out.add(tag);
  }
  return out;
}
