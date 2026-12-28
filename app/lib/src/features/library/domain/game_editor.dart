// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

import '../../../core/groups.dart';
import '../../../core/model.dart';
import '../../../core/store.dart';
import '../../../utils/toast.dart';
import '../data/library_repository.dart';
import 'selection.dart';

part 'game_editor.g.dart';

/// Every pane edit saves through here: apply [change] to the game with
/// [gameId], then save. The id is captured when the edit starts, never the
/// currently selected game, so a blur-save after switching games still lands
/// on the original game.
@Riverpod(keepAlive: true)
GameEditor gameEditor(Ref ref) => GameEditor(ref);

class GameEditor {
  GameEditor(this._ref);

  final Ref _ref;
  Future<void>? _queue;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final previous = _queue;
    final completer = Completer<T>();
    final gate = Completer<void>();
    _queue = gate.future;
    Future<void> run() async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        gate.complete();
        if (identical(_queue, gate.future)) {
          _queue = null;
        }
      }
    }
    if (previous == null) {
      unawaited(run());
    } else {
      previous.then((_) => run());
    }
    return completer.future;
  }

  Future<LoadedLibrary?> _currentLoaded() async {
    final current = _ref.read(libraryProvider);
    // In Riverpod 3, an invalidated provider keeps its previous value while
    // `isLoading` is true; wait for the fresh load so edits never save against
    // a stale stamp or a dirty in-memory object from an earlier failed save.
    if (current.hasValue && !current.isLoading && !current.hasError) {
      return current.value;
    }
    try {
      return await _ref.read(libraryProvider.future);
    } catch (_) {
      return null;
    }
  }

  /// Runs [action] inside the serialized edit queue with the latest loaded
  /// library, saving and invalidating `libraryProvider` when [action] returns
  /// true. Used by multi-game batch updates such as VNDB refreshes.
  Future<void> applyAndSave(
    bool Function(LoadedLibrary loaded) apply,
  ) =>
      _enqueue(() async {
        final loaded = await _currentLoaded();
        if (loaded == null) return;
        if (!apply(loaded)) return;
        await _ref.read(libraryRepositoryProvider).save(loaded);
        _ref.invalidate(libraryProvider);
      });

  Future<bool> update(String gameId, void Function(Game) change,
      {BuildContext? context}) =>
      _enqueue(() async {
        final loaded = await _currentLoaded();
        if (loaded == null) return false;
        final index = loaded.library.games.indexWhere((g) => g.id == gameId);
        if (index < 0) return false;
        change(loaded.library.games[index]);
        try {
          await _ref.read(libraryRepositoryProvider).save(loaded);
        } on ChangedOnDisk {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, changedOnDiskMessage, error: false);
          return false;
        } catch (e) {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, '$e', error: true);
          return false;
        }
        _ref.invalidate(libraryProvider);
        return true;
      });

  /// Appends a new game (the add dialog's save path) and saves.
  Future<bool> add(Game game, {BuildContext? context}) =>
      addAll([game], context: context);

  /// Appends new games and saves once for the whole batch.
  Future<bool> addAll(List<Game> games, {BuildContext? context}) =>
      _enqueue(() async {
        final loaded = await _currentLoaded();
        if (loaded == null) return false;
        loaded.library.games.addAll(games);
        try {
          await _ref.read(libraryRepositoryProvider).save(loaded);
        } on ChangedOnDisk {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, changedOnDiskMessage, error: false);
          return false;
        } catch (e) {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, '$e', error: true);
          return false;
        }
        _ref.invalidate(libraryProvider);
        return true;
      });

  /// Removes the game and saves. The game also drops out of its group; a
  /// group left with one member dissolves. When the open group dissolves,
  /// the pane stays on the shown member when it still exists.
  Future<bool> remove(String gameId, {BuildContext? context}) =>
      _enqueue(() async {
        final loaded = await _currentLoaded();
        if (loaded == null) return false;
        final selectedId = _ref.read(selectedGameIdProvider);
        Game? shown;
        var selectedWasGroup = false;
        if (selectedId != null) {
          for (final group in loaded.library.groups) {
            if (group.id == selectedId) {
              selectedWasGroup = true;
              final byId = {for (final g in loaded.library.games) g.id: g};
              shown = resolvePickedMember(group, byId);
            }
          }
        }
        loaded.library.games.removeWhere((g) => g.id == gameId);
        normalizeGroups(loaded.library);
        try {
          await _ref.read(libraryRepositoryProvider).save(loaded);
        } on ChangedOnDisk {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, changedOnDiskMessage, error: false);
          return false;
        } catch (e) {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, '$e', error: true);
          return false;
        }
        if (_ref.read(selectedGameIdProvider) == gameId) {
          _ref.read(selectedGameIdProvider.notifier).clear();
        } else if (selectedWasGroup &&
            loaded.library.groups.every((gr) => gr.id != selectedId)) {
          final selection = _ref.read(selectedGameIdProvider.notifier);
          if (shown != null &&
              shown.id != gameId &&
              loaded.library.games.any((g) => g.id == shown!.id)) {
            selection.select(shown.id);
          } else {
            selection.clear();
          }
        }
        _ref.invalidate(libraryProvider);
        return true;
      });

  /// Remembers [memberId] as the picked member of [groupId] and saves.
  Future<bool> pickGroupMember(String groupId, String memberId,
      {BuildContext? context}) =>
      _enqueue(() async {
        final loaded = await _currentLoaded();
        if (loaded == null) return false;
        GameGroup? group;
        for (final gr in loaded.library.groups) {
          if (gr.id == groupId) group = gr;
        }
        if (group == null || !group.memberIds.contains(memberId)) return false;
        group.lastPickedId = memberId;
        try {
          await _ref.read(libraryRepositoryProvider).save(loaded);
        } on ChangedOnDisk {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, changedOnDiskMessage, error: false);
          return false;
        } catch (e) {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, '$e', error: true);
          return false;
        }
        _ref.invalidate(libraryProvider);
        return true;
      });

  /// Removes the group; its members become their own tiles again. When the
  /// split group is open, the pane stays on the shown member.
  Future<bool> splitGroup(String groupId, {BuildContext? context}) =>
      _enqueue(() async {
        final loaded = await _currentLoaded();
        if (loaded == null) return false;
        final index =
            loaded.library.groups.indexWhere((gr) => gr.id == groupId);
        if (index < 0) return false;
        Game? shown;
        if (_ref.read(selectedGameIdProvider) == groupId) {
          final byId = {for (final g in loaded.library.games) g.id: g};
          shown = resolvePickedMember(loaded.library.groups[index], byId);
        }
        loaded.library.groups.removeAt(index);
        try {
          await _ref.read(libraryRepositoryProvider).save(loaded);
        } on ChangedOnDisk {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, changedOnDiskMessage, error: false);
          return false;
        } catch (e) {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, '$e', error: true);
          return false;
        }
        if (_ref.read(selectedGameIdProvider) == groupId) {
          if (shown != null) {
            _ref.read(selectedGameIdProvider.notifier).select(shown.id);
          } else {
            _ref.read(selectedGameIdProvider.notifier).clear();
          }
        }
        _ref.invalidate(libraryProvider);
        return true;
      });

  /// Combines [tileIds] into one new group: selected groups flatten (their
  /// members join the new group and the old groups are removed), members end
  /// up in episode order, and the new group is selected. Does nothing with
  /// fewer than 2 resulting games.
  Future<String?> combineTiles({
    required String name,
    required List<String> tileIds,
    BuildContext? context,
  }) =>
      _enqueue(() async {
        final trimmed = name.trim();
        if (trimmed.isEmpty) return null;
        final loaded = await _currentLoaded();
        if (loaded == null) return null;
        final byId = {for (final g in loaded.library.games) g.id: g};
        final groupsById = {for (final g in loaded.library.groups) g.id: g};
        final gameIds = <String>[];
        final seen = <String>{};
        final absorbed = <String>{};
        for (final id in tileIds) {
          final group = groupsById[id];
          if (group != null) {
            absorbed.add(group.id);
            for (final memberId in group.memberIds) {
              if (byId.containsKey(memberId) && seen.add(memberId)) {
                gameIds.add(memberId);
              }
            }
          } else if (byId.containsKey(id) && seen.add(id)) {
            gameIds.add(id);
          }
        }
        if (gameIds.length < 2) return null;
        final group = createGroup(
          id: const Uuid().v4(),
          name: trimmed,
          members: [for (final id in gameIds) byId[id]!],
        );
        loaded.library.groups.removeWhere((gr) => absorbed.contains(gr.id));
        loaded.library.groups.add(group);
        normalizeGroups(loaded.library);
        if (loaded.library.groups.every((gr) => gr.id != group.id)) {
          _ref.invalidate(libraryProvider);
          return null;
        }
        try {
          await _ref.read(libraryRepositoryProvider).save(loaded);
        } on ChangedOnDisk {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return null;
          _tell(context, changedOnDiskMessage, error: false);
          return null;
        } catch (e) {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return null;
          _tell(context, '$e', error: true);
          return null;
        }
        _ref.read(multiSelectionProvider.notifier).clear();
        _ref.read(selectedGameIdProvider.notifier).select(group.id);
        _ref.invalidate(libraryProvider);
        return group.id;
      });

  /// Marks a group suggestion as "Not a series": it is never suggested again.
  Future<bool> dismissGroupSuggestion(String key,
      {BuildContext? context}) =>
      _enqueue(() async {
        final loaded = await _currentLoaded();
        if (loaded == null) return false;
        loaded.library.dismissedGroupSuggestions.add(key);
        try {
          await _ref.read(libraryRepositoryProvider).save(loaded);
        } on ChangedOnDisk {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, changedOnDiskMessage, error: false);
          return false;
        } catch (e) {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, '$e', error: true);
          return false;
        }
        _ref.invalidate(libraryProvider);
        return true;
      });

  /// Renames the group; the tile shows the new name.
  Future<bool> renameGroup(String groupId, String name,
      {BuildContext? context}) =>
      _enqueue(() async {
        final loaded = await _currentLoaded();
        if (loaded == null) return false;
        GameGroup? group;
        for (final gr in loaded.library.groups) {
          if (gr.id == groupId) group = gr;
        }
        if (group == null) return false;
        group.name = name;
        try {
          await _ref.read(libraryRepositoryProvider).save(loaded);
        } on ChangedOnDisk {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, changedOnDiskMessage, error: false);
          return false;
        } catch (e) {
          _ref.invalidate(libraryProvider);
          if (context?.mounted == false) return false;
          _tell(context, '$e', error: true);
          return false;
        }
        _ref.invalidate(libraryProvider);
        return true;
      });

  void _tell(BuildContext? context, String message, {required bool error}) {
    if (context == null || !context.mounted) return;
    if (error) {
      Toast(context).showError(message);
    } else {
      Toast(context).show(message);
    }
  }
}

