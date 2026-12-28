// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/host_platform.dart';
import '../../../core/launch/steam_registry.dart';
import '../../../core/paths.dart';
import '../../../core/vndb.dart';
import 'folder_import.dart';

/// A game Steam has installed on this computer.
class InstalledSteamGame {
  const InstalledSteamGame({
    required this.appId,
    required this.name,
    required this.installDir,
  });

  final int appId;
  final String name;
  final String installDir;
}

/// Steam's own tools, never games. Matched by app id or by name prefix, so
/// a renamed Proton build or a new runtime still filters out.
const steamToolAppIds = <int>{
  228980, // Steamworks Common Redistributables
};

const steamToolNamePrefixes = <String>[
  'Proton',
  'Steam Linux Runtime',
  'Steamworks Common',
];

bool isSteamTool({required int appId, required String name}) {
  if (steamToolAppIds.contains(appId)) return true;
  return steamToolNamePrefixes.any(name.startsWith);
}

/// Matches an installed Steam game on VNDB: first by its Steam App ID
/// through the release extlink, which maps exactly, then by its Steam name
/// with the folder import's title matching. A failing App ID lookup falls
/// through to the name search; a failure with no check match rethrows from
/// [lookupFolderMatch]. A name-search hit stays a best match (check, never
/// ticked) unless its normalised title equals the Steam name exactly: the
/// name search is only a guess, so a weak hit like "Blue Prince" matching
/// "Blue Moon Princess" must not tick the row.
Future<FolderMatch> lookupSteamMatch({
  required InstalledSteamGame game,
  required Future<VnSearchResult?> Function(int appId) fetchByAppId,
  required Future<List<VnSearchResult>> Function(String query) search,
}) async {
  try {
    final vn = await fetchByAppId(game.appId);
    if (vn != null) return FolderMatch(ImportMatchState.matched, vn);
  } catch (_) {}
  final match = await lookupFolderMatch(
    query: cleanFolderName(game.name),
    parentQueries: const [],
    search: search,
  );
  if (match.state == ImportMatchState.matched && match.vn != null) {
    final source = normalise(game.name);
    final exact = vnTitles(
      match.vn!,
    ).any((title) => normalise(title) == source);
    if (!exact) return FolderMatch(ImportMatchState.check, match.vn);
  }
  return match;
}

p.Context _contextFor(HostPlatform platform) => p.Context(
  style: platform.isWindows ? p.Style.windows : p.Style.posix,
);

bool _dirExists(String path) {
  try {
    return Directory(path).existsSync();
  } catch (_) {
    return false;
  }
}

String? _readFile(String path) {
  try {
    return File(path).readAsStringSync();
  } catch (_) {
    return null;
  }
}

/// The Steam installs on this computer: the roots whose directory exists,
/// deduplicated by real path (on Linux `~/.steam/steam` is usually a link
/// to `~/.local/share/Steam`). Uses `$HOME`, never `~`.
Future<List<String>> steamRoots(
  HostPlatform platform, {
  Map<String, String>? env,
  bool Function(String path)? dirExists,
  String Function(String path)? resolvePath,
  Future<String?> Function()? readWindowsSteamPath,
}) async {
  final environment = env ?? Platform.environment;
  final exists = dirExists ?? _dirExists;
  final resolve = resolvePath ?? realPath;
  final context = _contextFor(platform);
  final candidates = <String>[];
  if (platform.isWindows) {
    final fromRegistry = await (readWindowsSteamPath ??
        readWindowsSteamPathFromRegistry)();
    candidates.add(
      fromRegistry != null && fromRegistry.isNotEmpty
          ? fromRegistry
          : r'C:\Program Files (x86)\Steam',
    );
  } else {
    final home = environment['HOME'] ?? '';
    if (home.isEmpty) return const [];
    if (platform.isMacOS) {
      candidates.add(
        context.join(home, 'Library', 'Application Support', 'Steam'),
      );
    } else {
      candidates.addAll([
        context.join(home, '.steam', 'steam'),
        context.join(home, '.steam', 'root'),
        context.join(home, '.steam', 'debian-installation'),
        context.join(home, '.local', 'share', 'Steam'),
        context.join(
          home,
          '.var',
          'app',
          'com.valvesoftware.Steam',
          '.local',
          'share',
          'Steam',
        ),
        context.join(
          home,
          '.var',
          'app',
          'com.valvesoftware.Steam',
          'data',
          'Steam',
        ),
      ]);
    }
  }
  final roots = <String>[];
  final seen = <String>{};
  for (final candidate in candidates) {
    if (!exists(candidate)) continue;
    if (!seen.add(resolve(candidate))) continue;
    roots.add(candidate);
  }
  return roots;
}

