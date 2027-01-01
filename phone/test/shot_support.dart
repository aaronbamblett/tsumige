// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Shared picture support: TSUMIGE_SHOTS=<folder> turns the shots on,
// game art comes from <folder>/art and the pictures go to <folder>/built.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String? get shotsFolder {
  final value = Platform.environment['TSUMIGE_SHOTS'];
  return value == null || value.isEmpty ? null : value;
}

bool get shotsEnabled => shotsFolder != null;

Directory get shotsArtDir => Directory('${shotsFolder!}/art');

Directory get shotsBuiltDir => Directory('${shotsFolder!}/built');

Future<void> loadShotFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manifest = await rootBundle.loadStructuredData<List<dynamic>>(
    'FontManifest.json',
    (json) async => jsonDecode(json) as List<dynamic>,
  );
  for (final entry in manifest) {
    final family = entry as Map<String, dynamic>;
    final loader = FontLoader(family['family'] as String);
    for (final font in family['fonts'] as List<dynamic>) {
      loader.addFont(rootBundle.load((font as Map)['asset'] as String));
    }
    await loader.load();
  }
}

Future<void> captureShot(
  WidgetTester tester,
  String name, {
  double pixelRatio = 2,
  bool settle = true,
}) async {
  if (settle) {
    await tester.pumpAndSettle();
  }
  await tester.runAsync(() async {
    final boundary =
        find.byKey(const ValueKey('shot')).evaluate().single.renderObject
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = shotsBuiltDir;
    await dir.create(recursive: true);
    await File('${dir.path}/$name.png').writeAsBytes(
      bytes!.buffer.asUint8List(),
    );
  });
}
