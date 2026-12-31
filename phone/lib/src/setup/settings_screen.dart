// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../link/link_providers.dart';
import 'setup_licenses.dart';
import 'setup_routes.dart';

/// Test seam: reading the app version.
final settingsPackageInfoProvider = Provider<Future<PackageInfo> Function()>(
  (_) => PackageInfo.fromPlatform,
);

/// Test seam: opening the source code link.
final settingsLinkOpenerProvider = Provider<Future<bool> Function(Uri url)>(
  (_) => launchUrl,
);

/// From the library's header. Shows the paired computer with Unpair, and
/// the About rows: version, source code, licences.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    ensureSetupLicenses();
  }

  Future<void> _unpair(String pcName) async {
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Unpair from $pcName?'),
        content: const Text(
          'This phone will forget the computer. Scan a new QR code to use Tsumige on this phone again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: scheme.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Unpair'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await ref.read(pairedPcProvider.notifier).forget();
    if (mounted) {
      context.go(SetupPaths.setup);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final paired = ref.watch(pairedPcProvider);
    final packageInfoLoader = ref.watch(settingsPackageInfoProvider);
    final linkOpener = ref.watch(settingsLinkOpenerProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Computer',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          if (paired != null)
            ListTile(
              leading: Icon(
                FluentIcons.phone_24_regular,
                color: scheme.primary,
                size: 24,
              ),
              title: Text(paired.pcName),
              trailing: TextButton(
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                onPressed: () => _unpair(paired.pcName),
                child: const Text('Unpair'),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'About',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          FutureBuilder<PackageInfo>(
            future: packageInfoLoader(),
            builder: (context, snapshot) => ListTile(
              leading: Icon(
                FluentIcons.info_24_regular,
                color: scheme.primary,
                size: 24,
              ),
              title: const Text('Version'),
              trailing: Text(snapshot.data?.version ?? '…'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            ),
          ),
          ListTile(
            leading: Icon(
              FluentIcons.open_24_regular,
              color: scheme.primary,
              size: 24,
            ),
            title: const Text('Source code'),
            subtitle: Text(
              'github.com/aaronbamblett/tsumige',
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
            trailing: Icon(
              FluentIcons.chevron_right_24_regular,
              color: scheme.onSurfaceVariant,
              size: 20,
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            onTap: () => linkOpener(
              Uri.parse('https://github.com/aaronbamblett/tsumige'),
            ),
          ),
          ListTile(
            leading: Icon(
              FluentIcons.book_information_24_regular,
              color: scheme.primary,
              size: 24,
            ),
            title: const Text('Licences'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => const LicensePage(
                  applicationName: 'Tsumige for Android',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