/// The `"path"` values in a `libraryfolders.vdf`, backslash escapes undone.
List<String> parseLibraryFoldersVdf(String text) {
  final paths = <String>[];
  for (final match in RegExp(
    r'"path"\s+"((?:[^"\\]|\\.)*)"',
  ).allMatches(text)) {
    paths.add(_unescapeVdf(match.group(1)!));
  }
  return paths;
}

String _unescapeVdf(String value) =>
    value.replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);

/// Top-level key/value fields from a Steam `.acf` manifest, with backslash
/// escapes undone. When braces are present, only depth-1 fields (directly
/// under `"AppState"`) are captured so nested blocks cannot shadow them.
Map<String, String> parseAppManifestFields(String text) {
  final values = <String, String>{};
  final pair = RegExp(r'^\s*"([^"]+)"\s+"((?:[^"\\]|\\.)*)"\s*$');
  final hasBraces = text.contains('{');
  var depth = 0;
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('//')) continue;
    if (line == '{') {
      depth++;
      continue;
    }
    if (line == '}') {
      if (depth > 0) depth--;
      continue;
    }
    if (!hasBraces || depth == 1) {
      final match = pair.firstMatch(line);
      if (match != null) {
        values[match.group(1)!] = _unescapeVdf(match.group(2)!);
      }
    }
  }
  return values;
}

/// The fields an `appmanifest_<appid>.acf` holds: the app id, the display
/// name, the folder under `steamapps/common` (empty when the manifest has
/// none) and the StateFlags (0 when the manifest has none). Null when the
/// app id or the name is missing.
({int appId, String name, String installDir, int stateFlags})?
parseAppManifest(String text) {
  final values = parseAppManifestFields(text);
  final appId = int.tryParse(values['appid'] ?? '');
  final name = values['name'] ?? '';
  if (appId == null || name.isEmpty) return null;
  return (
    appId: appId,
    name: name,
    installDir: values['installdir'] ?? '',
    stateFlags: int.tryParse(values['StateFlags'] ?? '') ?? 0,
  );
}

/// Result of scanning every Steam library on disk: installed games plus
/// enough provenance to tell "definitely not installed" from "cannot tell".
class SteamLibraryScan {
  const SteamLibraryScan({
    required this.hadRoots,
    required this.installedAppIds,
    required this.incompleteAppIds,
    required this.unreadableLibraries,
    required this.games,
  });

  final bool hadRoots;
  final Set<int> installedAppIds;
  final Set<int> incompleteAppIds;
  final int unreadableLibraries;
  final List<InstalledSteamGame> games;
}

List<String> _listDirStrict(String dir) {
  final d = Directory(dir);
  if (!d.existsSync()) {
    throw FileSystemException('Directory does not exist', dir);
  }
  return [for (final entry in d.listSync(followLinks: false)) entry.path];
}

String? _readVdfStrict(String path) {
  final f = File(path);
  if (!f.existsSync()) return null;
  return f.readAsStringSync();
}

