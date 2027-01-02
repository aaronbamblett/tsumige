// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import '../link/link_models.dart';

enum LibrarySort { added, title, lastPlayed, playtime, vndbRating }

const Map<LibrarySort, String> sortLabels = {
  LibrarySort.added: 'Added',
  LibrarySort.title: 'Title',
  LibrarySort.lastPlayed: 'Last played',
  LibrarySort.playtime: 'Playtime',
  LibrarySort.vndbRating: 'VNDB rating',
};

enum AdultFilter { all, hide, only }

const Map<AdultFilter, String> adultFilterLabels = {
  AdultFilter.all: 'All games',
  AdultFilter.hide: 'Hide adult',
  AdultFilter.only: 'Adult only',
};

enum InstalledFilter { all, installed, notInstalled }

const Map<InstalledFilter, String> installedFilterLabels = {
  InstalledFilter.all: 'All',
  InstalledFilter.installed: 'Installed',
  InstalledFilter.notInstalled: 'Not installed',
};

const String statusFilterNone = 'none';

const List<({String key, String rowLabel, String chipLabel})>
statusFilterRows = [
  (key: statusFilterNone, rowLabel: 'None', chipLabel: 'No status'),
  (key: 'playing', rowLabel: 'Playing', chipLabel: 'Playing'),
  (key: 'finished', rowLabel: 'Finished', chipLabel: 'Finished'),
  (key: 'stalled', rowLabel: 'Stalled', chipLabel: 'Stalled'),
  (key: 'dropped', rowLabel: 'Dropped', chipLabel: 'Dropped'),
];

const String vndbTagPrefix = 'vndb:';

String vndbTagFilter(String name) => '$vndbTagPrefix$name';

String tagChipLabel(String tag) =>
    tag.startsWith(vndbTagPrefix)
    ? tag.substring(vndbTagPrefix.length)
    : tag;

String statusChipLabel(String key) {
  for (final row in statusFilterRows) {
    if (row.key == key) return row.chipLabel;
  }
  return key;
}

String statusKeyFor(String? status) {
  final label = status?.toLowerCase();
  for (final row in statusFilterRows) {
    if (row.chipLabel.toLowerCase() == label) return row.key;
  }
  return statusFilterNone;
}

class LibraryQuery {
  const LibraryQuery({
    this.search = '',
    this.favouritesOnly = false,
    this.includeTags = const [],
    this.excludeTags = const [],
    this.developer,
    this.adult = AdultFilter.all,
    this.installed = InstalledFilter.all,
    this.includeStatuses = const [],
    this.excludeStatuses = const [],
    this.sort = LibrarySort.added,
    this.ascending = false,
  });

  final String search;
  final bool favouritesOnly;
  final List<String> includeTags;
  final List<String> excludeTags;
  final String? developer;
  final AdultFilter adult;
  final InstalledFilter installed;
  final List<String> includeStatuses;
  final List<String> excludeStatuses;
  final LibrarySort sort;
  final bool ascending;
}

int activeFilterCount(LibraryQuery query) =>
    (query.favouritesOnly ? 1 : 0) +
    query.includeTags.length +
    query.excludeTags.length +
    (query.adult != AdultFilter.all ? 1 : 0) +
    (query.installed != InstalledFilter.all ? 1 : 0) +
    query.includeStatuses.length +
    query.excludeStatuses.length +
    (query.developer != null ? 1 : 0);

bool _matchesTag(LinkGame game, String entry) {
  final tag = entry.toLowerCase();
  if (tag.startsWith(vndbTagPrefix)) {
    final name = tag.substring(vndbTagPrefix.length);
    return game.vndbTags.any((t) => t.toLowerCase() == name);
  }
  return game.userTags.any((t) => t.toLowerCase() == tag);
}

List<String> allTags(List<LinkGame> games) {
  final seen = <String, String>{};
  for (final game in games) {
    for (final tag in game.userTags) {
      seen.putIfAbsent(tag.toLowerCase(), () => tag);
    }
  }
  final tags = seen.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return tags;
}

sealed class LibraryTile {
  const LibraryTile();

  String get key;
  String get title;
}

class SingleTile extends LibraryTile {
  const SingleTile(this.game);

  final LinkGame game;

  @override
  String get key => game.id;

  @override
  String get title => game.title;
}

class GroupTile extends LibraryTile {
  const GroupTile({
    required this.group,
    required this.members,
    required this.visible,
  });

  final LinkGroup group;
  final List<LinkGame> members;
  final List<LinkGame> visible;

  LinkGame get coverGame => visible.isNotEmpty ? visible.first : members.first;

  @override
  String get key => group.id;

  @override
  String get title => group.name;
}

