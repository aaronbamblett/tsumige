// Copyright (c) 2026 Contributors to the Suwayomi project
// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/foundation.dart';

const bool isSelfUpdateBuild = bool.fromEnvironment(
  'TSUMIGE_SELF_UPDATE',
  defaultValue: false,
);

bool isFlatpakEnvironment([Map<String, String>? environment]) {
  if (kIsWeb) return false;
  final env = environment ?? Platform.environment;
  return (env['FLATPAK_ID'] ?? '').isNotEmpty;
}
