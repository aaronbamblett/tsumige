// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'library_preferences.dart';
import 'library_query.dart';

Future<void> showFilterSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => const _FilterSheet(),
  );
}

class _FilterSheet extends ConsumerWidget {
  const _FilterSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adult = ref.watch(adultFilterProvider);
    final installed = ref.watch(installedFilterProvider);
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'Adult',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            RadioGroup<AdultFilter>(
              groupValue: adult,
              onChanged: (next) {
                if (next != null) {
                  ref.read(adultFilterProvider.notifier).state = next;
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final value in AdultFilter.values)
                    RadioListTile<AdultFilter>(
                      title: Text(adultFilterLabels[value]!),
                      value: value,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'Installed',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            RadioGroup<InstalledFilter>(
              groupValue: installed,
              onChanged: (next) {
                if (next != null) {
                  ref.read(installedFilterProvider.notifier).state = next;
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final value in InstalledFilter.values)
                    RadioListTile<InstalledFilter>(
                      title: Text(installedFilterLabels[value]!),
                      value: value,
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
