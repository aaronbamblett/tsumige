// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/launch/launch_modes.dart';
import '../../../../core/model.dart';
import '../../../../core/trash.dart';
import '../../../../utils/platform/platform_runtime.dart';
import '../../data/library_repository.dart';
import '../../domain/game_editor.dart';
import '../../domain/launch_actions.dart';
import '../../domain/running_games.dart';
import 'art_picker_dialog.dart';
import 'detail_tabs/related_tab.dart' show vndbUrlOpenerProvider;
import 'edit_details_dialog.dart';
import 'group_name_dialog.dart';

const String removeGameConfirmationBody =
    'Its playtime, play sessions and notes go with it. '
    'To keep them after uninstalling, leave it in the library.';

/// Whether [game] can be launched right now (matches the Play button's rules).
/// Not-installed games stay clickable so Steam can reinstall or the normal
/// launch error explains what is missing.
bool canLaunchGameNow(WidgetRef ref, Game game) {
  final phase = ref.watch(runningGamesProvider.select((m) => m[game.id]));
  if (phase != null) return false;
  final platform = ref.watch(hostPlatformProvider);
  final mode = effectiveLaunchMode(game, platform);
  if (launchModeUnavailableMessage(mode, platform) != null) return false;
  if (mode == LaunchMode.steam) {
    return game.launch.steamAppId != null;
  }
  final exe = game.launch.executable;
  if (exe == null || exe.isEmpty) return false;
  if (mode == LaunchMode.proton && ref.watch(umuRunPathProvider) == null) {
    return false;
  }
  return true;
}

Future<void> confirmAndRemoveGame(
  BuildContext context,
  WidgetRef ref,
  Game game,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Remove ${game.title}?'),
      content: const Text(removeGameConfirmationBody),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(dialogContext).colorScheme.error,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final dir = ref.read(dataDirProvider);
  final removed = await ref
      .read(gameEditorProvider)
      .remove(game.id, context: context);
  if (!removed) return;
  await moveToTrash(dir, game);
}

Future<void> renameGroupWithDialog(
  BuildContext context,
  WidgetRef ref,
  GameGroup group,
) async {
  final name = await showGroupNameDialog(
    context: context,
    eyebrow: 'Rename',
    title: 'Rename group',
    initialName: group.name,
    confirmLabel: 'Save',
    canConfirm: (text) => text.trim().isNotEmpty,
  );
  if (name == null || name == group.name || !context.mounted) return;
  await ref
      .read(gameEditorProvider)
      .renameGroup(group.id, name, context: context);
}

/// Shared menu items for both the detail pane's More menu and the library
/// tile right-click menu.
List<Widget> buildGameMenuItems({
  required BuildContext context,
  required WidgetRef ref,
  required Game game,
  GameGroup? group,
  bool includeTileActions = false,
}) {
  final scheme = Theme.of(context).colorScheme;
  final removeLabel = group != null
      ? 'Remove ${game.title} from library…'
      : 'Remove from library…';

  Widget statusItem(PlayStatus? value, String label) {
    final active = game.playStatus == value;
    return MenuItemButton(
      leadingIcon: SizedBox(
        width: 18,
        child: active
            ? const Icon(FluentIcons.checkmark_20_regular, size: 18)
            : null,
      ),
      onPressed: () => ref.read(gameEditorProvider).update(
        game.id,
        (g) => g.playStatus = value,
        context: context,
      ),
      child: Text(label),
    );
  }

  return [
    if (includeTileActions) ...[
      MenuItemButton(
        leadingIcon: const Icon(FluentIcons.play_20_regular, size: 18),
        onPressed: canLaunchGameNow(ref, game)
            ? () => ref.read(launchActionsProvider).launch(context, game)
            : null,
        child: const Text('Play'),
      ),
      const Divider(height: 8),
      MenuItemButton(
        leadingIcon: Icon(
          game.favourite
              ? FluentIcons.heart_20_filled
              : FluentIcons.heart_20_regular,
          size: 18,
        ),
        onPressed: () => ref.read(gameEditorProvider).update(
          game.id,
          (g) => g.favourite = !g.favourite,
          context: context,
        ),
        child: Text(
          game.favourite ? 'Remove from Favourites' : 'Add to Favourites',
        ),
      ),
    ],
    MenuItemButton(
      leadingIcon: const Icon(FluentIcons.edit_20_regular, size: 18),
      onPressed: () => showEditDetailsDialog(context, game),
      child: const Text('Edit…'),
    ),
    MenuItemButton(
      leadingIcon: const Icon(FluentIcons.image_20_regular, size: 18),
      onPressed: () => showArtPickerDialog(context, game),
      child: const Text('Change art…'),
    ),
    SubmenuButton(
      leadingIcon: const Icon(FluentIcons.flag_20_regular, size: 18),
      menuChildren: [
        for (final status in PlayStatus.values)
          statusItem(status, status.label),
        statusItem(null, 'None'),
      ],
      child: const Text('Set status'),
    ),
    if (game.vndbId != null)
      MenuItemButton(
        leadingIcon: const Icon(FluentIcons.open_20_regular, size: 18),
        onPressed: () {
          final vndbId = game.vndbId;
          if (vndbId != null) {
            ref.read(vndbUrlOpenerProvider)(
              Uri.parse('https://vndb.org/$vndbId'),
            );
          }
        },
        child: const Text('Open on VNDB'),
      ),
    if (group != null)
      MenuItemButton(
        leadingIcon: const Icon(FluentIcons.rename_20_regular, size: 18),
        onPressed: () => renameGroupWithDialog(context, ref, group),
        child: const Text('Rename group…'),
      ),
    if (group != null)
      MenuItemButton(
        leadingIcon: const Icon(
          FluentIcons.split_vertical_20_regular,
          size: 18,
        ),
        onPressed: () =>
            ref.read(gameEditorProvider).splitGroup(group.id, context: context),
        child: const Text('Ungroup'),
      ),
    MenuItemButton(
      leadingIcon: Icon(
        game.isAdult
            ? FluentIcons.eye_20_regular
            : FluentIcons.eye_off_20_regular,
        size: 18,
      ),
      onPressed: () => ref.read(gameEditorProvider).update(
        game.id,
        (g) => g.adultOverride = !g.isAdult,
        context: context,
      ),
      child: Text(game.isAdult ? 'Mark as not adult' : 'Mark as adult'),
    ),
    if (game.adultOverride != null)
      MenuItemButton(
        leadingIcon: const Icon(FluentIcons.arrow_undo_20_regular, size: 18),
        onPressed: () => ref.read(gameEditorProvider).update(
          game.id,
          (g) => g.adultOverride = null,
          context: context,
        ),
        child: const Text("Use VNDB's adult flag"),
      ),
    MenuItemButton(
      leadingIcon: Icon(
        FluentIcons.delete_20_regular,
        size: 18,
        color: scheme.error,
      ),
      onPressed: () => confirmAndRemoveGame(context, ref, game),
      child: Text(removeLabel, style: TextStyle(color: scheme.error)),
    ),
  ];
}
