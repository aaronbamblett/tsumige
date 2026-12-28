// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige/src/constants/app_theme.dart';
import 'package:tsumige/src/utils/desktop/desktop_fullscreen.dart';
import 'package:tsumige/src/utils/desktop/linux_button_layout.dart';
import 'package:tsumige/src/utils/prefs/prefs_mixin.dart';
import 'package:tsumige/src/utils/theme/app_theme_builder.dart';
import 'package:tsumige/src/utils/theme/brand.dart';
import 'package:tsumige/src/utils/theme/oklch_contrast.dart';
import 'package:tsumige/src/widgets/desktop/desktop_title_bar.dart';

void main() {
  group('LinuxButtonLayout parsing', () {
    test('defaults to trailing minimize, maximize, close when missing and respects empty layout', () {
      final fallback = parseLinuxButtonLayout(null);
      expect(fallback.leading, isEmpty);
      expect(fallback.trailing, LinuxButtonLayout.fallback.trailing);

      final none = parseLinuxButtonLayout('menu:');
      expect(none.leading, isEmpty);
      expect(none.trailing, isEmpty);
    });

    test('parses leading Ubuntu/macOS-style layout', () {
      final layout = parseLinuxButtonLayout('close,minimize,maximize:menu');
      expect(layout.leading, [
        LinuxWindowButton.close,
        LinuxWindowButton.minimize,
        LinuxWindowButton.maximize,
      ]);
      expect(layout.trailing, isEmpty);
    });

    test('parses split layout ignoring unknown tokens', () {
      final layout = parseLinuxButtonLayout(
        'close,menu:minimize,spacer,maximize',
      );
      expect(layout.leading, [LinuxWindowButton.close]);
      expect(layout.trailing, [
        LinuxWindowButton.minimize,
        LinuxWindowButton.maximize,
      ]);
    });
  });

  group('OKLCH contrast and dark theme highlights', () {
    test('solveContrast lifts dark low-contrast seed primary', () {
      final darkCustom = schemeFor(
        AppTheme.custom,
        Brightness.dark,
        const Color(0xFF1A1040),
      );
      final target = contrastRatio(
        darkCustom.onSurfaceVariant,
        darkCustom.surface,
      );
      expect(
        contrastRatio(darkCustom.primary, darkCustom.surface),
        greaterThanOrEqualTo(target - 0.1),
      );
    });

    test('every named dark theme supplies navSelectedFill with strong contrast', () {
      for (final theme in AppTheme.values) {
        if (theme == AppTheme.custom) continue;
        final built = buildAppTheme(
          theme: theme,
          brightness: Brightness.dark,
          customSeed: Colors.indigo,
        );
        final brand = built.extension<BrandColors>()!;
        expect(brand.navSelectedFill, isNotNull, reason: theme.name);
        expect(
          contrastRatio(built.colorScheme.onSurface, brand.navSelectedFill!),
          greaterThanOrEqualTo(4.5),
          reason: theme.name,
        );
      }
    });
  });

  group('Desktop fullscreen toggle & title bar controls', () {
    setUp(() {
      resetDesktopFullscreenForTesting();
      linuxButtonLayoutNotifier.value = LinuxButtonLayout.fallback;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            (call) async => false,
          );
    });

    tearDown(() {
      resetDesktopFullscreenForTesting();
      linuxButtonLayoutNotifier.value = LinuxButtonLayout.fallback;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            null,
          );
    });

    test('toggleDesktopFullscreen calls driver and rolls back on failure', () async {
      final calls = <bool>[];
      debugDesktopFullscreenDriver = (value) async {
        calls.add(value);
      };
      await toggleDesktopFullscreen();
      expect(desktopFullscreenNotifier.value, isTrue);
      expect(calls, [true]);

      debugDesktopFullscreenDriver = (value) async {
        throw StateError('failed');
      };
      await toggleDesktopFullscreen();
      expect(desktopFullscreenNotifier.value, isTrue);
    });

    testWidgets('DesktopTitleBar shows exit fullscreen button when fullscreen',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            theme: buildAppTheme(
              theme: AppTheme.indigoNight,
              brightness: Brightness.dark,
              customSeed: Colors.indigo,
            ),
            home: const Scaffold(body: DesktopTitleBar()),
          ),
        ),
      );
      expect(find.byType(DesktopExitFullscreenButton), findsNothing);
      desktopFullscreenNotifier.value = true;
      await tester.pump();
      expect(find.byType(DesktopExitFullscreenButton), findsOneWidget);
    });
  });
}
