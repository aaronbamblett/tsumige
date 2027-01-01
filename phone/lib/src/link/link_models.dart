// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'link_error.dart';

class LinkLibrary {
  const LinkLibrary({
    required this.pcName,
    required this.running,
    required this.games,
    required this.groups,
    this.vndbTags = const [],
  });

  final String pcName;
  final LinkRunning? running;
  final List<LinkGame> games;
  final List<LinkGroup> groups;
  final List<(String, int)> vndbTags;

  factory LinkLibrary.fromJson(Map<String, dynamic> json) {
    final pcName = json['pcName'];
    final gamesJson = json['games'];
    final groupsJson = json['groups'];
    final vndbTags = _vndbTagCounts(json['vndbTags']);
    LinkRunning? running;
    try {
      final runningJson = json['running'];
      if (runningJson is Map<String, dynamic>) {
        running = LinkRunning.fromJson(runningJson);
      }
    } catch (_) {
      running = null;
    }
    final vndbTagNames = [for (final tag in vndbTags) tag.$1];
    final games = <LinkGame>[];
    if (gamesJson is List) {
      for (final entry in gamesJson) {
        if (entry is! Map<String, dynamic>) {
          continue;
        }
        try {
          games.add(
            LinkGame.fromJson(entry, vndbTagNames: vndbTagNames),
          );
        } catch (_) {
          continue;
        }
      }
    }
    final groups = <LinkGroup>[];
    if (groupsJson is List) {
      for (final entry in groupsJson) {
        if (entry is! Map<String, dynamic>) {
          continue;
        }
        try {
          groups.add(LinkGroup.fromJson(entry));
        } catch (_) {
          continue;
        }
      }
    }
    return LinkLibrary(
      pcName: pcName is String ? pcName : '',
      running: running,
      games: games,
      groups: groups,
      vndbTags: vndbTags,
    );
  }
}

class LinkRunning {
  const LinkRunning({
    required this.gameId,
    required this.onPhone,
    this.ready = true,
  });

  final String gameId;
  final bool onPhone;
  final bool ready;

  factory LinkRunning.fromJson(Map<String, dynamic> json) {
    final gameId = json['gameId'];
    final onPhone = json['onPhone'];
    if (gameId is! String || onPhone is! bool) {
      throw const LinkFailed();
    }
    final ready = json['ready'];
    return LinkRunning(
      gameId: gameId,
      onPhone: onPhone,
      ready: ready is bool ? ready : true,
    );
  }
}

class LinkGroup {
  const LinkGroup({
    required this.id,
    required this.name,
    required this.memberIds,
  });

  final String id;
  final String name;
  final List<String> memberIds;

  factory LinkGroup.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    if (id is! String || name is! String) {
      throw const LinkFailed();
    }
    return LinkGroup(
      id: id,
      name: name,
      memberIds: _stringList(json['memberIds']),
    );
  }
}

class ArtAlignment {
  const ArtAlignment(this.x, this.y);

  final double x;
  final double y;

  static ArtAlignment? fromJson(dynamic json) {
    if (json is! List || json.length != 2) {
      return null;
    }
    final x = _toDouble(json[0]);
    final y = _toDouble(json[1]);
    if (x == null || y == null) {
      return null;
    }
    return ArtAlignment(x, y);
  }
}

class LinkGame {
  const LinkGame({
    required this.id,
    required this.title,
    required this.originalTitle,
    required this.cover,
    required this.coverAlignment,
    required this.background,
    required this.backgroundAlignment,
    required this.rating,
    required this.votes,
    required this.released,
    required this.lengthMinutes,
    required this.developers,
    required this.language,
    required this.description,
    required this.tags,
    this.userTags = const [],
    this.vndbTags = const [],
    required this.status,
    required this.favourite,
    required this.adult,
    required this.playtimeSeconds,
    required this.lastPlayedAt,
    required this.addedAt,
    required this.installed,
    required this.refusal,
  });

  final String id;
  final String title;
  final String? originalTitle;
  final String? cover;
  final ArtAlignment? coverAlignment;
  final String? background;
  final ArtAlignment? backgroundAlignment;
  final double? rating;
  final int? votes;
  final String? released;
  final int? lengthMinutes;
  final List<String> developers;
  final String? language;
  final String? description;
  final List<String> tags;
  final List<String> userTags;
  final List<String> vndbTags;
  final String? status;
  final bool favourite;
  final bool adult;
  final int playtimeSeconds;
  final String? lastPlayedAt;
  final String? addedAt;
  final bool installed;
  final String? refusal;

  factory LinkGame.fromJson(
    Map<String, dynamic> json, {
    List<String> vndbTagNames = const [],
  }) {
    final id = json['id'];
    final title = json['title'];
    if (id is! String || title is! String) {
      throw const LinkFailed();
    }
    return LinkGame(
      id: id,
      title: title,
      originalTitle: _stringOrNull(json['originalTitle']),
      cover: _stringOrNull(json['cover']),
      coverAlignment: ArtAlignment.fromJson(json['coverAlignment']),
      background: _stringOrNull(json['background']),
      backgroundAlignment: ArtAlignment.fromJson(
        json['backgroundAlignment'],
      ),
      rating: _toDouble(json['rating']),
      votes: _toInt(json['votes']),
      released: _stringOrNull(json['released']),
      lengthMinutes: _toInt(json['lengthMinutes']),
      developers: _stringList(json['developers']),
      language: _stringOrNull(json['language']),
      description: _stringOrNull(json['description']),
      tags: _stringList(json['tags']),
      userTags: _stringList(json['userTags']),
      vndbTags: _vndbTagNames(json['vndbTags'], vndbTagNames),
      status: _stringOrNull(json['status']),
      favourite: json['favourite'] == true,
      adult: json['adult'] == true,
      playtimeSeconds: _toInt(json['playtimeSeconds']) ?? 0,
      lastPlayedAt: _stringOrNull(json['lastPlayedAt']),
      addedAt: _stringOrNull(json['addedAt']),
      installed: json['installed'] != false,
      refusal: _stringOrNull(json['refusal']),
    );
  }
}

String? _stringOrNull(dynamic value) => value is String ? value : null;

int? _toInt(dynamic value) {
  if (value is int) {
    return value;
  }
  if (value is double && value == value.roundToDouble()) {
    return value.toInt();
  }
  return null;
}

double? _toDouble(dynamic value) {
  if (value is double) {
    return value;
  }
  if (value is int) {
    return value.toDouble();
  }
  return null;
}

List<String> _stringList(dynamic value) {
  if (value is! List) {
    return const [];
  }
  return [for (final entry in value) if (entry is String) entry];
}

List<(String, int)> _vndbTagCounts(dynamic value) {
  if (value is! List) {
    return const [];
  }
  return [
    for (final entry in value)
      if (entry is List &&
          entry.length == 2 &&
          entry[0] is String &&
          entry[1] is int)
        (entry[0] as String, entry[1] as int),
  ];
}

List<String> _vndbTagNames(dynamic value, List<String> names) {
  if (value is! List) {
    return const [];
  }
  return [
    for (final entry in value)
      if (entry is int && entry >= 0 && entry < names.length)
        names[entry],
  ];
}
