// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../link/link_models.dart';
import '../player/player.dart';
import 'cover_image.dart';
import 'library_preferences.dart';
import 'library_query.dart';
import 'play_blocked.dart';

class GamePage extends ConsumerWidget {
  const GamePage({super.key, required this.gameId});

  final String gameId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = watchLibrary(ref);
    final game = findGame(state.library, gameId);
    if (game == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go('/');
      });
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final hasDescription =
        game.description != null && game.description!.isNotEmpty;
    final hasTags = game.tags.isNotEmpty;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: _Hero(game: game)),
                SliverToBoxAdapter(child: _Facts(game: game)),
                if (hasDescription || hasTags)
                  const SliverToBoxAdapter(child: _Divider()),
                if (hasDescription)
                  SliverToBoxAdapter(child: _Description(game: game)),
                if (hasDescription && hasTags)
                  const SliverToBoxAdapter(child: _Divider()),
                if (hasTags) SliverToBoxAdapter(child: _Tags(game: game)),
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: _Footer(
              game: game,
              online: state.online,
              running: state.library?.running,
            ),
          ),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.game});

  final LinkGame game;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final size = MediaQuery.sizeOf(context);
    final capped = size.height * 0.6;
    final height = capped < 430 ? capped : 430.0;
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GameArt(
            game: game,
            background: true,
            cacheWidth: (size.width * dpr).round(),
            cacheHeight: (height * dpr).round(),
          ),
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  scheme.surface.withValues(alpha: 0.7),
                  scheme.surface.withValues(alpha: 0),
                  scheme.surface.withValues(alpha: 0.55),
                  scheme.surface,
                ],
                stops: const [0, 0.21, 0.62, 1],
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _CircleButton(
                    tooltip: 'Back',
                    icon: FluentIcons.arrow_left_24_regular,
                    onPressed: () => context.pop(),
                  ),
                  const Expanded(child: SizedBox()),
                  _CircleIcon(
                    icon: game.favourite
                        ? FluentIcons.heart_24_filled
                        : FluentIcons.heart_24_regular,
                    color: game.favourite
                        ? scheme.primary
                        : Colors.white,
                    label: game.favourite
                        ? 'Marked as favourite'
                        : 'Not marked as favourite',
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  game.title,
                  style: const TextStyle(
                    fontSize: 27,
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                    color: Colors.white,
                    shadows: [
                      Shadow(blurRadius: 10, color: Color(0xB3000000)),
                    ],
                    fontFamilyFallback: ['Noto Sans CJK JP'],
                  ),
                ),
                if (game.originalTitle != null &&
                    game.originalTitle!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      game.originalTitle!,
                      style: TextStyle(
                        fontSize: 14.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 9),
                _Meta(game: game),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.game});

  final LinkGame game;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final parts = <Widget>[];
    if (game.rating != null) {
      parts.add(
        Text(
          '★ ${game.rating!.toStringAsFixed(1)}',
          style: TextStyle(
            color: brandStarColor(scheme.brightness),
            fontStyle: FontStyle.normal,
          ),
        ),
      );
    }
    if (game.votes != null) {
      parts.add(
        Text(
          'VNDB rating · ${game.votes} votes',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    if (game.released != null && game.released!.isNotEmpty) {
      parts.add(
        Text(game.released!, style: TextStyle(color: scheme.onSurface)),
      );
    }
    if (parts.isEmpty) return const SizedBox.shrink();
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 9,
      runSpacing: 4,
      children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i == 2)
            Container(width: 1, height: 13, color: scheme.outlineVariant),
          DefaultTextStyle.merge(
            style: const TextStyle(fontSize: 13),
            child: parts[i],
          ),
        ],
      ],
    );
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 48,
      height: 48,
      child: Center(
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.surface.withValues(alpha: 0.78),
            border: Border.all(color: scheme.outlineVariant),
            boxShadow: const [
              BoxShadow(blurRadius: 8, color: Color(0x73000000)),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Icon(
                icon,
                size: 22,
                color: Colors.white,
                semanticLabel: tooltip,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CircleIcon extends StatelessWidget {
  const _CircleIcon({
    required this.icon,
    required this.color,
    required this.label,
  });

  final IconData icon;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: label,
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.surface.withValues(alpha: 0.78),
          border: Border.all(color: scheme.outlineVariant),
          boxShadow: const [
            BoxShadow(blurRadius: 8, color: Color(0x73000000)),
          ],
        ),
        child: Icon(icon, size: 22, color: color),
      ),
    );
  }
}

class _Facts extends ConsumerWidget {
  const _Facts({required this.game});

