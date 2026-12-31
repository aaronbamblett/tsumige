// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

/// Intentionally a pass-through. Loading the bundled fonts here would
/// initialize the widgets binding for every test file, and with the
/// binding present all plain `test()` HTTP requests return status 400,
/// which breaks the link tests that talk to a real local server.
/// Widget tests that need real text load the fonts themselves;
/// see `setup/shots_test.dart`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await testMain();
}