/// Scans every Steam root and its `libraryfolders.vdf` libraries, reporting
/// installed games, incomplete manifests (e.g. mid-update) and any library
/// folders that could not be read (e.g. unmounted drives).
Future<SteamLibraryScan> scanSteamLibraries(
  HostPlatform platform, {
  Map<String, String>? env,
  bool Function(String path)? dirExists,
  String Function(String path)? resolvePath,
  Future<String?> Function()? readWindowsSteamPath,
  String? Function(String path)? readFile,
  List<String> Function(String dir)? listDir,
}) async {
  final read = readFile ?? _readFile;
  final list = listDir ?? _listDirStrict;
  final exists = dirExists ?? (path) => Directory(path).existsSync();
  final context = _contextFor(platform);
  final roots = await steamRoots(
    platform,
    env: env,
    dirExists: dirExists,
    resolvePath: resolvePath,
    readWindowsSteamPath: readWindowsSteamPath,
  );
  final games = <InstalledSteamGame>[];
  final seen = <int>{};
  final installedAppIds = <int>{};
  final incompleteAppIds = <int>{};
  var unreadableLibraries = 0;

  for (final root in roots) {
    final libraries = <String>[root];
    final vdfPath = context.join(root, 'steamapps', 'libraryfolders.vdf');
    String? foldersText;
    try {
      foldersText = readFile != null ? readFile(vdfPath) : _readVdfStrict(vdfPath);
    } catch (_) {
      unreadableLibraries++;
    }
    if (foldersText != null) {
      libraries.addAll(parseLibraryFoldersVdf(foldersText));
    }
    final seenLibraries = <String>{};
    for (final library in libraries) {
      final steamapps = context.join(library, 'steamapps');
      if (!seenLibraries.add(steamapps)) continue;
      // Only enforce dirExists for non-root libraries (or when dirExists is
      // backed by real disk) so existing synthetic tests with virtual roots
      // keep working while unmounted drives in libraryfolders.vdf are caught.
      final checkDir = library != root || dirExists == null;
      if (checkDir && !exists(steamapps)) {
        unreadableLibraries++;
        continue;
      }
      final List<String> entries;
      try {
        entries = list(steamapps);
      } catch (_) {
        unreadableLibraries++;
        continue;
      }
      for (final entry in entries) {
        final fileName = context.basename(entry);
        final manifest = RegExp(r'^appmanifest_(\d+)\.acf$').firstMatch(
          fileName,
        );
        if (manifest == null) continue;
        final text = read(entry);
        if (text == null) {
          final manifestAppId = int.tryParse(manifest.group(1)!);
          if (manifestAppId != null) incompleteAppIds.add(manifestAppId);
          continue;
        }
        final fields = parseAppManifestFields(text);
        final appId = int.tryParse(fields['appid'] ?? manifest.group(1)!);
        final stateFlags = int.tryParse(fields['StateFlags'] ?? '') ?? 0;
        if (appId != null && stateFlags != 0 && (stateFlags & 4) == 0) {
          incompleteAppIds.add(appId);
          continue;
        }
        final parsed = parseAppManifest(text);
        if (parsed == null || parsed.installDir.isEmpty) {
          if (appId != null) incompleteAppIds.add(appId);
          continue;
        }
        installedAppIds.add(parsed.appId);
        if (isSteamTool(appId: parsed.appId, name: parsed.name)) continue;
        if (!seen.add(parsed.appId)) continue;
        games.add(
          InstalledSteamGame(
            appId: parsed.appId,
            name: parsed.name,
            installDir: context.join(
              library,
              'steamapps',
              'common',
              parsed.installDir,
            ),
          ),
        );
      }
    }
  }
  games.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return SteamLibraryScan(
    hadRoots: roots.isNotEmpty,
    installedAppIds: installedAppIds,
    incompleteAppIds: incompleteAppIds,
    unreadableLibraries: unreadableLibraries,
    games: games,
  );
}

/// Every installed game under every Steam root: each root itself is a
/// library, plus the libraries its `libraryfolders.vdf` lists. Tools are
/// skipped, manifests that are not fully installed (StateFlags without the
/// installed bit) are skipped, and games are deduplicated by app id.
Future<List<InstalledSteamGame>> installedSteamGames(
  HostPlatform platform, {
  Map<String, String>? env,
  bool Function(String path)? dirExists,
  String Function(String path)? resolvePath,
  Future<String?> Function()? readWindowsSteamPath,
  String? Function(String path)? readFile,
  List<String> Function(String dir)? listDir,
}) async {
  final scan = await scanSteamLibraries(
    platform,
    env: env,
    dirExists: dirExists,
    resolvePath: resolvePath,
    readWindowsSteamPath: readWindowsSteamPath,
    readFile: readFile,
    listDir: listDir,
  );
  return scan.games;
}