  final LinkGame game;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = <(String, String)>[];
    if (game.status != null && game.status!.isNotEmpty) {
      entries.add(('Status', game.status!));
    }
    entries.add(('Played', formatPlaytime(game.playtimeSeconds)));
    final lastPlayed = game.lastPlayedAt == null
        ? null
        : DateTime.tryParse(game.lastPlayedAt!);
    if (lastPlayed != null) {
      entries.add(('Last played', formatPlayDay(lastPlayed, DateTime.now())));
    }
    if (game.lengthMinutes != null) {
      final minutes = game.lengthMinutes!;
      entries.add((
        'Length',
        minutes < 60 ? '<1 h' : '~${(minutes / 60).round()} h',
      ));
    }
    if (game.language != null && game.language!.isNotEmpty) {
      entries.add(('Language', game.language!));
    }
    if (entries.isEmpty && game.developers.isEmpty) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: Wrap(
        spacing: 12,
        runSpacing: 14,
        children: [
          for (final entry in entries)
            SizedBox(
              width: (MediaQuery.sizeOf(context).width - 40 - 24) / 3,
              child: _Fact(label: entry.$1, value: entry.$2),
            ),
          if (game.developers.isNotEmpty)
            SizedBox(
              width: (MediaQuery.sizeOf(context).width - 40 - 24) / 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Developer',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      for (final name in game.developers)
                        InkWell(
                          onTap: () {
                            setDeveloperFilter(ref, name);
                            context.go('/');
                          },
                          child: Text(
                            name,
                            style: TextStyle(
                              fontSize: 14,
                              color: scheme.primary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14),
        ),
      ],
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 1,
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      color: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}

class _Description extends StatelessWidget {
  const _Description({required this.game});

  final LinkGame game;

  @override
  Widget build(BuildContext context) {
    final description = game.description;
    if (description == null || description.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Description',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: const TextStyle(fontSize: 14, height: 1.5),
          ),
        ],
      ),
    );
  }
}

class _Tags extends ConsumerWidget {
  const _Tags({required this.game});

  final LinkGame game;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (game.tags.isEmpty) return const SizedBox.shrink();
    final known = {
      for (final tag in watchLibrary(ref).library?.vndbTags ?? const [])
        tag.$1.toLowerCase(),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'VNDB tags',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in game.tags)
                _TagChip(
                  label: tag,
                  onTap: known.contains(tag.toLowerCase())
                      ? () {
                          includeTag(ref, vndbTagFilter(tag));
                          context.go('/');
                        }
                      : null,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Footer extends ConsumerWidget {
  const _Footer({
    required this.game,
    required this.online,
    required this.running,
  });

  final LinkGame game;
  final bool? online;
  final LinkRunning? running;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = running;
    if (online == false) {
      return _FooterShell(
        children: [
          const _OfflineNote(),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: BrandGlassButton(
                  height: 52,
                  onPressed: () => refreshLibrary(ref),
                  icon: const Icon(
                    FluentIcons.arrow_clockwise_24_regular,
                    size: 20,
                  ),
                  label: const Text('Retry'),
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: PlayButton(onPressed: null, label: 'Play'),
              ),
            ],
          ),
        ],
      );
    }
    if (run != null && run.onPhone && run.gameId == game.id) {
      return _FooterShell(
        children: [
          Row(
            children: [
              Expanded(
                flex: 10,
                child: PlayButton(
                  onPressed: () => playGame(ref, context, game),
                  label: 'Resume',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 7,
                child: BrandGlassButton(
                  height: 52,
                  onPressed: () async {
                    if (!context.mounted) return;
                    if (await showQuitDialog(context) && context.mounted) {
                      await quitGame(ref, context);
                    }
                  },
                  icon: const Icon(FluentIcons.stop_24_regular, size: 20),
                  label: const Text('Quit game'),
                ),
              ),
            ],
          ),
        ],
      );
    }
    final blocked = playBlockedReason(game, run);
    return _FooterShell(
      children: [
        if (blocked != null) ...[
          _BlockedNote(text: blocked),
          const SizedBox(height: 12),
        ],
        PlayButton(
          onPressed: blocked == null
              ? () => playGame(ref, context, game)
              : null,
          label: 'Play',
        ),
      ],
    );
  }
}

class _FooterShell extends StatelessWidget {
  const _FooterShell({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0x1FE8C468),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0x66E8C468)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 12.5, color: scheme.onSurface),
      ),
    );
    if (onTap == null) return chip;
    return InkWell(
      borderRadius: BorderRadius.circular(11),
      onTap: onTap,
      child: chip,
    );
  }
}

class _OfflineNote extends StatelessWidget {
  const _OfflineNote();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            offlineTitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            offlineBody,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _BlockedNote extends StatelessWidget {
  const _BlockedNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurfaceVariant),
      ),
    );
  }
}
