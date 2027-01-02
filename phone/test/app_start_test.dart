// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumige_phone/main.dart';
import 'package:tsumige_phone/src/link/link_providers.dart';

void main() {
  testWidgets('the whole app starts at the first setup page', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('app-start'),
    ))!;
    const channel = MethodChannel('tsumige/player');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'identity') {
            return {'certificatePem': '', 'deviceName': ''};
          }
          if (call.method == 'discover') {
            return <String>[];
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding
          .instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await tester.pumpWidget(
      await buildPhoneApp(
        channel: channel,
        environment: LinkEnvironment(
          filesDir: root,
          cacheDir: root,
          deviceName: 'Test Phone',
          certificatePem: 'test',
          discover: () async => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Scan QR code'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
