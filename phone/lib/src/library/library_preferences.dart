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

final librarySearchProvider = StateProvider<String>((_) => '');

T _storedValue<T>(SharedPreferences prefs, String key, List<T> values, T or) {
  final index = prefs.getInt(key);
  if (index == null || index < 0 || index >= values.length) return or;
  return values[index];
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

LibraryQuery watchQuery(WidgetRef ref) => LibraryQuery(
  search: ref.watch(librarySearchProvider),
  adult: ref.watch(adultFilterProvider),
  installed: ref.watch(installedFilterProvider),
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
