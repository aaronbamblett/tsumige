// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'link_cache.dart';
import 'link_error.dart';
import 'link_models.dart';
import 'link_service.dart';
import 'paired_pc.dart';

class LinkEnvironment {
  LinkEnvironment({
    required this.filesDir,
    required this.cacheDir,
    required this.deviceName,
    required this.certificatePem,
    required this.discover,
    this.allowLoopback = false,
  });

  final Directory filesDir;
  final Directory cacheDir;
  final String deviceName;
  final String certificatePem;
  final DiscoverPcs discover;
  final bool allowLoopback;
}

Future<LinkEnvironment> loadDefaultLinkEnvironment({
  required String deviceName,
  required String certificatePem,
  required DiscoverPcs discover,
}) async => LinkEnvironment(
  filesDir: await getApplicationDocumentsDirectory(),
  cacheDir: await getTemporaryDirectory(),
  deviceName: deviceName,
  certificatePem: certificatePem,
  discover: discover,
);

final linkEnvironmentProvider = Provider<LinkEnvironment>(
  (_) => throw UnimplementedError('linkEnvironmentProvider is not set.'),
);

final linkServiceProvider = Provider<LinkService>((ref) {
  final env = ref.watch(linkEnvironmentProvider);
  final service = LinkService(
    store: PairedPcStore(env.filesDir),
    cache: LinkCache(env.cacheDir),
    discover: env.discover,
    allowLoopback: env.allowLoopback,
  );
  ref.onDispose(service.dispose);
  return service;
});

final pairedPcProvider = NotifierProvider<PairedPcNotifier, PairedPc?>(
  PairedPcNotifier.new,
);

class PairedPcNotifier extends Notifier<PairedPc?> {
  @override
  PairedPc? build() => ref.watch(linkServiceProvider).store.loadSync();

  Future<void> pairWithText(String text, String name, String certificatePem) async {
    state = await ref
        .read(linkServiceProvider)
        .pairWithText(text, name, certificatePem);
  }

  Future<void> pairWithCode(String code, String name, String certificatePem) async {
    state = await ref
        .read(linkServiceProvider)
        .pairWithCode(code, name, certificatePem);
  }

  Future<void> forget() async {
    await ref.read(linkServiceProvider).forget();
    state = null;
  }
}

class LibraryState {
  const LibraryState({
    this.library,
    this.online,
    this.refreshing = false,
    this.notPaired = false,
  });

  final LinkLibrary? library;
  final bool? online;
  final bool refreshing;

  /// 401 keeps the stored pairing; only forget or a new pairing clears it.
  final bool notPaired;
}

final libraryProvider = NotifierProvider<LibraryNotifier, LibraryState>(
  LibraryNotifier.new,
);

class LibraryNotifier extends Notifier<LibraryState> {
  @override
  LibraryState build() {
    final paired = ref.watch(pairedPcProvider);
    final service = ref.watch(linkServiceProvider);
    if (paired == null) {
      return const LibraryState();
    }
    final cached = service.cache.loadSync();
    Future(refresh);
    return LibraryState(library: cached?.library, refreshing: true);
  }

  Future<void> refresh() async {
    final service = ref.read(linkServiceProvider);
    if (service.store.loadSync() == null) {
      state = const LibraryState();
      return;
    }
    state = LibraryState(
      library: state.library,
      online: state.online,
      refreshing: true,
      notPaired: state.notPaired,
    );
    try {
      final result = await service.refreshLibrary();
      state = LibraryState(library: result.library, online: true);
    } on LinkNotPaired {
      state = LibraryState(
        library: state.library,
        online: state.online,
        notPaired: true,
      );
    } on LinkError {
      state = LibraryState(
        library: state.library,
        online: false,
        notPaired: state.notPaired,
      );
    }
  }
}

class ArtRequest {
  const ArtRequest(this.gameId, this.kind, this.version);

  final String gameId;
  final ArtKind kind;
  final String version;

  @override
  bool operator ==(Object other) =>
      other is ArtRequest &&
      other.gameId == gameId &&
      other.kind == kind &&
      other.version == version;

  @override
  int get hashCode => Object.hash(gameId, kind, version);
}

final artProvider = FutureProvider.family<File?, ArtRequest>((
  ref,
  request,
) async {
  final service = ref.watch(linkServiceProvider);
  if (service.store.loadSync() == null) {
    return null;
  }
  return service.artFile(request.gameId, request.kind, request.version);
});

final playProvider = Provider<PlayController>(
  (ref) => PlayController(ref.watch(linkServiceProvider)),
);

class PlayController {
  PlayController(this._service);

  final LinkService _service;

  Future<void> choose(String gameId) => _service.choose(gameId);

  Future<void> quit(String gameId) => _service.quit(gameId);

  Future<LinkRunning?> status() => _service.status();
}
