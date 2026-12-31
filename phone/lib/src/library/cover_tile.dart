// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'cover_image.dart';
import 'library_query.dart';

const _fallbackFamilies = ['Noto Sans CJK JP'];

class CoverTile extends StatelessWidget {
  const CoverTile({
    super.key,
    required this.tile,
    required this.onTap,
  });

  final LibraryTile tile;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final game = tile is SingleTile
        ? (tile as SingleTile).game
        : (tile as GroupTile).coverGame;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final dpr = MediaQuery.devicePixelRatioOf(context);
              return ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      GameArt(
                        game: game,
                        cacheWidth: (constraints.maxWidth * dpr).round(),
                        cacheHeight:
                            (constraints.maxWidth * 1.5 * dpr).round(),
                      ),
                      if (tile is GroupTile)
                        Positioned(
                          top: 6,
                          right: 6,
                          child: _CountBadge(
                            count: (tile as GroupTile).members.length,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Text(
              tile.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                height: 1.3,
                fontFamilyFallback: _fallbackFamilies,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            FluentIcons.collections_20_regular,
            size: 13,
            color: Colors.white,
            semanticLabel: '$count games',
          ),
          const SizedBox(width: 4),
          Text(
            '$count',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              height: 1,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
