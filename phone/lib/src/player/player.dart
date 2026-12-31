// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../library/library_preferences.dart';
import '../link/link_error.dart';
import '../link/link_models.dart';
import '../link/link_providers.dart';

enum PlayEnd { left, quit, ended, failed }

class PlayResult {
  const PlayResult(this.end, [this.message]);

  final PlayEnd end;
  final String? message;
}

abstract class PlayerClient {
  Future<PlayResult> play(LinkGame game);

  Future<void> quit();
}

final playerClientProvider = Provider<PlayerClient>(
  (_) => throw UnimplementedError('playerClientProvider is not set.'),
);

final playBusyProvider = StateProvider<bool>((_) => false);

final onPhoneUnpairedProvider = Provider<void Function()? >((_) => null);

PlayerClient? _clientOf(WidgetRef ref) {
  try {
    return ref.read(playerClientProvider);
  } catch (_) {
    return null;
  }
}

PlayController? _controllerOf(WidgetRef ref) {
  try {
    return ref.read(playProvider);
  } catch (_) {
    return null;
  }
}

LinkLibrary? _libraryOf(WidgetRef ref) {
  try {
    return ref.read(libraryProvider).library;
  } catch (_) {
    return null;
  }
}

String _titleOf(LinkLibrary? library, String gameId) {
  final game = findGame(library, gameId);
  return game?.title ?? gameId;
}

Future<void> playGame(
  WidgetRef ref,
  BuildContext context,
  LinkGame game, {
  bool resume = false,
}) async {
  if (ref.read(playBusyProvider)) return;
  final library = _libraryOf(ref);
  final running = library?.running;
  if (!resume &&
      running != null &&
      running.onPhone &&
      running.gameId != game.id) {
    if (!context.mounted) return;
    await showSwitchDialog(context, ref, game, running.gameId);
    return;
  }
  final controller = _controllerOf(ref);
  final client = _clientOf(ref);
  if (controller == null || client == null) return;
  ref.read(playBusyProvider.notifier).state = true;
  PlayResult? result;
  var refresh = true;
  try {
    if (!resume) {
      try {
        await controller.choose(game.id);
      } on LinkAlreadyRunning catch (error) {
        if (error.onPhone && error.gameId != game.id) {
          refresh = false;
          if (context.mounted) {
            await showSwitchDialog(context, ref, game, error.gameId);
          }
        }
        return;
      } on LinkNotPlayable catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(error.message)),
          );
        }
        return;
      } on LinkNotPaired {
        refresh = false;
        ref.read(onPhoneUnpairedProvider)?.call();
        return;
      } on LinkError {
        return;
      }
    }
    try {
      result = await client.play(game);
    } catch (error) {
      result = PlayResult(PlayEnd.failed, '$error');
    }
  } finally {
    ref.read(playBusyProvider.notifier).state = false;
    if (refresh) await refreshLibrary(ref);
  }
  if (result.end == PlayEnd.failed && context.mounted) {
    await showConnectionError(context, ref, game, result.message, resume);
  }
}

Future<void> quitAndStart(
  WidgetRef ref,
  BuildContext context,
  LinkGame game,
) async {
  if (ref.read(playBusyProvider)) return;
  final client = _clientOf(ref);
  if (client == null) return;
  ref.read(playBusyProvider.notifier).state = true;
  try {
    await client.quit();
  } catch (error) {
    ref.read(playBusyProvider.notifier).state = false;
    await refreshLibrary(ref);
    if (context.mounted) {
      await showConnectionError(context, ref, game, '$error', false);
    }
    return;
  }
  ref.read(playBusyProvider.notifier).state = false;
  await refreshLibrary(ref);
  if (!context.mounted) return;
  await playGame(ref, context, game);
}

