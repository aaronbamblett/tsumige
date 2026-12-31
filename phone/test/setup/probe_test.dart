// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

void main() {
  testWidgets(
    'richtext probe',
    skip: true, // Scratch diagnosis for the setup shots; do not run.
    (tester) async {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final theme = buildAppTheme(
      theme: kDefaultAppTheme,
      brightness: Brightness.dark,
      customSeed: const Color(0xFF7C7BFF),
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('probe'),
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: ListView(
              children: [
                const Text(
                  'A plain Text widget line',
                  style: TextStyle(fontSize: 15.5),
                ),
                RichText(
                  text: const TextSpan(
                    style: TextStyle(fontSize: 15.5),
                    text: 'A bare RichText span line',
                  ),
                ),
                RichText(
                  text: const TextSpan(
                    style: TextStyle(fontSize: 15.5),
                    children: [
                      TextSpan(text: 'Go to '),
                      TextSpan(
                        text: 'Settings',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextSpan(text: ' > '),
                      TextSpan(
                        text: 'Remote Play',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextSpan(text: ' and turn it on'),
                    ],
                  ),
                ),
                const Text.rich(
                  TextSpan(
                    style: TextStyle(fontSize: 15.5),
                    children: [
                      TextSpan(text: 'Go to '),
                      TextSpan(
                        text: 'Settings',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final boundary =
          find.byKey(const ValueKey('probe')).evaluate().single.renderObject
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('/var/tmp/probe.png').writeAsBytes(
        bytes!.buffer.asUint8List(),
      );
    });
  });
}
