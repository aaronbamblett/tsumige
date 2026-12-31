// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool _registered = false;

/// Lists the phone app's own licences on Flutter's licence page: the GPL
/// text of the app itself (phone/LICENSE) under its own name and under
/// Moonlight's — Moonlight's LICENSE.txt is byte-identical — plus the
/// MIT text of the Fluent icons. Safe to call more than once.
Future<void> ensureSetupLicenses() async {
  if (_registered) {
    return;
  }
  _registered = true;
  final gpl = await rootBundle.loadString('LICENSE');
  final fluentMit = await rootBundle.loadString(
    'assets/licenses/fluent_icons_mit.txt',
  );
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const ['Tsumige for Android'], gpl);
  });
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const ['Moonlight'], gpl);
  });
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      const ['Fluent UI System Icons'],
      fluentMit,
    );
  });
}
