// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumige_phone/main.dart';

void main() {
  testWidgets('app starts and shows the placeholder screen', (tester) async {
    await tester.pumpWidget(const TsumigePhoneApp());
    await tester.pumpAndSettle();

    expect(find.text('Tsumige'), findsOneWidget);
  });
}
