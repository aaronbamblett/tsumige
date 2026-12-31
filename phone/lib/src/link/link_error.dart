// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

sealed class LinkError implements Exception {
  const LinkError();

  const factory LinkError.offline() = LinkOffline;
  const factory LinkError.notPaired() = LinkNotPaired;
  const factory LinkError.codeExpired() = LinkCodeExpired;
  const factory LinkError.alreadyRunning(String gameId, bool onPhone) =
      LinkAlreadyRunning;
  const factory LinkError.notPlayable(String message) = LinkNotPlayable;
  const factory LinkError.failed() = LinkFailed;
}

class LinkOffline extends LinkError {
  const LinkOffline();

  @override
  String toString() => 'LinkError: the PC cannot be reached.';
}

class LinkNotPaired extends LinkError {
  const LinkNotPaired();

  @override
  String toString() => 'LinkError: the phone is not paired with the PC.';
}

class LinkCodeExpired extends LinkError {
  const LinkCodeExpired();

  @override
  String toString() => 'LinkError: the pairing code is wrong or expired.';
}

class LinkAlreadyRunning extends LinkError {
  const LinkAlreadyRunning(this.gameId, this.onPhone);

  final String gameId;
  final bool onPhone;

  @override
  String toString() =>
      'LinkError: a game is already running (onPhone: $onPhone).';
}

class LinkNotPlayable extends LinkError {
  const LinkNotPlayable(this.message);

  final String message;

  @override
  String toString() => 'LinkError: the game cannot be played: $message';
}

class LinkFailed extends LinkError {
  const LinkFailed();

  @override
  String toString() => 'LinkError: the request failed.';
}
