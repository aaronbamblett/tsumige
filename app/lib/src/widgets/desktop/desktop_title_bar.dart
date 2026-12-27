// Copyright (c) 2026 Contributors to the Suwayomi project
// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../../utils/desktop/desktop_fullscreen.dart';
import '../../utils/desktop/linux_button_layout.dart';
import '../../utils/platform/platform_runtime.dart';
import '../tsumige_logo.dart';

part 'desktop_window_button.dart';

const double kDesktopTitleBarHeight = 40;

/// Logo size and logo-to-name gap shared by the title bar and the merged
/// library bar, so the brand measures the same in both.
const double kBrandLogoSize = 28;
const double kBrandGap = 8;

const double _linuxWindowButtonHitSize = 34;
const double _linuxWindowButtonCircleSize = 24;
const double _linuxWindowButtonGap = 3;
const double _linuxWindowButtonEndPadding = 6;

const double kDesktopExitFullscreenButtonWidth = 40;

double linuxWindowButtonsWidth(int count) => count == 0
    ? 0
    : count * _linuxWindowButtonHitSize +
        (count - 1) * _linuxWindowButtonGap +
        _linuxWindowButtonEndPadding;

/// The brand name style, shared by [DesktopBrandTitle] and the breakpoint
/// math in the library toolbar so both measure the same text.
TextStyle? brandNameStyle(BuildContext context) {
  final theme = Theme.of(context);
  return theme.textTheme.labelMedium?.copyWith(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    color: theme.colorScheme.onSurface,
  );
}

/// The brand mark: logo plus the muted app name. The name is a literal, not
/// localized, so the bar never depends on Localizations being in scope at the
/// app-builder level, where AppLocalizations.of() isn't reliably available.
class DesktopBrandTitle extends StatelessWidget {
  const DesktopBrandTitle({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const TsumigeLogo(size: kBrandLogoSize),
        const SizedBox(width: kBrandGap),
        Text('Tsumige', style: brandNameStyle(context)),
      ],
    );
  }
}

class DesktopExitFullscreenButton extends StatelessWidget {
  const DesktopExitFullscreenButton({super.key});

  @override
  Widget build(BuildContext context) {
    const label = 'Exit fullscreen';
    final hasOverlay = Overlay.maybeOf(context) != null;
    final button = IconButton(
      tooltip: hasOverlay ? label : null,
      icon: const Icon(FluentIcons.full_screen_minimize_24_regular, size: 18),
      visualDensity: VisualDensity.compact,
      onPressed: toggleDesktopFullscreen,
    );
    return Material(
      type: MaterialType.transparency,
      child: !hasOverlay ? Semantics(label: label, child: button) : button,
    );
  }
}

