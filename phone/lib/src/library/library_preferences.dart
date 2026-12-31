// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/legacy.dart';

import '../link/link_models.dart';
import '../link/link_providers.dart';
import 'library_query.dart';

final sortFieldProvider = StateProvider<LibrarySort>(
  (_) => LibrarySort.vndbRating,
);

final sortAscendingProvider = StateProvider<bool>((_) => false);

final adultFilterProvider = StateProvider<AdultFilter>(
  (_) => AdultFilter.all,
);

final installedFilterProvider = StateProvider<InstalledFilter>(
  (_) => InstalledFilter.all,
);

final librarySearchProvider = StateProvider<String>((_) => '');

LibraryQuery watchQuery(WidgetRef ref) => LibraryQuery(
  search: ref.watch(librarySearchProvider),
  adult: ref.watch(adultFilterProvider),
  installed: ref.watch(installedFilterProvider),
  sort: ref.watch(sortFieldProvider),
  ascending: ref.watch(sortAscendingProvider),
);

LibraryState watchLibrary(WidgetRef ref) {
  try {
    return ref.watch(libraryProvider);
  } catch (_) {
    return const LibraryState();
  }
}

Future<void> refreshLibrary(WidgetRef ref) async {
  try {
    await ref.read(libraryProvider.notifier).refresh();
  } catch (_) {
    return;
  }
}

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