bool _matches(LinkGame game, String needle, LibraryQuery query) {
  if (needle.isNotEmpty &&
      !game.title.toLowerCase().contains(needle)) {
    return false;
  }
  if (query.favouritesOnly && !game.favourite) return false;
  if (query.excludeTags.any((t) => _matchesTag(game, t))) return false;
  if (query.includeTags.isNotEmpty &&
      !query.includeTags.any((t) => _matchesTag(game, t))) {
    return false;
  }
  if (query.developer != null &&
      !game.developers.any(
        (d) => d.toLowerCase() == query.developer!.toLowerCase(),
      )) {
    return false;
  }
  if (query.adult == AdultFilter.hide && game.adult) return false;
  if (query.adult == AdultFilter.only && !game.adult) return false;
  if (query.installed == InstalledFilter.installed && !game.installed) {
    return false;
  }
  if (query.installed == InstalledFilter.notInstalled && game.installed) {
    return false;
  }
  final statusKey = statusKeyFor(game.status);
  if (query.excludeStatuses.contains(statusKey)) return false;
  if (query.includeStatuses.isNotEmpty &&
      !query.includeStatuses.contains(statusKey)) {
    return false;
  }
  return true;
}

DateTime? _parseDate(String? value) {
  if (value == null) return null;
  return DateTime.tryParse(value);
}

int _compareGames(LinkGame a, LinkGame b, LibraryQuery query) {
  int byTitle(LinkGame x, LinkGame y) =>
      x.title.toLowerCase().compareTo(y.title.toLowerCase());
  final dir = query.ascending ? 1 : -1;
  switch (query.sort) {
    case LibrarySort.title:
      return byTitle(a, b) * dir;
    case LibrarySort.lastPlayed:
      final pa = _parseDate(a.lastPlayedAt);
      final pb = _parseDate(b.lastPlayedAt);
      if (pa == null && pb == null) return byTitle(a, b);
      if (pa == null) return 1;
      if (pb == null) return -1;
      final c = pa.compareTo(pb);
      return c != 0 ? c * dir : byTitle(a, b);
    case LibrarySort.playtime:
      final c = a.playtimeSeconds.compareTo(b.playtimeSeconds);
      return c != 0 ? c * dir : byTitle(a, b);
    case LibrarySort.vndbRating:
      final ra = a.rating;
      final rb = b.rating;
      if (ra == null && rb == null) return byTitle(a, b);
      if (ra == null) return 1;
      if (rb == null) return -1;
      final c = ra.compareTo(rb);
      return c != 0 ? c * dir : byTitle(a, b);
    case LibrarySort.added:
      final pa = _parseDate(a.addedAt);
      final pb = _parseDate(b.addedAt);
      if (pa == null && pb == null) return byTitle(a, b);
      if (pa == null) return 1;
      if (pb == null) return -1;
      final c = pa.compareTo(pb);
      return c != 0 ? c * dir : byTitle(a, b);
  }
}

List<LibraryTile> applyGroupedQuery(
  LinkLibrary library,
  LibraryQuery query,
) {
  final needle = query.search.toLowerCase();
  final byId = {for (final game in library.games) game.id: game};
  final groupedIds = <String>{};
  final tiles = <LibraryTile>[];
  for (final group in library.groups) {
    final members = [
      for (final id in group.memberIds)
        if (byId[id] != null) byId[id]!,
    ];
    if (members.isEmpty) continue;
    groupedIds.addAll(members.map((game) => game.id));
    final nameHit =
        needle.isNotEmpty && group.name.toLowerCase().contains(needle);
    final passing = [
      for (final member in members)
        if (_matches(member, nameHit ? '' : needle, query)) member,
    ];
    if (passing.isEmpty) continue;
    tiles.add(GroupTile(group: group, members: members, visible: passing));
  }
  for (final game in library.games) {
    if (groupedIds.contains(game.id)) continue;
    if (!_matches(game, needle, query)) continue;
    tiles.add(SingleTile(game));
  }
  LinkGame representative(LibraryTile tile) {
    if (tile is SingleTile) return tile.game;
    final group = tile as GroupTile;
    final members = group.visible.isEmpty ? group.members : group.visible;
    var best = members.first;
    for (final member in members.skip(1)) {
      if (_compareGames(member, best, query) < 0) best = member;
    }
    return best;
  }

  tiles.sort((a, b) {
    if (query.sort == LibrarySort.title) {
      final c = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return query.ascending ? c : -c;
    }
    final c = _compareGames(representative(a), representative(b), query);
    if (c != 0) return c;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  });
  return tiles;
}

List<LinkGame> visibleGroupMembers(
  LinkGroup group,
  LinkLibrary library,
  LibraryQuery query,
) {
  final byId = {for (final game in library.games) game.id: game};
  final needle = query.search.toLowerCase();
  final nameHit =
      needle.isNotEmpty && group.name.toLowerCase().contains(needle);
  return [
    for (final id in group.memberIds)
      if (byId[id] != null &&
          _matches(byId[id]!, nameHit ? '' : needle, query))
        byId[id]!,
  ];
}

LinkGame? recentGame(LinkLibrary library, AdultFilter adult) {
  final runningId = library.running?.gameId;
  if (runningId != null) {
    for (final game in library.games) {
      if (game.id != runningId) continue;
      if (adult == AdultFilter.hide && game.adult) break;
      if (adult == AdultFilter.only && !game.adult) break;
      return game;
    }
  }
  LinkGame? best;
  for (final game in library.games) {
    if (adult == AdultFilter.hide && game.adult) continue;
    if (adult == AdultFilter.only && !game.adult) continue;
    final at = _parseDate(game.lastPlayedAt);
    if (at == null) continue;
    if (best == null ||
        at.isAfter(_parseDate(best.lastPlayedAt) ?? at)) {
      best = game;
    }
  }
  return best;
}
