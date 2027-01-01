// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/legacy.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../link/link_models.dart';
import '../link/link_providers.dart';
import 'library_query.dart';

const _sortKey = 'librarySort';
const _ascendingKey = 'librarySortAscending';
const _adultKey = 'libraryAdultFilter';
const _installedKey = 'libraryInstalledFilter';
const _favouritesKey = 'libraryFavouritesOnly';
const _tagIncludeKey = 'libraryTagInclude';
const _tagExcludeKey = 'libraryTagExclude';
const _statusIncludeKey = 'libraryStatusInclude';
const _statusExcludeKey = 'libraryStatusExclude';

final sortFieldProvider = StateProvider<LibrarySort>(
  (_) => LibrarySort.added,
);

final sortAscendingProvider = StateProvider<bool>((_) => false);

final adultFilterProvider = StateProvider<AdultFilter>(
  (_) => AdultFilter.all,
);

final installedFilterProvider = StateProvider<InstalledFilter>(
  (_) => InstalledFilter.all,
);

final favouritesOnlyProvider = StateProvider<bool>((_) => false);

final tagIncludeProvider = StateProvider<List<String>>((_) => const []);

final tagExcludeProvider = StateProvider<List<String>>((_) => const []);

final statusIncludeProvider = StateProvider<List<String>>((_) => const []);

final statusExcludeProvider = StateProvider<List<String>>((_) => const []);

final developerFilterProvider = StateProvider<String?>((_) => null);

final librarySearchProvider = StateProvider<String>((_) => '');

T _storedValue<T>(SharedPreferences prefs, String key, List<T> values, T or) {
  final index = prefs.getInt(key);
  if (index == null || index < 0 || index >= values.length) return or;
  return values[index];
}

List<String> _storedTags(SharedPreferences prefs, String key) {
  final stored = prefs.getStringList(key);
  if (stored == null) return const [];
  final seen = <String>{};
  return [
    for (final tag in stored)
      if (seen.add(tag.toLowerCase())) tag,
  ];
}

List<String> _storedStatuses(SharedPreferences prefs, String key) {
  const valid = {
    statusFilterNone,
    'playing',
    'finished',
    'stalled',
    'dropped',
  };
  final stored = prefs.getStringList(key);
  if (stored == null) return const [];
  final seen = <String>{};
  return [
    for (final status in stored)
      if (valid.contains(status) && seen.add(status)) status,
  ];
}

Future<List<Override>> libraryPreferenceOverrides() async {
  final prefs = await SharedPreferences.getInstance();
  return [
    sortFieldProvider.overrideWith(
      (_) => _storedValue(prefs, _sortKey, LibrarySort.values, LibrarySort.added),
    ),
    sortAscendingProvider.overrideWith(
      (_) => prefs.getBool(_ascendingKey) ?? false,
    ),
    adultFilterProvider.overrideWith(
      (_) => _storedValue(prefs, _adultKey, AdultFilter.values, AdultFilter.all),
    ),
    installedFilterProvider.overrideWith(
      (_) => _storedValue(
        prefs,
        _installedKey,
        InstalledFilter.values,
        InstalledFilter.all,
      ),
    ),
    favouritesOnlyProvider.overrideWith(
      (_) => prefs.getBool(_favouritesKey) ?? false,
    ),
    tagIncludeProvider.overrideWith(
      (_) => _storedTags(prefs, _tagIncludeKey),
    ),
    tagExcludeProvider.overrideWith(
      (_) => _storedTags(prefs, _tagExcludeKey),
    ),
    statusIncludeProvider.overrideWith(
      (_) => _storedStatuses(prefs, _statusIncludeKey),
    ),
    statusExcludeProvider.overrideWith(
      (_) => _storedStatuses(prefs, _statusExcludeKey),
    ),
  ];
}

void setSortField(WidgetRef ref, LibrarySort value) {
  ref.read(sortFieldProvider.notifier).state = value;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setInt(_sortKey, value.index),
    ),
  );
}

void setSortAscending(WidgetRef ref, bool value) {
  ref.read(sortAscendingProvider.notifier).state = value;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setBool(_ascendingKey, value),
    ),
  );
}

void setAdultFilter(WidgetRef ref, AdultFilter value) {
  ref.read(adultFilterProvider.notifier).state = value;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setInt(_adultKey, value.index),
    ),
  );
}

void setInstalledFilter(WidgetRef ref, InstalledFilter value) {
  ref.read(installedFilterProvider.notifier).state = value;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setInt(_installedKey, value.index),
    ),
  );
}

void setFavouritesOnly(WidgetRef ref, bool value) {
  ref.read(favouritesOnlyProvider.notifier).state = value;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setBool(_favouritesKey, value),
    ),
  );
}

List<String> _dedupeTags(List<String> tags) {
  final seen = <String>{};
  return [
    for (final tag in tags)
      if (seen.add(tag.toLowerCase())) tag,
  ];
}

