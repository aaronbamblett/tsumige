// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

// One theme for the app, the player colours and the tests.
ThemeData phoneTheme() => buildAppTheme(
  theme: kDefaultAppTheme,
  brightness: Brightness.dark,
  customSeed: const Color(0xFF7C7BFF),
);

// Dark text shared by the player and the library's red buttons.
const phoneOnDanger = Color(0xFF0A0A12);
