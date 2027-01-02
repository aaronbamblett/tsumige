// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// Shared look for Tsumige's desktop and phone apps: colours, theme,
/// buttons, fonts, logo artwork and display formatting. Both apps use this
/// package so they can't drift apart.
library;

export 'src/constants/app_sizes.dart';
export 'src/constants/app_theme.dart';
export 'src/utils/font_licenses.dart';
export 'src/utils/format.dart';
export 'src/utils/pairing_code.dart';
export 'src/utils/theme/app_color_scheme.dart';
export 'src/utils/theme/app_theme_builder.dart';
export 'src/utils/theme/brand.dart';
export 'src/utils/theme/oklch_contrast.dart';
export 'src/utils/theme/theme_tokens.dart';
export 'src/widgets/hover_tap_target.dart';
export 'src/widgets/mini_circular_progress_indicator.dart';
