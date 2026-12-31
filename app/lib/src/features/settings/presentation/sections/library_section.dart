// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../core/model.dart' as core_model;
import '../../../../core/steamgriddb.dart';
import '../../../../core/store.dart' as core;
import '../../../../utils/prefs/app_prefs.dart';
import 'package:tsumige_shared/tsumige_shared.dart';
import '../../../../utils/toast.dart';
import '../../../library/data/library_repository.dart';
import '../../../library/domain/game_editor.dart';
import '../../../library/presentation/widgets/detail_tabs/related_tab.dart';
import 'settings_widgets.dart';

class LibrarySection extends ConsumerStatefulWidget {
  const LibrarySection({super.key});

  @override
  ConsumerState<LibrarySection> createState() => _LibrarySectionState();
}

class _LibrarySectionState extends ConsumerState<LibrarySection> {
  bool _refreshing = false;

  Future<void> _refreshRatings() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    // Read before the first await so the job survives leaving the page.
    final repository = ref.read(libraryRepositoryProvider);
    final loaded = ref.read(libraryProvider).value;
    final notifier = ref.read(libraryProvider.notifier);
    final editor = ref.read(gameEditorProvider);
    try {
      if (loaded == null) return;
      if (loaded.skipped.isNotEmpty) {
        if (mounted) {
          Toast(context).showError(
            "Some library entries couldn't be read. "
            'Fix library.json, then try again.',
          );
        }
        return;
      }
      // Fetch against a detached copy so concurrent edits during network I/O
      // are never mutated or discarded when saving through GameEditor's queue.
      final snapshot = core_model.LoadedLibrary(
        library: core_model.Library(
          schemaVersion: loaded.library.schemaVersion,
          games: [
            for (final g in loaded.library.games)
              core_model.Game.fromJson(g.toJson()),
          ],
          groups: [
            for (final gr in loaded.library.groups)
              core_model.GameGroup.fromJson(gr.toJson()),
          ],
          dismissedGroupSuggestions: Set<String>.of(
            loaded.library.dismissedGroupSuggestions,
          ),
        ),
        stamp: loaded.stamp,
      );
      final report = await repository.refreshVndbData(snapshot);
      if (report.updated > 0) {
        final refreshedById = {
          for (final g in snapshot.library.games) g.id: g,
        };
        try {
          await editor.applyAndSave((current) {
            for (final g in current.library.games) {
              final fresh = refreshedById[g.id];
              if (fresh == null) continue;
              if (!g.vndbOriginals.containsKey(core_model.vndbTitleKey)) {
                g.title = fresh.title;
              }
              if (!g.vndbOriginals.containsKey(
                core_model.vndbOriginalTitleKey,
              )) {
                g.vndbOriginalTitle = fresh.vndbOriginalTitle;
              }
              if (!g.vndbOriginals.containsKey(core_model.vndbReleasedKey)) {
                g.released = fresh.released;
              }
              if (!g.vndbOriginals.containsKey(core_model.vndbDevelopersKey)) {
                g.developers = fresh.developers;
              }
              g.vndbRating = fresh.vndbRating;
              g.vndbVotecount = fresh.vndbVotecount;
              g.vndbFetchedAt = fresh.vndbFetchedAt;
              g.lengthMinutes = fresh.lengthMinutes;
              g.lengthVotes = fresh.lengthVotes;
              g.originalLanguage = fresh.originalLanguage;
              g.vndbTags = fresh.vndbTags;
              g.relations = fresh.relations;
              g.adultVndb = fresh.adultVndb;
              g.vndbDataFetchedAt = fresh.vndbDataFetchedAt;
            }
            return true;
          });
        } on core.ChangedOnDisk {
          await notifier.reload();
          if (mounted) {
            Toast(context).showError(core.changedOnDiskMessage);
          }
          return;
        } catch (e) {
          await notifier.reload();
          if (mounted) {
            Toast(context).showError("Couldn't save library: $e");
          }
          return;
        }
      }
      await notifier.reload();
      if (!mounted) return;
      if (report.error != null) {
        debugPrint('${report.error}');
        Toast(context).showError("Couldn't reach VNDB.");
        return;
      }
      final updated = report.updated == 1
          ? '1 game'
          : '${report.updated} games';
      var message = 'Updated $updated from VNDB';
      if (report.notFound.isNotEmpty) {
        message += ', ${report.notFound.length} not found';
      }
      Toast(context).show(message);
    } catch (e) {
      debugPrint('$e');
      if (mounted) {
        Toast(context).showError("Couldn't reach VNDB.");
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _openFolder(String path) async {
    try {
      // Synchronous so widget tests can use a real temp folder.
      Directory(path).createSync(recursive: true);
    } catch (_) {
      // Opening the folder still works when creating it failed.
    }
    try {
      final opened = await ref.read(folderOpenerProvider)(Uri.file(path));
      if (!opened && mounted) {
        Toast(context).showError('Could not open $path');
      }
    } catch (e) {
      if (mounted) {
        Toast(context).showError('Could not open folder: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Watched so the library is loaded before the first refresh tap.
    ref.watch(libraryProvider);
    final dataDir = ref.watch(dataDirProvider);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroup(
          rowKey: const Key('settings-row-vndb'),
          title: 'VNDB data',
          control: IntrinsicWidth(
            child: BrandButton(
              key: const Key('settings-refresh-ratings'),
              height: 40,
              expand: false,
              loading: _refreshing,
              onPressed: _refreshing ? null : _refreshRatings,
              label: const Text('Refresh'),
            ),
          ),
        ),
        SettingsGroup(
          rowKey: const Key('settings-row-steamgriddb'),
          title: 'SteamGridDB',
          subtitle: 'API key for covers and backgrounds in Change art.',
          control: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              SizedBox(
                width: 220,
                child: PrefTextField(
                  key: const Key('settings-steamgriddb-key'),
                  initial: ref.watch(steamGridDbKeyProvider),
                  obscureText: true,
                  onSave: (text) =>
                      ref.read(steamGridDbKeyProvider.notifier).set(text),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => ref.read(vndbUrlOpenerProvider)(
                  Uri.parse(steamGridDbPreferencesUrl),
                ),
                child: const Text('Get a key'),
              ),
            ],
          ),
        ),
        SettingsGroup(
          rowKey: const Key('settings-row-data-folder'),
          title: 'Data folder',
          subtitleWidget: MiddleEllipsisText(
            text: dataDir.root,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: 'monospace',
            ),
          ),
          control: IntrinsicWidth(
            child: BrandGlassButton(
              key: const Key('settings-open-data'),
              height: 40,
              expand: false,
              onPressed: () => _openFolder(dataDir.root),
              label: const Text('Open folder'),
            ),
          ),
        ),
        SettingsGroup(
          rowKey: const Key('settings-row-launch-logs'),
          title: 'Launch logs',
          divider: false,
          control: IntrinsicWidth(
            child: BrandGlassButton(
              key: const Key('settings-open-logs'),
              height: 40,
              expand: false,
              onPressed: () => _openFolder(dataDir.logs.path),
              label: const Text('Open folder'),
            ),
          ),
        ),
      ],
    );
  }
}
