// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../setup/setup_routes.dart';
import 'game_page.dart';
import 'group_page.dart';
import 'library_screen.dart';

String? _safeRedirect(BuildContext context, GoRouterState state) {
  try {
    return setupRedirect(context, state);
  } catch (_) {
    return null;
  }
}

GoRouter buildPhoneRouter({Listenable? refresh}) => GoRouter(
  redirect: _safeRedirect,
  refreshListenable: refresh,
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) => const LibraryScreen(),
    ),
    GoRoute(
      path: '/game/:id',
      builder: (context, state) =>
          GamePage(gameId: state.pathParameters['id']!),
    ),
    GoRoute(
      path: '/group/:id',
      builder: (context, state) =>
          GroupPage(groupId: state.pathParameters['id']!),
    ),
    ...setupRoutes(),
  ],
);
