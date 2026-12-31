// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import '../link/link_models.dart';

String? playBlockedReason(LinkGame game, LinkRunning? running) {
  if (running != null && !running.onPhone && running.gameId == game.id) {
    return '${game.title} is already running on this PC';
  }
  return game.refusal ?? (game.installed ? null : 'Not installed');
}