/// Slim, seamless, theme-reactive window title bar. Windows/Linux draw our own
/// min/max/close controls; macOS keeps the native traffic lights (left) and
/// this is just a draggable strip.
class DesktopTitleBar extends StatelessWidget {
  const DesktopTitleBar({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final native = isDesktopPlatform;
    final linuxButtons = isLinuxRuntime && native;
    final brand = isLinuxRuntime
        ? const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: DesktopBrandTitle(),
                ),
              ),
            ],
          )
        : const Center(child: DesktopBrandTitle());
    return ListenableBuilder(
      listenable: Listenable.merge([
        linuxButtonLayoutNotifier,
        desktopFullscreenNotifier,
      ]),
      builder: (context, _) {
        final layout = linuxButtonLayoutNotifier.value;
        final isFullScreen = desktopFullscreenNotifier.value;
        final leadingExit =
            isFullScreen &&
            linuxButtons &&
            layout.leading.isNotEmpty &&
            layout.trailing.isEmpty;
        return Container(
          height: kDesktopTitleBarHeight,
          color: scheme.surface,
          child: Stack(
            children: [
              if (native && !isFullScreen)
                const Positioned.fill(
                  child: DragToMoveArea(child: SizedBox.expand()),
                ),
              Positioned.fill(
                left: linuxButtons
                    ? linuxWindowButtonsWidth(layout.leading.length)
                    : 0,
                right: linuxButtons
                    ? linuxWindowButtonsWidth(layout.trailing.length)
                    : 0,
                child: IgnorePointer(child: brand),
              ),
              if (linuxButtons && layout.leading.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: isFullScreen
                      ? (leadingExit
                          ? const DesktopExitFullscreenButton()
                          : const SizedBox.shrink())
                      : DesktopWindowButtons(
                          brightness: theme.brightness,
                          linuxButtons: layout.leading,
                          leading: true,
                        ),
                ),
              if (native &&
                  !isMacOSRuntime &&
                  (isFullScreen
                      ? !leadingExit
                      : (!linuxButtons || layout.trailing.isNotEmpty)))
                Align(
                  alignment: Alignment.centerRight,
                  child: isFullScreen
                      ? const DesktopExitFullscreenButton()
                      : DesktopWindowButtons(
                          brightness: theme.brightness,
                          linuxButtons: linuxButtons ? layout.trailing : null,
                        ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The minimise / maximise-restore / close cluster, shrink-wrapped so the
/// caller can pin it to either side. Public so the merged library bar reuses
/// the exact same buttons.
class DesktopWindowButtons extends StatefulWidget {
  const DesktopWindowButtons({
    super.key,
    required this.brightness,
    this.linuxButtons,
    this.leading = false,
  });

  final Brightness brightness;
  final List<LinuxWindowButton>? linuxButtons;
  final bool leading;

  @override
  State<DesktopWindowButtons> createState() => _DesktopWindowButtonsState();
}

class _DesktopWindowButtonsState extends State<DesktopWindowButtons>
    with WindowListener {
  bool _maximized = false;

  void _syncMaximized() {
    windowManager
        .isMaximized()
        .then((v) {
          if (mounted) setState(() => _maximized = v);
        })
        .catchError((Object _) {});
  }

  void _onFullscreenChanged() {
    if (!desktopFullscreenNotifier.value) _syncMaximized();
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    desktopFullscreenNotifier.addListener(_onFullscreenChanged);
    _syncMaximized();
  }

  @override
  void dispose() {
    desktopFullscreenNotifier.removeListener(_onFullscreenChanged);
    windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _toggleMaximize() async {
    final maximized = await windowManager.isMaximized().catchError(
      (Object _) => _maximized,
    );
    if (maximized) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
    _syncMaximized();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);
  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);
  @override
  void onWindowLeaveFullScreen() => _syncMaximized();

  Widget _linuxButton(LinuxWindowButton button) {
    switch (button) {
      case LinuxWindowButton.minimize:
        return _AdwaitaButton(
          glyph: _WindowGlyph.minimize,
          onPressed: () => windowManager.minimize(),
        );
      case LinuxWindowButton.maximize:
        return _AdwaitaButton(
          glyph: _maximized ? _WindowGlyph.restore : _WindowGlyph.maximize,
          onPressed: _toggleMaximize,
        );
      case LinuxWindowButton.close:
        return _AdwaitaButton(
          glyph: _WindowGlyph.close,
          label: 'Close',
          onPressed: () => windowManager.close(),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final linuxButtons = widget.linuxButtons;
    if (linuxButtons != null) {
      return Padding(
        padding: widget.leading
            ? const EdgeInsets.only(left: _linuxWindowButtonEndPadding)
            : const EdgeInsets.only(right: _linuxWindowButtonEndPadding),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: _linuxWindowButtonGap,
          children: [
            for (final button in linuxButtons) _linuxButton(button),
          ],
        ),
      );
    }
    final b = widget.brightness;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        WindowCaptionButton.minimize(
          brightness: b,
          onPressed: () => windowManager.minimize(),
        ),
        if (_maximized)
          WindowCaptionButton.unmaximize(
            brightness: b,
            onPressed: _toggleMaximize,
          )
        else
          WindowCaptionButton.maximize(
            brightness: b,
            onPressed: _toggleMaximize,
          ),
        WindowCaptionButton.close(
          brightness: b,
          onPressed: () => windowManager.close(),
        ),
      ],
    );
  }
}