const pickerFailedMessage = "Couldn't open the file dialog.";

/// Runs a native picker; a platform failure is logged and toasted, not thrown.
Future<T?> runPicker<T>(
  BuildContext context,
  Future<T?> Function() pick,
) async {
  try {
    return await pick();
  } on PlatformException catch (e) {
    debugPrint('File picker failed: ${e.code} ${e.message}');
    if (context.mounted) Toast(context).showError(pickerFailedMessage);
    return null;
  }
}

/// Cover picker seam: tests override this so no real dialog ever opens.
@riverpod
Future<String?> Function() coverPicker(Ref ref) => pickCoverFile;

Future<String?> pickCoverFile() async {
  final picked = await FilePicker.pickFiles(
    dialogTitle: 'Choose image',
    type: FileType.custom,
    allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
  );
  if (picked.isEmpty) return null;
  return picked.first.path;
}

enum PathPickMode { file, folder }

/// Path picker seam: tests override this so no real dialog ever opens.
@riverpod
Future<String?> Function(
        {String? initialDirectory, PathPickMode mode})
    pathPicker(Ref ref) => pickPath;

Future<String?> pickPath(
    {String? initialDirectory, PathPickMode mode = PathPickMode.file}) async {
  switch (mode) {
    case PathPickMode.folder:
      final uri = await FilePicker.pickDirectory(
        initialDirectory: initialDirectory,
      );
      if (uri == null) return null;
      return uri.isScheme('file') ? uri.toFilePath() : uri.path;
    case PathPickMode.file:
      final picked = await FilePicker.pickFiles(
        initialDirectory: initialDirectory,
        type: FileType.any,
      );
      if (picked.isEmpty) return null;
      return picked.first.path;
  }
}
