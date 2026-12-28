// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/constants/pref_keys.dart' as keys;
import 'package:tsumige/src/core/group_detection.dart';
import 'package:tsumige/src/core/groups.dart';
import 'package:tsumige/src/core/model.dart';
import 'package:tsumige/src/core/vndb.dart';
import 'package:tsumige/src/features/library/domain/folder_import.dart';
import 'package:tsumige/src/features/library/domain/library_query.dart';
import 'package:tsumige/src/features/library/domain/vndb_markup.dart';
import 'package:tsumige/src/utils/prefs/app_prefs.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';

void main() {
  test('VNDB float image.sexual >= 1.0 sets imageSexual >= 1', () async {
    final mock = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'results': [
            {
              'id': 'v1',
              'title': 'Explicit Float',
              'image': {'url': 'https://t.vndb.org/cv/1.jpg', 'sexual': 1.45},
            },
            {
              'id': 'v2',
              'title': 'Safe Float',
              'image': {'url': 'https://t.vndb.org/cv/2.jpg', 'sexual': 0.4},
            },
          ],
        }),
        200,
      );
    });
    final client = VndbClient(client: mock);
    final results = await client.search('test');
    expect(results[0].imageSexual, greaterThanOrEqualTo(1));
    expect(results[1].imageSexual, 0);
  });

  test('VNDB markup caps recursion depth and preserves spoilers after unclosed tags', () {
    final deep = '${'[b]' * 5000}hi';
    expect(vndbPlainText(deep), contains('hi'));

    final nodes = parseVndbMarkup('[b]Note: [spoiler]secret[/spoiler]');
    expect(nodes.whereType<SpoilerNode>(), hasLength(1));
  });

  testWidgets('link inside hidden spoiler stays hidden until tapped to reveal', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VndbMarkupText(
            text: '[spoiler][url=https://example.com]secret[/url][/spoiler]',
          ),
        ),
      ),
    );
    final rich = tester.widget<Text>(find.byType(Text));
    final root = rich.textSpan! as TextSpan;
    // Walk down to the leaf span.
    TextSpan leaf = root;
    while (leaf.children != null && leaf.children!.isNotEmpty) {
      leaf = leaf.children!.first as TextSpan;
    }
    expect(leaf.text, 'secret');
    expect(leaf.style?.backgroundColor, isNotNull);
    expect(leaf.style?.color, leaf.style?.backgroundColor);
  });

  test('TagInclude and TagExclude enforce case-insensitive mutual exclusion', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    container.read(tagIncludeProvider.notifier).include('Mystery');
    container.read(tagIncludeProvider.notifier).include('mystery');
    expect(container.read(tagIncludeProvider), ['Mystery']);

    container.read(tagIncludeProvider.notifier).cycle('mystery');
    expect(container.read(tagIncludeProvider), isEmpty);
    expect(container.read(tagExcludeProvider), ['mystery']);

    container.read(tagIncludeProvider.notifier).include('MYSTERY');
    expect(container.read(tagExcludeProvider), isEmpty);
    expect(container.read(tagIncludeProvider), ['MYSTERY']);
  });

  test('GroupTile hides adult member covers when AdultFilter.hide is active', () {
    final ep1 = Game(id: 'e1', title: 'Series Ep 1', adultVndb: true);
    final ep2 = Game(id: 'e2', title: 'Series Ep 2', adultVndb: false);
    final lib = Library(
      games: [ep1, ep2],
      groups: [GameGroup(id: 'gr1', name: 'Series', memberIds: ['e1', 'e2'])],
    );
    final tiles = applyGroupedQuery(
      lib,
      const LibraryQuery(adult: keys.AdultFilter.hide),
    );
    final groupTile = tiles.single as GroupTile;
    expect(groupTile.visible.map((g) => g.id), ['e2']);
    expect(groupTile.coverGame.id, 'e2');
  });

  test('low-rating VNDB tags (<1.0) do not falsely match rating >= 1.0 filter', () {
    final game = Game(
      id: 'g1',
      title: 'Test',
      vndbTags: const [
        VndbTag(name: 'Rare Tag', rating: 0.5, spoiler: 0, category: 'cont'),
      ],
    );
    final kept = applyQuery(
      [game],
      LibraryQuery(includeTags: {vndbTagFilter('Rare Tag')}),
    );
    expect(kept, isEmpty);
  });

  test('suggestGroups ignores empty prefixes, skips bridging through groups, and sorts fullwidth', () {
    final bare1 = Game(id: 'b1', title: 'Episode 1', vndbId: 'v1');
    final bare2 = Game(id: 'b2', title: 'Episode 2', vndbId: 'v1');
    expect(suggestGroups(Library(games: [bare1, bare2])), isEmpty);

    final s1 = Game(
      id: 's1',
      title: 'Saga Episode 1',
      vndbId: 'v10',
      relations: const [
        VnRelation(vndbId: 'v11', relation: 'seq', title: '', official: true),
      ],
    );
    final s2 = Game(
      id: 's2',
      title: 'Saga Episode 2',
      vndbId: 'v11',
      relations: const [
        VnRelation(vndbId: 'v12', relation: 'seq', title: '', official: true),
      ],
    );
    final s3 = Game(id: 's3', title: 'Saga Episode 3', vndbId: 'v12');
    final bridged = suggestGroups(
      Library(
        games: [s1, s2, s3],
        groups: [GameGroup(id: 'g1', name: 'Existing', memberIds: ['s2'])],
      ),
    );
    expect(bridged, isEmpty);

    expect(episodePartNumber('Story Episode ２'), 2.0);
    expect(episodePartNumber('Story Vol.１．５'), 1.5);
  });

  test('VndbRequestQueue.cancel interrupts an active 429 retry wait', () async {
    final waitStarted = Completer<void>();
    final neverFinishes = Completer<void>();
    final queue = VndbRequestQueue(
      search: (_) async => throw const VndbException('HTTP 429', statusCode: 429),
      retryWait: const Duration(seconds: 60),
      delay: (_) {
        if (!waitStarted.isCompleted) waitStarted.complete();
        return neverFinishes.future;
      },
    );
    final future = queue.run('test');
    await waitStarted.future;
    queue.cancel();
    await expectLater(future, throwsA(isA<VndbCancelled>()));
  });
}