void setTagInclude(WidgetRef ref, List<String> value) {
  final next = _dedupeTags(value);
  ref.read(tagIncludeProvider.notifier).state = next;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setStringList(_tagIncludeKey, next),
    ),
  );
}

void setTagExclude(WidgetRef ref, List<String> value) {
  final next = _dedupeTags(value);
  ref.read(tagExcludeProvider.notifier).state = next;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setStringList(_tagExcludeKey, next),
    ),
  );
}

bool _hasTag(List<String> tags, String tag) {
  final lower = tag.toLowerCase();
  return tags.any((t) => t.toLowerCase() == lower);
}

List<String> _withoutTag(List<String> tags, String tag) {
  final lower = tag.toLowerCase();
  return [
    for (final t in tags)
      if (t.toLowerCase() != lower) t,
  ];
}

void includeTag(WidgetRef ref, String tag) {
  if (_hasTag(ref.read(tagIncludeProvider), tag)) return;
  setTagExclude(ref, _withoutTag(ref.read(tagExcludeProvider), tag));
  setTagInclude(ref, [...ref.read(tagIncludeProvider), tag]);
}

void cycleTag(WidgetRef ref, String tag) {
  if (_hasTag(ref.read(tagExcludeProvider), tag)) {
    setTagExclude(ref, _withoutTag(ref.read(tagExcludeProvider), tag));
  } else if (_hasTag(ref.read(tagIncludeProvider), tag)) {
    setTagInclude(ref, _withoutTag(ref.read(tagIncludeProvider), tag));
    setTagExclude(ref, [...ref.read(tagExcludeProvider), tag]);
  } else {
    setTagInclude(ref, [...ref.read(tagIncludeProvider), tag]);
  }
}

List<String> _sanitizeStatuses(List<String> statuses) {
  const valid = {
    statusFilterNone,
    'playing',
    'finished',
    'stalled',
    'dropped',
  };
  final seen = <String>{};
  return [
    for (final status in statuses)
      if (valid.contains(status) && seen.add(status)) status,
  ];
}

void setStatusInclude(WidgetRef ref, List<String> value) {
  final next = _sanitizeStatuses(value);
  ref.read(statusIncludeProvider.notifier).state = next;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setStringList(_statusIncludeKey, next),
    ),
  );
}

void setStatusExclude(WidgetRef ref, List<String> value) {
  final next = _sanitizeStatuses(value);
  ref.read(statusExcludeProvider.notifier).state = next;
  unawaited(
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setStringList(_statusExcludeKey, next),
    ),
  );
}

void cycleStatus(WidgetRef ref, String key) {
  if (ref.read(statusExcludeProvider).contains(key)) {
    setStatusExclude(
      ref,
      [for (final s in ref.read(statusExcludeProvider)) if (s != key) s],
    );
  } else if (ref.read(statusIncludeProvider).contains(key)) {
    setStatusInclude(
      ref,
      [for (final s in ref.read(statusIncludeProvider)) if (s != key) s],
    );
    setStatusExclude(ref, [...ref.read(statusExcludeProvider), key]);
  } else {
    setStatusInclude(ref, [...ref.read(statusIncludeProvider), key]);
  }
}

void setDeveloperFilter(WidgetRef ref, String? value) {
  ref.read(developerFilterProvider.notifier).state = value;
}

void clearAllFilters(WidgetRef ref) {
  setFavouritesOnly(ref, false);
  setTagInclude(ref, const []);
  setTagExclude(ref, const []);
  setAdultFilter(ref, AdultFilter.all);
  setInstalledFilter(ref, InstalledFilter.all);
  setStatusInclude(ref, const []);
  setStatusExclude(ref, const []);
  setDeveloperFilter(ref, null);
}

LibraryQuery watchQuery(WidgetRef ref) => LibraryQuery(
  search: ref.watch(librarySearchProvider),
  favouritesOnly: ref.watch(favouritesOnlyProvider),
  includeTags: ref.watch(tagIncludeProvider),
  excludeTags: ref.watch(tagExcludeProvider),
  developer: ref.watch(developerFilterProvider),
  adult: ref.watch(adultFilterProvider),
  installed: ref.watch(installedFilterProvider),
  includeStatuses: ref.watch(statusIncludeProvider),
  excludeStatuses: ref.watch(statusExcludeProvider),
  sort: ref.watch(sortFieldProvider),
  ascending: ref.watch(sortAscendingProvider),
);

LibraryState watchLibrary(WidgetRef ref) => ref.watch(libraryProvider);

Future<void> refreshLibrary(WidgetRef ref) =>
    ref.read(libraryProvider.notifier).refresh();

LinkGame? findGame(LinkLibrary? library, String id) {
  if (library == null) return null;
  for (final game in library.games) {
    if (game.id == id) return game;
  }
  return null;
}

LinkGroup? findGroup(LinkLibrary? library, String id) {
  if (library == null) return null;
  for (final group in library.groups) {
    if (group.id == id) return group;
  }
  return null;
}
