// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import 'src/library/library_preferences.dart';
import 'src/library/router.dart';

Future<void> main() async {
  registerFontLicenses();
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ProviderScope(
      overrides: await libraryPreferenceOverrides(),
      child: const TsumigePhoneApp(),
    ),
  );
}

class TsumigePhoneApp extends StatelessWidget {
  const TsumigePhoneApp({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = buildAppTheme(
      theme: kDefaultAppTheme,
      brightness: Brightness.dark,
      customSeed: const Color(0xFF7C7BFF),
    );
    return MaterialApp.router(
      title: 'Tsumige',
      theme: theme,
      darkTheme: theme,
      themeMode: ThemeMode.dark,
      routerConfig: _router,
    );
  }
}

final _router = buildPhoneRouter();
