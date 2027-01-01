// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'cover_tile.dart';
import 'library_preferences.dart';
import 'library_query.dart';
import 'library_screen.dart';

class GroupPage extends ConsumerWidget {
  const GroupPage({super.key, required this.groupId});

  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = watchLibrary(ref);
    final group = findGroup(state.library, groupId);
    if (group == null || state.library == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go('/');
      });
      return const SizedBox.shrink();
    }
    final members = visibleGroupMembers(
      group,
      state.library!,
      watchQuery(ref),
    );
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: Text(group.name),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final columns = columnsFor(constraints.maxWidth);
            final tileWidth =
                (constraints.maxWidth - 32 - (columns - 1) * 12) / columns;
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            return RefreshIndicator(
              onRefresh: () => refreshLibrary(ref),
              child: GridView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 14,
                  childAspectRatio:
                    tileWidth / (tileWidth * 1.5 + 40 * textScale),
                ),
                itemCount: members.length,
                itemBuilder: (context, index) {
                  final game = members[index];
                  return CoverTile(
                    tile: SingleTile(game),
                    onTap: () => context.push('/game/${game.id}'),
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}
