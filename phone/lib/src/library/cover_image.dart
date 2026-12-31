// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../link/link_cache.dart';
import '../link/link_models.dart';
import '../link/link_providers.dart';

Alignment _alignmentOf(ArtAlignment? value, Alignment fallback) => value == null
    ? fallback
    : Alignment(value.x * 2 - 1, value.y * 2 - 1);

ArtRequest? artRequestOf(LinkGame game, {required bool background}) {
  if (background) {
    if (game.background != null) {
      return ArtRequest(game.id, ArtKind.background, game.background!);
    }
  } else if (game.cover != null) {
    return ArtRequest(game.id, ArtKind.cover512, game.cover!);
  }
  return null;
}

class GameArt extends ConsumerWidget {
  const GameArt({
    super.key,
    required this.game,
    this.background = false,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.cacheHeight,
  });

  final LinkGame game;
  final bool background;
  final BoxFit fit;
  final int? cacheWidth;
  final int? cacheHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final request = artRequestOf(game, background: background);
    if (request == null) return const _ArtPlaceholder();
    final art = ref.watch(artProvider(request));
    return art.when(
      data: (file) => file == null
          ? const _ArtPlaceholder()
          : _ArtImage(
              file: file,
              version: request.version,
              fit: fit,
              alignment: _alignmentOf(
                background ? game.backgroundAlignment : game.coverAlignment,
                background ? Alignment.topCenter : Alignment.center,
              ),
              cacheWidth: cacheWidth,
              cacheHeight: cacheHeight,
            ),
      loading: () => const _ArtPlaceholder(),
      error: (_, _) => const _ArtPlaceholder(),
    );
  }
}

class _ArtPlaceholder extends StatelessWidget {
  const _ArtPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(color: Theme.of(context).colorScheme.surfaceContainerHigh);
  }
}

ImageProvider coverArtImage({
  required File file,
  required String version,
  int? cacheWidth,
  int? cacheHeight,
}) => ResizeImage(
  VersionedFileImage(file, version: version),
  width: cacheWidth,
  height: cacheHeight,
  policy: ResizeImagePolicy.fit,
);

class _ArtImage extends StatelessWidget {
  const _ArtImage({
    required this.file,
    required this.version,
    required this.fit,
    required this.alignment,
    this.cacheWidth,
    this.cacheHeight,
  });

  final File file;
  final String version;
  final BoxFit fit;
  final Alignment alignment;
  final int? cacheWidth;
  final int? cacheHeight;

  @override
  Widget build(BuildContext context) {
    return Image(
      image: coverArtImage(
        file: file,
        version: version,
        cacheWidth: cacheWidth,
        cacheHeight: cacheHeight,
      ),
      fit: fit,
      alignment: alignment,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const _ArtPlaceholder(),
    );
  }
}

class VersionedFileImage extends FileImage {
  const VersionedFileImage(super.file, {required this.version});

  final String version;

  @override
  bool operator ==(Object other) =>
      other is VersionedFileImage &&
      other.file.path == file.path &&
      other.version == version;

  @override
  int get hashCode => Object.hash(file.path, version);
}
