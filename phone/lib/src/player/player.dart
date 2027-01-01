// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumige_shared/tsumige_shared.dart';

import '../library/library_preferences.dart';
import '../link/link_error.dart';
import '../phone_theme.dart';
import '../link/link_models.dart';
import '../link/link_providers.dart';

enum PlayEnd { left, quit, ended, failed, away }

class PlayResult {
  const PlayResult(this.end, [this.message]);

  final PlayEnd end;
  final String? message;
}

abstract class PlayerClient {
  Future<PlayResult> play(LinkGame game);
}

final playerClientProvider = Provider<PlayerClient>(
  (_) => throw UnimplementedError('playerClientProvider is not set.'),
);

final playBusyProvider = StateProvider<bool>((_) => false);

const offlineTitle = 'Computer is offline';

const offlineBody =
    'Open Tsumige on your computer, and check that your phone is on the same network.';

String offlineMessage() => '$offlineTitle\n$offlineBody';

Future<void> playGame(
  WidgetRef ref,
  BuildContext context,
  LinkGame game, {
  String? quitId,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(playBusyProvider)) return;
  final running = container.read(libraryProvider).library?.running;
  if (running != null &&
      running.onPhone &&
      running.gameId != game.id &&
      running.gameId != quitId) {
    if (!context.mounted) return;
    await showSwitchDialog(context, ref, game, running.gameId);
    return;
  }
  final controller = container.read(playProvider);
  final client = container.read(playerClientProvider);
  container.read(playBusyProvider.notifier).state = true;
  PlayResult? result;
  try {
    try {
      await controller.choose(game.id);
    } on LinkAlreadyRunning catch (error) {
      if (error.onPhone && error.gameId != game.id) {
        container.read(playBusyProvider.notifier).state = false;
        if (context.mounted) {
          await showSwitchDialog(context, ref, game, error.gameId);
        }
      } else if (!error.onPhone && context.mounted) {
        final title =
            findGame(container.read(libraryProvider).library, error.gameId)
                ?.title ??
            game.title;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$title is already running on this PC')),
        );
      }
      return;
    } on LinkNotPlayable catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
      return;
    } on LinkOffline {
      if (context.mounted) {
        unawaited(showConnectionError(context, ref, game, offlineMessage()));
      }
      return;
    } on LinkFailed catch (error) {
      if (context.mounted) {
        unawaited(showConnectionError(context, ref, game, '$error'));
      }
      return;
    } on LinkNotPaired {
      return;
    } on LinkError {
      return;
    }
    if (!context.mounted) return;
    try {
      result = await client.play(game);
    } catch (error) {
      result = PlayResult(PlayEnd.failed, '$error');
    }
  } finally {
    container.read(playBusyProvider.notifier).state = false;
    unawaited(refreshLibraryIn(container));
  }
  if (result.end == PlayEnd.failed && context.mounted) {
    await showConnectionError(context, ref, game, result.message);
  } else if (result.end == PlayEnd.away && context.mounted) {
    await _resumeAfterAway(ref, context, game);
  }
}

Future<void> _resumeAfterAway(
  WidgetRef ref,
  BuildContext context,
  LinkGame game,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  await _waitForResumed();
  for (var attempt = 0; attempt < 5; attempt++) {
    if (!context.mounted) return;
    await refreshLibraryIn(container);
    if (container.read(libraryProvider).online == false) {
      if (attempt < 4) await Future.delayed(const Duration(seconds: 1));
      continue;
    }
    final running = container.read(libraryProvider).library?.running;
    if (running != null &&
        running.onPhone &&
        running.gameId == game.id &&
        context.mounted) {
      await playGame(ref, context, game);
    }
    return;
  }
}

Future<void> _waitForResumed() {
  final state = WidgetsBinding.instance.lifecycleState;
  if (state == null || state == AppLifecycleState.resumed) {
    return Future.value();
  }
  final completer = Completer<void>();
  late final AppLifecycleListener listener;
  listener = AppLifecycleListener(
    onResume: () {
      if (!completer.isCompleted) completer.complete();
    },
  );
  return completer.future.whenComplete(listener.dispose);
}

Future<void> quitAndStart(
  WidgetRef ref,
  BuildContext context,
  LinkGame game,
  String runningId,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(playBusyProvider)) return;
  container.read(playBusyProvider.notifier).state = true;
  Object? failure;
  try {
    await container.read(playProvider).quit(runningId);
  } on LinkNotPaired {
    container.read(playBusyProvider.notifier).state = false;
    await refreshLibraryIn(container);
    return;
  } catch (error) {
    failure = error;
  }
  await refreshLibraryIn(container);
  container.read(playBusyProvider.notifier).state = false;
  final running = container.read(libraryProvider).library?.running;
  if (running != null && running.gameId != runningId) {
    if (context.mounted) {
      await showSwitchDialog(context, ref, game, running.gameId);
    }
    return;
  }
  if (running != null && failure != null) {
    if (context.mounted) {
      await showConnectionError(context, ref, game, '$failure');
    }
    return;
  }
  if (!context.mounted) return;
  // The cache may still name the quit game after a failed refresh.
  await playGame(ref, context, game, quitId: runningId);
}

Future<void> quitGame(WidgetRef ref, BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(playBusyProvider)) return;
  container.read(playBusyProvider.notifier).state = true;
  final runningId = container.read(libraryProvider).library?.running?.gameId;
  if (runningId == null) {
    container.read(playBusyProvider.notifier).state = false;
    await refreshLibraryIn(container);
    return;
  }
  Object? failure;
  try {
    await container.read(playProvider).quit(runningId);
  } on LinkNotPaired {
    container.read(playBusyProvider.notifier).state = false;
    await refreshLibraryIn(container);
    return;
  } catch (error) {
    failure = error;
  }
  await refreshLibraryIn(container);
  container.read(playBusyProvider.notifier).state = false;
  if (failure != null) {
    final library = container.read(libraryProvider).library;
    final running = library?.running;
    if (running == null || running.gameId != runningId) return;
    if (context.mounted) {
      final game = findGame(library, running.gameId);
      if (game != null) {
        await showConnectionError(context, ref, game, '$failure');
      }
    }
  }
}

Future<void> showSwitchDialog(
  BuildContext context,
  WidgetRef ref,
  LinkGame game,
  String runningId,
) {
  final title =
      findGame(ref.read(libraryProvider).library, runningId)?.title ??
      runningId;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => _PhoneDialog(
      title: 'Quit current game and start',
      body: '$title is still running. All unsaved data will be lost.',
      actions: [
        _PhoneDialogButton(
          label: 'Cancel',
          glass: true,
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
        _PhoneDialogButton(
          label: 'Quit and start',
          onPressed: () {
            Navigator.of(dialogContext).pop();
            quitAndStart(ref, context, game, runningId);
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
) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => _PhoneDialog(
      title: 'Connection Error',
      body: message ?? '',
      actions: [
        _PhoneDialogButton(
          label: 'Close',
          glass: true,
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
        _PhoneDialogButton(
          label: 'Retry',
          brand: true,
          onPressed: () {
            Navigator.of(dialogContext).pop();
            playGame(ref, context, game);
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
      body: 'Are you sure you want to quit the running game? All unsaved data will be lost.',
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
      return BrandButton(height: 46, onPressed: onPressed, label: Text(label));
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
                style: const TextStyle(
                  color: phoneOnDanger,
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
          color: disabled ? scheme.onSurface.withValues(alpha: 0.12) : null,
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
