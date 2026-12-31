// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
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
}) => CoverArtImage(
  file: file,
  version: version,
  boxWidth: cacheWidth,
  boxHeight: cacheHeight,
);

// Decodes only what the box shows: cover-fit from the picture's own size.
@immutable
class CoverArtImage extends ImageProvider<CoverArtImage> {
  const CoverArtImage({
    required this.file,
    required this.version,
    this.boxWidth,
    this.boxHeight,
  });

  final File file;
  final String version;
  final int? boxWidth;
  final int? boxHeight;

  @override
  Future<CoverArtImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CoverArtImage>(this);

  @override
  ImageStreamCompleter loadImage(
    CoverArtImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadAsync(key, decode),
    scale: 1.0,
    debugLabel: key.file.path,
  );

  static Future<ui.Codec> _loadAsync(
    CoverArtImage key,
    ImageDecoderCallback decode,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      await key.file.readAsBytes(),
    );
    return decode(
      buffer,
      getTargetSize: (intrinsicWidth, intrinsicHeight) {
        var scale = 1.0;
        if (key.boxWidth != null) {
          scale = key.boxWidth! / intrinsicWidth;
        }
        if (key.boxHeight != null) {
          final heightScale = key.boxHeight! / intrinsicHeight;
          scale = key.boxWidth == null
              ? heightScale
              : (heightScale > scale ? heightScale : scale);
        }
        if (scale >= 1) {
          return const ui.TargetImageSize();
        }
        final targetWidth = (intrinsicWidth * scale).round();
        final targetHeight = (intrinsicHeight * scale).round();
        return ui.TargetImageSize(
          width: targetWidth < 1 ? 1 : targetWidth,
          height: targetHeight < 1 ? 1 : targetHeight,
        );
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CoverArtImage &&
      other.file.path == file.path &&
      other.version == version &&
      other.boxWidth == boxWidth &&
      other.boxHeight == boxHeight;

  @override
  int get hashCode => Object.hash(file.path, version, boxWidth, boxHeight);
}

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

