// Copyright (c) 2026 Contributors to the Suwayomi project
// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../utils/extensions/l10n.dart';

/// Human-readable theme names. Stays in the desktop app because the first
/// four labels come from the app's translations.
extension AppThemeLabel on AppTheme {
  String label(BuildContext context) => switch (this) {
        AppTheme.indigoNight => context.l10n.appThemeIndigoNight,
        AppTheme.carbon => context.l10n.appThemeCarbon,
        AppTheme.plum => context.l10n.appThemePlum,
        AppTheme.custom => context.l10n.appThemeCustom,
        AppTheme.regression => 'Regression',
        AppTheme.ember => 'Ember',
        AppTheme.synthwave => 'Synthwave',
        AppTheme.terminal => 'Terminal',
        AppTheme.catppuccin => 'Catppuccin Mocha',
        AppTheme.nord => 'Nord',
        AppTheme.gruvbox => 'Gruvbox',
        AppTheme.dracula => 'Dracula',
        AppTheme.mono => 'Monochrome',
        AppTheme.royal => 'Royal',
      };
}
