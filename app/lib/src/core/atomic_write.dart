// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

var _tmpSeq = 0;

/// Unique sibling temp path for an atomic replace of [path].
String uniqueTmpPath(String path) => '$path.$pid.${++_tmpSeq}.tmp';

/// Writes [content] to a unique temp file next to [target], runs [prepare]
/// on it (for example chmod), then renames it over [target].
Future<void> writeFileAtomically(
  File target,
  String content, {
  Future<void> Function(File tmp)? prepare,
}) async {
  final tmp = File(uniqueTmpPath(target.path));
  try {
    await tmp.writeAsString(content, flush: true);
    await prepare?.call(tmp);
    await tmp.rename(target.path);
  } catch (_) {
    try {
      await tmp.delete();
    } catch (_) {}
    rethrow;
  }
}