Future<void> quitGame(
  WidgetRef ref,
  BuildContext context,
) async {
  if (ref.read(playBusyProvider)) return;
  final client = _clientOf(ref);
  if (client == null) return;
  ref.read(playBusyProvider.notifier).state = true;
  try {
    await client.quit();
  } catch (error) {
    ref.read(playBusyProvider.notifier).state = false;
    await refreshLibrary(ref);
    if (context.mounted) {
      final library = _libraryOf(ref);
      final running = library?.running;
      final game = running == null
          ? null
          : findGame(library, running.gameId);
      if (game != null) {
        await showConnectionError(context, ref, game, '$error', true);
      }
    }
    return;
  } finally {
    ref.read(playBusyProvider.notifier).state = false;
  }
  await refreshLibrary(ref);
}

Future<void> showSwitchDialog(
  BuildContext context,
  WidgetRef ref,
  LinkGame game,
  String runningId,
) {
  final title = _titleOf(_libraryOf(ref), runningId);
  return showDialog<void>(
    context: context,
    builder: (context) => _PhoneDialog(
      title: 'Quit current game and start',
      body: '$title is still running. All unsaved data will be lost.',
      actions: [
        _PhoneDialogButton(
          label: 'Cancel',
          glass: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
        _PhoneDialogButton(
          label: 'Quit and start',
          onPressed: () {
            Navigator.of(context).pop();
            quitAndStart(ref, context, game);
          },
        ),
      ],
    ),
  );
}

Future<void> showConnectionError(
  BuildContext context,
  WidgetRef ref,
  LinkGame game,
  String? message,
  bool resume,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => _PhoneDialog(
      title: 'Connection Error',
      body: message ?? '',
      actions: [
        _PhoneDialogButton(
          label: 'Close',
          glass: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
        _PhoneDialogButton(
          label: 'Retry',
          brand: true,
          onPressed: () {
            Navigator.of(context).pop();
            playGame(ref, context, game, resume: resume);
          },
        ),
      ],
    ),
  );
}

Future<bool> showQuitDialog(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => _PhoneDialog(
      title: 'Quit game',
      body:
          'Are you sure you want to quit the running game? All unsaved data will be lost.',
      actions: [
        _PhoneDialogButton(
          label: 'Cancel',
          glass: true,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        _PhoneDialogButton(
          label: 'Quit game',
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

class _PhoneDialog extends StatelessWidget {
  const _PhoneDialog({
    required this.title,
    required this.body,
    required this.actions,
  });

  final String title;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      backgroundColor: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 356),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                body,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    Expanded(child: actions[i]),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhoneDialogButton extends StatelessWidget {
  const _PhoneDialogButton({
    required this.label,
    required this.onPressed,
    this.glass = false,
    this.brand = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool glass;
  final bool brand;

  @override
  Widget build(BuildContext context) {
    if (glass) {
      return BrandGlassButton(
        height: 46,
        onPressed: onPressed,
        label: Text(label),
      );
    }
    if (brand) {
      return BrandButton(
        height: 46,
        onPressed: onPressed,
        label: Text(label),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.error,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          child: SizedBox(
            height: 46,
            child: Center(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onError,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PlayButton extends StatelessWidget {
  const PlayButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon = FluentIcons.play_24_filled,
    this.small = false,
  });

  final VoidCallback? onPressed;
  final String label;
  final IconData icon;
  final bool small;

  @override
  Widget build(BuildContext context) {
    return BrandButton(
      height: small ? 46 : 52,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
      label: Text(label),
    );
  }
}

class RoundPlayButton extends StatelessWidget {
  const RoundPlayButton({super.key, required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brand = BrandColors.of(context);
    final disabled = onPressed == null;
    return SizedBox(
      width: 52,
      height: 52,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: disabled ? null : brand.gradient,
          color: disabled
              ? scheme.onSurface.withValues(alpha: 0.12)
              : null,
          boxShadow: disabled ? null : brandGlow(scheme),
        ),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Icon(
              FluentIcons.play_24_filled,
              size: 20,
              color: disabled
                  ? scheme.onSurface.withValues(alpha: 0.38)
                  : brand.onGradient,
              semanticLabel: 'Play',
            ),
          ),
        ),
      ),
    );
  }
}
