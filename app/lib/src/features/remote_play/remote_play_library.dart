// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/covers.dart';
import '../../core/launch/launch_command.dart' show phonePlayRefusal;
import '../../core/model.dart';
import '../../core/paths.dart';
import '../../core/phone_host.dart';
import '../../core/phone_link.dart';
import '../../utils/platform/platform_runtime.dart';
import '../library/data/library_repository.dart';
import '../library/domain/installed_state.dart';
import '../library/domain/launch_actions.dart';
import '../library/domain/running_games.dart';

final phoneHostRawProvider = Provider<PhoneHost>((ref) {
  ref.keepAlive();
  return PhoneHost(
    dir: ref.watch(dataDirProvider),
    platform: ref.watch(hostPlatformProvider),
  );
});

final appPhoneLibraryProvider = Provider<PhoneLinkLibrary>(
  (ref) => _AppPhoneLibrary(ref),
);

final appPhonePhonesProvider = Provider<PhoneLinkPhones>(
  (ref) => _AppPhonePhones(ref.watch(phoneHostRawProvider)),
);

final remotePlayPhoneGameIdProvider = Provider<String?>(
  (ref) => ref.watch(launchActionsProvider).phoneGameId,
);

final remotePlayPhoneCloserProvider = Provider<Future<bool> Function()>(
  (ref) => ref.watch(launchActionsProvider).closePhoneGame,
);

Future<File?> remotePlayArt(
  DataDir dir,
  Game game, {
  required bool background,
  required int width,
}) async {
  if (background) {
    final name = game.background;
    if (!isSafeArtFilename(name)) return null;
    final file = File(p.join(dir.coversBackground.path, name!));
    return file.existsSync() ? file : null;
  }
  if (!isSafeArtFilename(game.cover)) return null;
  for (final candidate in thumbWidths) {
    if (candidate < width) continue;
    final file = File(thumbPath(dir, game.id, candidate));
    if (file.existsSync()) return file;
  }
  return null;
}

class _AppPhoneLibrary implements PhoneLinkLibrary {
  _AppPhoneLibrary(this._ref);

  final Ref _ref;

  @override
  Future<PhoneLibraryData> read() async {
    final loaded = await _ref.read(libraryProvider.future);
    final states = _ref.read(installedStatesProvider);
    final phoneGameId = _ref.read(remotePlayPhoneGameIdProvider);
    final running = _ref.read(runningGamesProvider);
    final String? runningId;
    final bool onPhone;
    if (phoneGameId != null) {
      runningId = phoneGameId;
      onPhone = true;
    } else if (running.isNotEmpty) {
      runningId = running.keys.first;
      onPhone = false;
    } else {
      runningId = null;
      onPhone = false;
    }
    return PhoneLibraryData(
      games: loaded.library.games,
      groups: loaded.library.groups,
      installed: {
        for (final game in loaded.library.games)
          game.id: states[game.id] != InstalledState.notInstalled,
      },
      runningId: runningId,
      runningOnPhone: onPhone,
    );
  }

  @override
  Future<File?> art(
    Game game, {
    required bool background,
    required int width,
  }) => remotePlayArt(
    _ref.read(dataDirProvider),
    game,
    background: background,
    width: width,
  );

  @override
  String? refusal(Game game) =>
      phonePlayRefusal(game, _ref.read(hostPlatformProvider));

  @override
  Future<void> choose(String gameId) =>
      _ref.read(phoneSelectionProvider).write(gameId);

  @override
  Future<bool> quit(String gameId) async {
    if (_ref.read(remotePlayPhoneGameIdProvider) != gameId) return false;
    return _ref.read(remotePlayPhoneCloserProvider)();
  }
}

class _AppPhonePhones implements PhoneLinkPhones {
  _AppPhonePhones(this._host);

  final PhoneHost _host;

  @override
  Future<PhoneDevice> add(String name, String certificatePem) =>
      _host.addPhone(name, certificatePem);

  @override
  Future<void> remove(String id) => _host.removePhone(id);
}
