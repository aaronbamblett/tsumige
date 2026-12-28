// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/covers.dart';
import '../../../../core/model.dart';
import '../../../../core/trash.dart';
import '../../data/library_repository.dart';
import '../../domain/cover_source.dart';
import '../../domain/game_editor.dart';

/// Stores [bytes] as the game's cover and records [source] (a VNDB url, or
/// `file` for a local file). A new image starts at the default position, so
/// any saved [alignment] replaces the old one and null clears it. Image
/// caches follow the file version, so no manual eviction is needed.
Future<void> storeCoverBytes(
  BuildContext context,
  WidgetRef ref,
  Game game,
  List<int> bytes,
  String source, [
  Alignment? alignment,
]) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final dir = container.read(dataDirProvider);
  final editor = container.read(gameEditorProvider);
  final previousName = game.cover;
  Uint8List? previousBytes;
  if (isSafeArtFilename(previousName)) {
    final prevFile = File(p.join(dir.coversOriginal.path, previousName!));
    if (await prevFile.exists()) {
      previousBytes = await prevFile.readAsBytes();
    }
  }
  final name = await storeOriginal(
    dir,
    game.id,
    Uint8List.fromList(bytes),
    removePrevious: false,
  );
  final report = await generateThumbnails(dir, [(game.id, name)]);
  if (report.failed.isNotEmpty) {
    if (name != previousName) {
      final created = File(p.join(dir.coversOriginal.path, name));
      if (await created.exists()) await created.delete();
    } else if (previousBytes != null) {
      await storeOriginal(dir, game.id, previousBytes, removePrevious: false);
      await generateThumbnails(dir, [(game.id, previousName!)]);
    }
    throw CoverException.decodeFailed(report.failed.first.$2);
  }
  final saved = await editor.update(
    game.id,
    (g) {
      g.cover = name;
      g.coverSource = source;
      g.coverAlignment = alignment;
    },
    context: context.mounted ? context : null,
  );
  if (saved) {
    await removeOtherOriginals(dir, game.id, keepName: name);
  } else {
    if (name != previousName) {
      final created = File(p.join(dir.coversOriginal.path, name));
      if (await created.exists()) await created.delete();
    } else if (previousBytes != null) {
      await storeOriginal(dir, game.id, previousBytes, removePrevious: false);
    }
    if (isSafeArtFilename(previousName)) {
      await generateThumbnails(dir, [(game.id, previousName!)]);
    }
  }
  container.invalidate(coverExistsProvider);
  container.invalidate(artVersionProvider);
}

Future<void> storeBackgroundBytes(
  BuildContext context,
  WidgetRef ref,
  Game game,
  List<int> bytes,
  String source, [
  Alignment? alignment,
]) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final dir = container.read(dataDirProvider);
  final editor = container.read(gameEditorProvider);
  final previousName = game.background;
  Uint8List? previousBytes;
  if (isSafeArtFilename(previousName)) {
    final prevFile = File(p.join(dir.coversBackground.path, previousName!));
    if (await prevFile.exists()) {
      previousBytes = await prevFile.readAsBytes();
    }
  }
  final name = await storeBackground(
    dir,
    game.id,
    Uint8List.fromList(bytes),
    removePrevious: false,
  );
  final saved = await editor.update(
    game.id,
    (g) {
      g.background = name;
      g.backgroundSource = source;
      g.backgroundAlignment = alignment;
    },
    context: context.mounted ? context : null,
  );
  if (saved) {
    await removeOtherBackgrounds(dir, game.id, keepName: name);
  } else {
    if (name != previousName) {
      final created = File(p.join(dir.coversBackground.path, name));
      if (await created.exists()) await created.delete();
    } else if (previousBytes != null) {
      await storeBackground(dir, game.id, previousBytes, removePrevious: false);
    }
  }
  container.invalidate(coverExistsProvider);
  container.invalidate(artVersionProvider);
}

/// Drops the pane background: saves the library first so a failed write
/// never leaves a dangling reference, then moves the file to trash.
Future<void> clearBackground(
  BuildContext context,
  WidgetRef ref,
  Game game,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final dir = container.read(dataDirProvider);
  final editor = container.read(gameEditorProvider);
  final previousBackground = game.background;
  final saved = await editor.update(
    game.id,
    (g) {
      g.background = null;
      g.backgroundSource = null;
      g.backgroundAlignment = null;
    },
    context: context.mounted ? context : null,
  );
  if (!saved) return;
  if (previousBackground != null) {
    await trashBackground(
      dir,
      Game(id: game.id, background: previousBackground),
    );
  }
  container.invalidate(coverExistsProvider);
  container.invalidate(artVersionProvider);
}
