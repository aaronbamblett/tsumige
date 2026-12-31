// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'library_preferences.dart';
import 'library_query.dart';

Future<void> showSortSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => const _SortSheet(),
  );
}

class _SortSheet extends ConsumerWidget {
  const _SortSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final field = ref.watch(sortFieldProvider);
    final ascending = ref.watch(sortAscendingProvider);
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RadioGroup<LibrarySort>(
              groupValue: field,
              onChanged: (next) {
                if (next != null) {
                  ref.read(sortFieldProvider.notifier).state = next;
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final value in LibrarySort.values)
                    RadioListTile<LibrarySort>(
                      title: Text(sortLabels[value]!),
                      value: value,
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            RadioGroup<bool>(
              groupValue: ascending,
              onChanged: (next) {
                if (next != null) {
                  ref.read(sortAscendingProvider.notifier).state = next;
                }
              },
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioListTile<bool>(
                    title: Text('Ascending'),
                    value: true,
                  ),
                  RadioListTile<bool>(
                    title: Text('Descending'),
                    value: false,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
