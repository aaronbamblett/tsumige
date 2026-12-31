// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

bool _registered = false;

/// Adds the app, Moonlight, Fluent icons and Inter licences to the licence page.
Future<void> ensureSetupLicenses() async {
  if (_registered) {
    return;
  }
  _registered = true;
  registerFontLicenses();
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
