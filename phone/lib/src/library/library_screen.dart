// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../link/link_models.dart';
import '../link/link_providers.dart';
import '../player/player.dart';
import 'cover_image.dart';
import 'play_blocked.dart';
import 'cover_tile.dart';
import 'filter_sheet.dart';
import 'library_preferences.dart';
import 'library_query.dart';
import 'sort_sheet.dart';

int columnsFor(double width) {
  final available = width - 32;
  return (available / 131).ceil().clamp(3, 12);
}

class LibraryScreen extends HookConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useEffect(() {
      final listener = AppLifecycleListener(
        onResume: () => refreshLibrary(ref),
      );
      return listener.dispose;
    }, const []);
    final searching = useState(false);
    final scheme = Theme.of(context).colorScheme;
    final state = watchLibrary(ref);
    final online = state.online;
    useEffect(() {
      if (online != false) return null;
      var busy = false;
      final timer = Timer.periodic(
        const Duration(seconds: 10),
        (_) async {
          if (busy) return;
          if (WidgetsBinding.instance.lifecycleState !=
              AppLifecycleState.resumed) {
            return;
          }
          if (ref.read(playBusyProvider)) return;
          if (ref.read(libraryProvider).refreshing) return;
          busy = true;
          try {
            await refreshLibrary(ref);
          } finally {
            busy = false;
          }
        },
      );
      return timer.cancel;
    }, [online]);
    return PopScope(
      canPop: !searching.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          ref.read(librarySearchProvider.notifier).state = '';
          searching.value = false;
        }
      },
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: SafeArea(
          child: Column(
            children: [
              _Header(
                state: state,
                searching: searching.value,
                onSearch: () => searching.value = true,
                onCloseSearch: () {
                  ref.read(librarySearchProvider.notifier).state = '';
                  searching.value = false;
                },
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => refreshLibrary(ref),
                  child: _LibraryBody(online: online, library: state.library),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.state,
    required this.searching,
    required this.onSearch,
    required this.onCloseSearch,
  });

  final LibraryState state;
  final bool searching;
  final VoidCallback onSearch;
  final VoidCallback onCloseSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (searching) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              IconButton(
                iconSize: 24,
                tooltip: 'Back',
                constraints: const BoxConstraints(
                  minWidth: 48,
                  minHeight: 48,
                ),
                onPressed: onCloseSearch,
                icon: const Icon(FluentIcons.arrow_left_24_regular),
              ),
              Expanded(
                child: TextField(
                  autofocus: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    hintText: 'Search',
                    border: InputBorder.none,
                  ),
                  style: const TextStyle(fontSize: 16),
                  onChanged: (value) => ref
                      .read(librarySearchProvider.notifier)
                      .state = value,
                ),
              ),
              const SizedBox(width: 16),
            ],
          ),
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Image.asset(
              'packages/tsumige_shared/assets/icon/tsumige_mark.png',
              width: 32,
              height: 32,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Tsumige',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 1),
                  _PcLine(state: state),
                ],
              ),
            ),
            _HeaderButton(
              tooltip: 'Search',
              icon: FluentIcons.search_24_regular,
              onPressed: onSearch,
            ),
            _HeaderButton(
              tooltip: 'Filter',
              icon: FluentIcons.filter_24_regular,
              badge: activeFilterCount(watchQuery(ref)),
              onPressed: () => showFilterSheet(context, ref),
            ),
            _HeaderButton(
              tooltip: 'Settings',
              icon: FluentIcons.settings_24_regular,
              onPressed: () => context.push('/settings'),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.badge = 0,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.center,
      children: [
        IconButton(
          iconSize: 24,
          tooltip: tooltip,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          padding: EdgeInsets.zero,
          onPressed: onPressed,
          icon: Icon(icon),
        ),
        if (badge > 0)
          Positioned(
            right: 4,
            top: 4,
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.primary,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$badge',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: scheme.onPrimary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _PcLine extends StatelessWidget {
  const _PcLine({required this.state});

  final LibraryState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final online = state.online;
    final pcName = state.library?.pcName ?? '';
    final dot = Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: online == true
            ? BrandColors.of(context).success
            : scheme.outline,
      ),
    );
    if (online == null) {
      return Row(children: [dot]);
    }
    return Row(
      children: [
        dot,
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            online ? pcName : '$pcName · Offline',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _LibraryBody extends ConsumerWidget {
  const _LibraryBody({required this.online, required this.library});

  final bool? online;
  final LinkLibrary? library;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = watchQuery(ref);
    final games = library == null
        ? const <LibraryTile>[]
        : applyGroupedQuery(library!, query);
    final adult = ref.watch(adultFilterProvider);
    final recent = library == null || query.search.isNotEmpty
        ? null
        : recentGame(library!, adult);
    final noMatch =
        games.isEmpty && (library?.games.isNotEmpty ?? false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = columnsFor(constraints.maxWidth);
        final tileWidth =
            (constraints.maxWidth - 32 - (columns - 1) * 12) / columns;
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (recent != null) ...[
                      const _SectionLabel('Recently played'),
                      const SizedBox(height: 10),
                      _HeroCard(
                        game: recent,
                        online: online == true,
                        running: library?.running,
                      ),
                    ],
                    const _LibraryRow(),
                    const _ActiveChips(),
                    SizedBox(height: activeFilterCount(query) > 0 ? 2 : 10),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
              sliver: noMatch
                  ? const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: Text('No games match')),
                    )
                  : SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 14,
                        childAspectRatio:
                            tileWidth / (tileWidth * 1.5 + 40 * textScale),
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final tile = games[index];
                          return CoverTile(
                            tile: tile,
                            onTap: () {
                              if (tile is GroupTile) {
                                context.push('/group/${tile.group.id}');
                              } else {
                                context.push('/game/${tile.key}');
                              }
                            },
                          );
                        },
                        childCount: games.length,
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _LibraryRow extends ConsumerWidget {
  const _LibraryRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final field = ref.watch(sortFieldProvider);
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            'Library',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => showSortSheet(context, ref),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        FluentIcons.arrow_sort_20_regular,
                        size: 18,
                        color: brandBrightAccent(
                          Theme.of(context).colorScheme,
                        ),
                        semanticLabel: 'Sort',
                      ),
                      const SizedBox(width: 6),
                      Text(
                        sortLabels[field]!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: brandBrightAccent(
                            Theme.of(context).colorScheme,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActiveChips extends ConsumerWidget {
  const _ActiveChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = watchQuery(ref);
    final scheme = Theme.of(context).colorScheme;
    final chips = <Widget>[
      if (query.favouritesOnly)
        FilterRemoveChip(
          label: 'Favourites',
          onRemove: () => setFavouritesOnly(ref, false),
        ),
      if (query.developer != null)
        FilterRemoveChip(
          label: 'Developer: ${query.developer}',
          onRemove: () => setDeveloperFilter(ref, null),
        ),
      if (query.installed != InstalledFilter.all)
        FilterRemoveChip(
          label: installedFilterLabels[query.installed]!,
          onRemove: () => setInstalledFilter(ref, InstalledFilter.all),
        ),
      for (final status in query.includeStatuses)
        FilterRemoveChip(
          label: statusChipLabel(status),
          icon: Icons.check_box_rounded,
          iconColor: scheme.primary,
          onRemove: () => setStatusInclude(ref, [
            for (final s in query.includeStatuses)
              if (s != status) s,
          ]),
        ),
      for (final status in query.excludeStatuses)
        FilterRemoveChip(
          label: statusChipLabel(status),
          icon: Icons.disabled_by_default_rounded,
          iconColor: scheme.error,
          onRemove: () => setStatusExclude(ref, [
            for (final s in query.excludeStatuses)
              if (s != status) s,
          ]),
        ),
      for (final tag in query.includeTags)
        FilterRemoveChip(
          label: tagChipLabel(tag),
          icon: Icons.check_box_rounded,
          iconColor: scheme.primary,
          onRemove: () => setTagInclude(ref, [
            for (final t in query.includeTags)
              if (t != tag) t,
          ]),
        ),
      for (final tag in query.excludeTags)
        FilterRemoveChip(
          label: tagChipLabel(tag),
          icon: Icons.disabled_by_default_rounded,
          iconColor: scheme.error,
          onRemove: () => setTagExclude(ref, [
            for (final t in query.excludeTags)
              if (t != tag) t,
          ]),
        ),
      if (query.adult != AdultFilter.all)
        FilterRemoveChip(
          label: adultFilterLabels[query.adult]!,
          onRemove: () => setAdultFilter(ref, AdultFilter.all),
        ),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < chips.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              chips[i],
            ],
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: scheme.primary,
                ),
                onPressed: () => clearAllFilters(ref),
                child: const Text('Clear all'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroCard extends ConsumerWidget {
  const _HeroCard({
    required this.game,
    required this.online,
    required this.running,
  });

  final LinkGame game;
  final bool online;
  final LinkRunning? running;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final width = MediaQuery.sizeOf(context).width - 32;
    return GestureDetector(
      onTap: () => context.push('/game/${game.id}'),
      child: Container(
        height: 172,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GameArt(
              game: game,
              background: true,
              cacheWidth: (width * dpr).round(),
              cacheHeight: (172 * dpr).round(),
            ),
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    scheme.surface.withValues(alpha: 0),
                    scheme.surface.withValues(alpha: 0.88),
                  ],
                  stops: const [0.3, 1],
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 88,
              bottom: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    game.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      color: Colors.white,
                      shadows: [
                        Shadow(
                          blurRadius: 10,
                          color: Color(0xB3000000),
                        ),
                      ],
                      fontFamilyFallback: ['Noto Sans CJK JP'],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _heroSubtitle(game),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFFD9D1EA),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 14,
              bottom: 14,
              child: RoundPlayButton(
                onPressed:
                    online && playBlockedReason(game, running) == null
                    ? () => playGame(ref, context, game)
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _heroSubtitle(LinkGame game) {
  final playtime = formatPlaytime(game.playtimeSeconds);
  final at = game.lastPlayedAt == null
      ? null
      : DateTime.tryParse(game.lastPlayedAt!);
  if (at == null) return playtime;
  return '$playtime · ${formatPlayDay(at, DateTime.now())}';
}
