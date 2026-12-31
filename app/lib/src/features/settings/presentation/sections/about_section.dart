// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../constants/app_distribution.dart';
import '../../../../core/app_update.dart';
import '../../../../core/version.dart';
import '../../../../utils/prefs/app_prefs.dart';
import 'package:tsumige_shared/tsumige_shared.dart';
import '../../../../utils/toast.dart';
import '../../../../widgets/tsumige_logo.dart';
import 'app_update_dialog.dart';
import 'settings_widgets.dart';

/// Opens the project repository in the browser. Overridden in tests so no
/// browser opens.
final githubUrlOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) => launchUrl,
);

final _repoUri = Uri.parse('https://github.com/aaronbamblett/tsumige');

class AboutSection extends ConsumerStatefulWidget {
  const AboutSection({super.key});

  @override
  ConsumerState<AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends ConsumerState<AboutSection> {
  var _checking = false;

  Future<void> _checkForUpdates() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final update = await ref.read(appUpdateCheckerProvider)();
      if (!mounted) return;
      if (update == null) {
        Toast(context).show('Tsumige is up to date');
      } else {
        await showAppUpdateDialog(context: context, update: update);
      }
    } catch (_) {
      if (!mounted) return;
      Toast(context).show('Could not check for updates');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final flatpak = isFlatpakEnvironment();
    final checkOnLaunch = ref.watch(checkForUpdatesOnLaunchProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const TsumigeLogo(size: 48),
            const SizedBox(width: 12),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Tsumige', style: theme.textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text('Version $appVersion', style: muted),
              ],
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Divider(height: 1, color: theme.colorScheme.outlineVariant),
        ),
        if (!flatpak) ...[
          SettingsRow(
            label: 'Check for updates on launch',
            hint: 'Checks GitHub releases when Tsumige opens.',
            control: Align(
              alignment: Alignment.centerRight,
              child: Switch(
                value: checkOnLaunch,
                onChanged: (value) =>
                    ref.read(checkForUpdatesOnLaunchProvider.notifier).set(value),
              ),
            ),
          ),
          SettingsRow(
            label: 'Updates',
            control: Align(
              alignment: Alignment.centerRight,
              child: BrandGlassButton(
                height: 40,
                expand: false,
                onPressed: _checking ? null : _checkForUpdates,
                icon: const Icon(
                  FluentIcons.arrow_sync_20_regular,
                  size: 20,
                ),
                label: Text(_checking ? 'Checking…' : 'Check for updates'),
              ),
            ),
          ),
        ],
        SettingsRow(
          label: 'License',
          control: Align(
            alignment: Alignment.centerRight,
            child: Text('MPL-2.0', style: theme.textTheme.bodyMedium),
          ),
        ),
        SettingsRow(
          label: 'Source code',
          control: Align(
            alignment: Alignment.centerRight,
            child: BrandGlassButton(
              height: 40,
              expand: false,
              onPressed: () => ref.read(githubUrlOpenerProvider)(_repoUri),
              icon: const Icon(FluentIcons.code_20_regular, size: 20),
              label: const Text('GitHub'),
            ),
          ),
        ),
      ],
    );
  }
}
