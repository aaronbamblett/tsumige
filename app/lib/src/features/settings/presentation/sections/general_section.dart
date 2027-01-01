// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../utils/prefs/app_prefs.dart';
import 'settings_widgets.dart';

class GeneralSection extends ConsumerWidget {
  const GeneralSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final runAtStartup = ref.watch(runAtStartupProvider);
    final minimizeToTray = ref.watch(minimizeToTrayProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroup(
          title: 'Run Tsumige when my computer starts',
          subtitle: 'Starts in the system tray, without a window.',
          control: Switch(
            key: const Key('settings-run-at-startup'),
            value: runAtStartup,
            onChanged: (value) =>
                ref.read(runAtStartupProvider.notifier).set(value),
          ),
        ),
        SettingsGroup(
          title: 'Minimize to tray',
          subtitle:
              'Closing the window keeps Tsumige running in the system tray.',
          divider: false,
          control: Switch(
            key: const Key('settings-minimize-to-tray'),
            value: minimizeToTray,
            onChanged: (value) =>
                ref.read(minimizeToTrayProvider.notifier).set(value),
          ),
        ),
      ],
    );
  }
}
