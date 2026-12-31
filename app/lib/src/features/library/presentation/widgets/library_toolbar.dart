// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:window_manager/window_manager.dart';

import '../../../../constants/pref_keys.dart' as keys;
import '../../../../core/model.dart' show Developer;
import '../../../../utils/desktop/desktop_fullscreen.dart';
import '../../../../utils/desktop/linux_button_layout.dart';
import '../../../../utils/platform/platform_runtime.dart';
import '../../../../widgets/desktop/desktop_title_bar.dart';
import '../../data/library_repository.dart';
import '../../domain/cover_source.dart';
import '../../domain/library_query.dart';
import '../../../../utils/prefs/app_prefs.dart';
import 'package:tsumige_shared/tsumige_shared.dart';
import '../../../settings/presentation/settings_dialog.dart';
import '../add_game/add_game_dialog.dart';
import 'detail_tabs/info_tab.dart' show TagChip;
import 'library_grid.dart';

const Map<keys.SortField, String> sortFieldLabels = {
  keys.SortField.added: 'Added',
  keys.SortField.title: 'Title',
  keys.SortField.lastPlayed: 'Last played',
  keys.SortField.playtime: 'Playtime',
  keys.SortField.vndbRating: 'VNDB rating',
};

const Map<keys.AdultFilter, String> adultFilterLabels = {
  keys.AdultFilter.all: 'All games',
  keys.AdultFilter.hide: 'Hide adult',
  keys.AdultFilter.only: 'Adult only',
};

const Map<keys.InstalledFilter, String> installedFilterLabels = {
  keys.InstalledFilter.all: 'All',
  keys.InstalledFilter.installed: 'Installed',
  keys.InstalledFilter.notInstalled: 'Not installed',
};

const List<({String key, String rowLabel, String chipLabel})> statusFilterRows =
    [
      (key: keys.statusFilterNone, rowLabel: 'None', chipLabel: 'No status'),
      (key: 'playing', rowLabel: 'Playing', chipLabel: 'Playing'),
      (key: 'finished', rowLabel: 'Finished', chipLabel: 'Finished'),
      (key: 'stalled', rowLabel: 'Stalled', chipLabel: 'Stalled'),
      (key: 'dropped', rowLabel: 'Dropped', chipLabel: 'Dropped'),
    ];

String _statusChipLabel(String key) {
  for (final row in statusFilterRows) {
    if (row.key == key) return row.chipLabel;
  }
  return key;
}

const double _kControlHeight = 40;
const double _kGap = 10;
const double _kSegmentsWidth = 170;
const double _kSearchMinWidth = 200;
const double _kAddWidth = 104;
const double _kRightInset = 12;
const double _kPanelWidth = 360;

/// Sort menu chrome: the left/right padding around its row.
const double _kSortPadLeft = 14;
const double _kSortPadRight = 10;

/// Filter box chrome: the left/right padding around its row, and the gap
/// between the badge and the chevron.
const double _kFilterPadLeft = 14;
const double _kFilterPadRight = 10;
const double _kFilterBadgeGap = 4;

/// Outline width [ToolbarBox] paints inside its box; the interior the row
/// lays out in is narrower by twice this.
const double _kToolbarBorder = 1;

/// Chrome sizes inside the sort and Filter boxes.
const double _kRowIconSize = 18;
const double _kChevronSize = 22;
const double _kDividerWidth = 1;
const double _kBadgeSize = 18;

/// Intrinsic width of [text] in the ambient style, including the text
/// scaler: the same style the toolbar labels render with.
double _labelWidth(BuildContext context, String text) {
  final style = DefaultTextStyle.of(context).style;
  final scaler = MediaQuery.textScalerOf(context);
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  return painter.width;
}

/// Width of the sort control: the smallest width fitting the longest label
/// in [sortFieldLabels], measured in the ambient text style. Fixed across
/// sort fields, so the control never jumps when the sort changes.
double sortBoxWidth(BuildContext context) {
  var widest = 0.0;
  for (final label in sortFieldLabels.values) {
    widest = math.max(widest, _labelWidth(context, label));
  }
  return (_kSortPadLeft +
          _kRowIconSize +
          _kGap +
          widest +
          _kChevronSize +
          _kSortPadRight +
          _kDividerWidth +
          _kControlHeight +
          2 * _kToolbarBorder)
      .ceilToDouble();
}

/// Width of the Filter control: icon, gap, "Filter", gap, badge, chevron
/// and the outer padding, measured at runtime. The badge slot is always
/// reserved (an empty box while no filter is set), so the width never
/// shifts when a filter turns on. The badge itself is a fixed 18 px circle;
/// every selected tag counts, so the number can reach several digits and the
/// badge shrinks the text with a [FittedBox] to keep it inside.
double filterBoxWidth(BuildContext context) {
  return (_kFilterPadLeft +
          _kRowIconSize +
          _kGap +
          _labelWidth(context, 'Filter') +
          _kGap +
          _kBadgeSize +
          _kFilterBadgeGap +
          _kChevronSize +
          _kFilterPadRight +
          2 * _kToolbarBorder)
      .ceilToDouble();
}

/// Width of the right group: Add, a gap, then Settings.
const double _kRightGroupWidth = _kAddWidth + _kGap + _kControlHeight;

/// Width the left group needs with the search box at its minimum.
double leftGroupMinWidth(BuildContext context) =>
    _kSearchMinWidth +
    sortBoxWidth(context) +
    _kSegmentsWidth +
    filterBoxWidth(context) +
    3 * _kGap;

/// Height of the merged title/toolbar bar: the toolbar's height.
const double kLibraryTopBarHeight = 64;

/// Width of the minimise / maximise-restore / close cluster on Windows: three
/// buttons at window_manager's 46 px minimum width each.
const double kWindowButtonsWidth = 3 * 46;

/// Trailing window controls width for the current platform and layout.
double trailingWindowButtonsWidth({
  required bool isMacOS,
  bool? isLinux,
  LinuxButtonLayout? layout,
  bool? isFullScreen,
}) {
  if (isMacOS) return 0;
  final linux = isLinux ?? isLinuxRuntime;
  final fullScreen = isFullScreen ?? desktopFullscreenNotifier.value;
  final buttonsLayout = layout ?? linuxButtonLayoutNotifier.value;
  if (fullScreen) {
    final leadingOnly =
        linux &&
        buttonsLayout.leading.isNotEmpty &&
        buttonsLayout.trailing.isEmpty;
    return leadingOnly ? 0 : kDesktopExitFullscreenButtonWidth;
  }
  if (linux) {
    return linuxWindowButtonsWidth(buttonsLayout.trailing.length);
  }
  return kWindowButtonsWidth;
}

/// Leading window controls width on Linux when buttons sit on the left.
double leadingWindowButtonsWidth({
  required bool isMacOS,
  bool? isLinux,
  LinuxButtonLayout? layout,
  bool? isFullScreen,
}) {
  if (isMacOS) return 0;
  final linux = isLinux ?? isLinuxRuntime;
  if (!linux) return 0;
  final fullScreen = isFullScreen ?? desktopFullscreenNotifier.value;
  final buttonsLayout = layout ?? linuxButtonLayoutNotifier.value;
  if (fullScreen) {
    return buttonsLayout.leading.isNotEmpty && buttonsLayout.trailing.isEmpty
        ? kDesktopExitFullscreenButtonWidth
        : 0;
  }
  return linuxWindowButtonsWidth(buttonsLayout.leading.length);
}

/// Left inset on macOS: clears the native traffic lights, which AppKit keeps
/// at the top-left of the window when the title bar is hidden. window_manager
/// 0.5.2 has no API to reposition them (its macOS `setTitleBarStyle` only
/// shows or hides the buttons), and the default position sits low in a 64 px
/// bar, so the merged bar starts its controls past them instead.
const double kMacOSTrafficLightsInset = 80;

/// Pixel width of the brand group (logo + gap + name) in [context]'s theme.
double brandGroupWidth(BuildContext context) {
  final text = TextPainter(
    text: TextSpan(text: 'Tsumige', style: brandNameStyle(context)),
    textDirection: TextDirection.ltr,
  )..layout();
  return kBrandLogoSize + kBrandGap + text.width;
}

/// Window width at and above which the title bar and the toolbar merge into
/// one 64 px bar. Below it the two rows stack as before.
double oneBarBreakpoint(
  BuildContext context, {
  required bool isMacOS,
  bool? isLinux,
  LinuxButtonLayout? layout,
  bool? isFullScreen,
}) {
  final leftMin = leftGroupMinWidth(context);
  if (isMacOS) {
    return kMacOSTrafficLightsInset +
        _kGap * 2 +
        leftMin +
        _kGap +
        _kRightGroupWidth +
        _kRightInset;
  }
  final leadingWidth = leadingWindowButtonsWidth(
    isMacOS: false,
    isLinux: isLinux,
    layout: layout,
    isFullScreen: isFullScreen,
  );
  final trailingWidth = trailingWindowButtonsWidth(
    isMacOS: false,
    isLinux: isLinux,
    layout: layout,
    isFullScreen: isFullScreen,
  );
  final brandStart = leadingWidth > 0
      ? leadingWidth + _kGap
      : LibraryGrid.horizontalPadding;
  final rightReserve = trailingWidth > 0
      ? trailingWidth + _kGap
      : _kRightInset;
  return brandStart +
      brandGroupWidth(context) +
      _kGap * 2 +
      leftMin +
      _kGap +
      _kRightGroupWidth +
      rightReserve;
}

/// Search, sort, favourites and the Filter panel on the left; Add and Settings
/// pinned right. [gridRight] is where the grid's last cover column ends, so
/// the left group lines up with the covers. The left group stops short of
/// the right group when the two would meet. The search box absorbs any
/// slack and stops at its minimum; past that the left group can run past
/// [gridRight].
class LibraryToolbar extends ConsumerWidget {
  const LibraryToolbar({super.key, required this.gridRight});

  final double gridRight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      height: 64,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final sortWidth = sortBoxWidth(context);
          final filterWidth = filterBoxWidth(context);
          final leftMin = leftGroupMinWidth(context);
          final leftEnd = math.min(
            gridRight,
            constraints.maxWidth - _kRightInset - _kRightGroupWidth - _kGap,
          );
          final leftWidth = math.max(
            leftEnd - LibraryGrid.horizontalPadding,
            leftMin,
          );
          return Stack(
            children: [
              Positioned(
                left: LibraryGrid.horizontalPadding,
                top: 0,
                bottom: 0,
                width: leftWidth,
                child: _LeftGroup(
                  sortWidth: sortWidth,
                  filterWidth: filterWidth,
                ),
              ),
              Positioned(
                right: _kRightInset,
                top: 0,
                bottom: 0,
                child: _RightGroup(),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The library screen's top: one 64 px bar merging the title bar and the
/// toolbar when the window is wide enough, otherwise today's two rows — the
/// plain title bar with the toolbar below it.
class LibraryTopBar extends ConsumerWidget {
  const LibraryTopBar({super.key, required this.gridRight});

  final double gridRight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(hostPlatformProvider);
    final isMacOS = platform.isMacOS;
    final isLinux = platform.isLinux;
    return ListenableBuilder(
      listenable: Listenable.merge([
        linuxButtonLayoutNotifier,
        desktopFullscreenNotifier,
      ]),
      builder: (context, _) {
        final layout = linuxButtonLayoutNotifier.value;
        final isFullScreen = desktopFullscreenNotifier.value;
        return LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >=
                oneBarBreakpoint(
                  context,
                  isMacOS: isMacOS,
                  isLinux: isLinux,
                  layout: layout,
                  isFullScreen: isFullScreen,
                )) {
              return _MergedLibraryBar(
                gridRight: gridRight,
                isMacOS: isMacOS,
                isLinux: isLinux,
                layout: layout,
                isFullScreen: isFullScreen,
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const DesktopTitleBar(),
                LibraryToolbar(gridRight: gridRight),
              ],
            );
          },
        );
      },
    );
  }
}

/// The merged 64 px bar: the title bar's `surface` background with the brand,
/// the toolbar's left group (search absorbing the slack, ending at
/// [gridRight]), the Add/Settings group and the window buttons. A
/// [DragToMoveArea] sits behind the controls, so every empty part drags the
/// window and double-clicking it maximises/restores, as the title bar does.
class _MergedLibraryBar extends ConsumerWidget {
  const _MergedLibraryBar({
    required this.gridRight,
    required this.isMacOS,
    required this.isLinux,
    required this.layout,
    required this.isFullScreen,
  });

  final double gridRight;
  final bool isMacOS;
  final bool isLinux;
  final LinuxButtonLayout layout;
  final bool isFullScreen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final linuxButtons = isLinux && !isMacOS;
    final leadingWidth = leadingWindowButtonsWidth(
      isMacOS: isMacOS,
      isLinux: isLinux,
      layout: layout,
      isFullScreen: isFullScreen,
    );
    final trailingWidth = trailingWindowButtonsWidth(
      isMacOS: isMacOS,
      isLinux: isLinux,
      layout: layout,
      isFullScreen: isFullScreen,
    );
    final leadingExit =
        isFullScreen &&
        linuxButtons &&
        layout.leading.isNotEmpty &&
        layout.trailing.isEmpty;
    return Container(
      height: kLibraryTopBarHeight,
      color: theme.colorScheme.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          final brandStart = leadingWidth > 0
              ? leadingWidth + _kGap
              : LibraryGrid.horizontalPadding;
          final leftStart = isMacOS
              ? kMacOSTrafficLightsInset + _kGap * 2
              : brandStart + brandGroupWidth(context) + _kGap * 2;
          final sortWidth = sortBoxWidth(context);
          final filterWidth = filterBoxWidth(context);
          final leftMin = leftGroupMinWidth(context);
          final rightOffset = trailingWidth > 0
              ? trailingWidth + _kGap
              : _kRightInset;
          final rightReserved = rightOffset + _kRightGroupWidth;
          final leftEnd = math.min(
            gridRight,
            maxWidth - rightReserved - _kGap,
          );
          final leftWidth = math.max(
            leftEnd - leftStart,
            leftMin,
          );
          return Stack(
            children: [
              if (!isFullScreen)
                const Positioned.fill(
                  child: DragToMoveArea(child: SizedBox.expand()),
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
              if (!isMacOS)
                Positioned(
                  left: brandStart,
                  top: 0,
                  bottom: 0,
                  child: const IgnorePointer(child: DesktopBrandTitle()),
                ),
              Positioned(
                left: leftStart,
                top: 0,
                bottom: 0,
                width: leftWidth,
                child: _LeftGroup(
                  sortWidth: sortWidth,
                  filterWidth: filterWidth,
                ),
              ),
              Positioned(
                right: rightOffset,
                top: 0,
                bottom: 0,
                child: _RightGroup(),
              ),
              if (!isMacOS &&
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
          );
        },
      ),
    );
  }
}

/// Search, sort, All/Favourites and Filter in one row; the search box absorbs
/// any slack.
class _LeftGroup extends ConsumerWidget {
  const _LeftGroup({required this.sortWidth, required this.filterWidth});

  final double sortWidth;
  final double filterWidth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final field = ref.watch(sortFieldProvider);
    final ascending = ref.watch(sortAscendingProvider);
    final favouritesOnly = ref.watch(favouritesOnlyProvider);
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        const Expanded(child: _ToolbarSearchField()),
        const SizedBox(width: _kGap),
        ToolbarBox(
          width: sortWidth,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _SortMenu(
                  field: field,
                  menuMinWidth: sortWidth,
                  onSelected: (value) =>
                      ref.read(sortFieldProvider.notifier).set(value),
                ),
              ),
              Center(
                child: Container(
                  width: 1,
                  height: 22,
                  color: scheme.outlineVariant,
                ),
              ),
              Tooltip(
                message: ascending ? 'Ascending' : 'Descending',
                child: InkWell(
                  onTap: () => ref
                      .read(sortAscendingProvider.notifier)
                      .set(!ascending),
                  child: SizedBox(
                    width: _kControlHeight,
                    child: Icon(
                      ascending
                          ? FluentIcons.arrow_up_20_regular
                          : FluentIcons.arrow_down_20_regular,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: _kGap),
        ToolbarBox(
          width: _kSegmentsWidth,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                Expanded(
                  child: ToolbarSegment(
                    label: 'All',
                    selected: !favouritesOnly,
                    onTap: () => ref
                        .read(favouritesOnlyProvider.notifier)
                        .set(false),
                  ),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: ToolbarSegment(
                    label: 'Favourites',
                    selected: favouritesOnly,
                    onTap: () => ref
                        .read(favouritesOnlyProvider.notifier)
                        .set(true),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: _kGap),
        _FilterButton(width: filterWidth),
      ],
    );
  }
}

/// Add and Settings, pinned right.
class _RightGroup extends StatelessWidget {
  const _RightGroup();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: 'Add game',
          child: BrandGlassButton(
            height: 40,
            expand: false,
            onPressed: () => showAddGameDialog(context),
            icon: const Icon(FluentIcons.add_20_regular),
            label: const Text('Add'),
          ),
        ),
        const SizedBox(width: _kGap),
        ToolbarBox(
          key: const ValueKey('toolbar-settings'),
          width: _kControlHeight,
          child: Tooltip(
            message: 'Settings',
            child: InkWell(
              onTap: () => showSettingsDialog(context),
              child: const Icon(FluentIcons.settings_20_regular, size: 20),
            ),
          ),
        ),
      ],
    );
  }
}

/// The shared control chrome: a 40 px box, 10 px radius, `surfaceContainer`
/// fill and an `outlineVariant` border that brightens on hover. A
/// [borderColor] replaces the border while it is set.
class ToolbarBox extends StatefulWidget {
  const ToolbarBox({
    super.key,
    this.width,
    this.borderColor,
    required this.child,
  });

  final double? width;
  final Color? borderColor;
  final Widget child;

  @override
  State<ToolbarBox> createState() => _ToolbarBoxState();
}

class _ToolbarBoxState extends State<ToolbarBox> {
  var _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        width: widget.width,
        height: _kControlHeight,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            width: _kToolbarBorder,
            color:
                widget.borderColor ??
                (_hovered
                    ? scheme.onSurface.withValues(alpha: 0.18)
                    : scheme.outlineVariant),
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

class _SortMenu extends StatelessWidget {
  const _SortMenu(
      {required this.field, required this.menuMinWidth, required this.onSelected});

  final keys.SortField field;
  final double menuMinWidth;
  final ValueChanged<keys.SortField> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MenuAnchor(
      style: MenuStyle(
        minimumSize: WidgetStatePropertyAll(Size(menuMinWidth, 0)),
      ),
      menuChildren: [
        for (final entry in sortFieldLabels.entries)
          MenuItemButton(
            leadingIcon: entry.key == field
                ? const Icon(FluentIcons.checkmark_20_regular, size: 18)
                : null,
            onPressed: () => onSelected(entry.key),
            child: Text(entry.value),
          ),
      ],
      builder: (context, controller, _) => InkWell(
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
        child: Padding(
          padding: const EdgeInsets.only(
            left: _kSortPadLeft,
            right: _kSortPadRight,
          ),
          child: Row(
            children: [
              Icon(
                FluentIcons.arrow_sort_20_regular,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: _kGap),
              Expanded(
                child: Text(
                  sortFieldLabels[field]!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(FluentIcons.chevron_down_20_regular, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Filter box: a count badge and accent outline while any filter is set.
/// Opens [_FilterPanel] under itself, with no scrim.
class _FilterButton extends ConsumerStatefulWidget {
  const _FilterButton({required this.width});

  final double width;

  @override
  ConsumerState<_FilterButton> createState() => _FilterButtonState();
}

class _FilterButtonState extends ConsumerState<_FilterButton> {
  final _controller = OverlayPortalController();
  final _link = LayerLink();
  final _focus = FocusNode(debugLabel: 'filter');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _close() {
    _controller.hide();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final count = activeFilterCount(
      ref.watch(tagIncludeProvider),
      ref.watch(tagExcludeProvider),
      ref.watch(adultFilterProvider),
      ref.watch(developerFilterProvider),
      installed: ref.watch(installedFilterPrefProvider),
      includeStatuses: ref.watch(statusIncludeProvider),
      excludeStatuses: ref.watch(statusExcludeProvider),
    );
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _controller,
        overlayChildBuilder: (context) =>
            _FilterPanelOverlay(link: _link, onClose: _close),
        child: ToolbarBox(
          key: const ValueKey('toolbar-filter'),
          width: widget.width,
          borderColor: count > 0 ? scheme.primary : null,
          child: InkWell(
            focusNode: _focus,
            onTap: () => _controller.isShowing ? _close() : _controller.show(),
            child: Padding(
              padding: const EdgeInsets.only(
                left: _kFilterPadLeft,
                right: _kFilterPadRight,
              ),
              child: Row(
                children: [
                  Icon(
                    FluentIcons.filter_20_regular,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: _kGap),
                  // Loose fit: the label keeps its intrinsic width, which
                  // the measured box fits; ellipsis is only a guard.
                  const Flexible(
                    child: Text(
                      'Filter',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: _kGap),
                  if (count > 0)
                    Container(
                      width: 18,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.primary,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: scheme.onPrimary,
                          ),
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 18),
                  const SizedBox(width: _kFilterBadgeGap),
                  const Icon(FluentIcons.chevron_down_20_regular, size: 18),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Number of filters in use: each included and excluded tag/status, non-All
/// adult or installed setting, and a developer.
int activeFilterCount(
  List<String> includeTags,
  List<String> excludeTags,
  keys.AdultFilter adult,
  Developer? developer, {
  keys.InstalledFilter installed = keys.InstalledFilter.all,
  List<String> includeStatuses = const [],
  List<String> excludeStatuses = const [],
}) =>
    includeTags.length +
    excludeTags.length +
    (adult != keys.AdultFilter.all ? 1 : 0) +
    (installed != keys.InstalledFilter.all ? 1 : 0) +
    includeStatuses.length +
    excludeStatuses.length +
    (developer != null ? 1 : 0);

void clearAllFilters(WidgetRef ref) {
  ref.read(tagIncludeProvider.notifier).set(const []);
  ref.read(tagExcludeProvider.notifier).set(const []);
  ref.read(adultFilterProvider.notifier).set(keys.AdultFilter.all);
  ref.read(installedFilterPrefProvider.notifier).set(keys.InstalledFilter.all);
  ref.read(statusIncludeProvider.notifier).set(const []);
  ref.read(statusExcludeProvider.notifier).set(const []);
  ref.read(developerFilterProvider.notifier).set(null);
}

class ActiveFilterChips extends ConsumerWidget {
  const ActiveFilterChips({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final includeTags = ref.watch(tagIncludeProvider);
    final excludeTags = ref.watch(tagExcludeProvider);
    final adult = ref.watch(adultFilterProvider);
    final installed = ref.watch(installedFilterPrefProvider);
    final includeStatuses = ref.watch(statusIncludeProvider);
    final excludeStatuses = ref.watch(statusExcludeProvider);
    final developer = ref.watch(developerFilterProvider);
    if (includeTags.isEmpty &&
        excludeTags.isEmpty &&
        adult == keys.AdultFilter.all &&
        installed == keys.InstalledFilter.all &&
        includeStatuses.isEmpty &&
        excludeStatuses.isEmpty &&
        developer == null) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        LibraryGrid.horizontalPadding,
        4,
        LibraryGrid.horizontalPadding,
        4,
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (developer != null)
            TagChip(
              label: 'Developer: ${developer.name}',
              onRemove: () =>
                  ref.read(developerFilterProvider.notifier).set(null),
            ),
          if (installed != keys.InstalledFilter.all)
            TagChip(
              label: installedFilterLabels[installed]!,
              onRemove: () => ref
                  .read(installedFilterPrefProvider.notifier)
                  .set(keys.InstalledFilter.all),
            ),
          for (final status in includeStatuses)
            TagChip(
              label: _statusChipLabel(status),
              icon: Icons.check_box_rounded,
              iconColor: scheme.primary,
              onRemove: () => ref.read(statusIncludeProvider.notifier).set([
                for (final s in includeStatuses)
                  if (s != status) s,
              ]),
            ),
          for (final status in excludeStatuses)
            TagChip(
              label: _statusChipLabel(status),
              icon: Icons.disabled_by_default_rounded,
              iconColor: scheme.error,
              onRemove: () => ref.read(statusExcludeProvider.notifier).set([
                for (final s in excludeStatuses)
                  if (s != status) s,
              ]),
            ),
          for (final tag in includeTags)
            TagChip(
              label: _tagLabel(tag),
              icon: Icons.check_box_rounded,
              iconColor: scheme.primary,
              onRemove: () => ref.read(tagIncludeProvider.notifier).set([
                for (final t in includeTags)
                  if (t != tag) t,
              ]),
            ),
          for (final tag in excludeTags)
            TagChip(
              label: _tagLabel(tag),
              icon: Icons.disabled_by_default_rounded,
              iconColor: scheme.error,
              onRemove: () => ref.read(tagExcludeProvider.notifier).set([
                for (final t in excludeTags)
                  if (t != tag) t,
              ]),
            ),
          if (adult != keys.AdultFilter.all)
            TagChip(
              label: adultFilterLabels[adult]!,
              onRemove: () => ref
                  .read(adultFilterProvider.notifier)
                  .set(keys.AdultFilter.all),
            ),
          TextButton(
            key: const ValueKey('active-filters-clear'),
            style: TextButton.styleFrom(foregroundColor: scheme.primary),
            onPressed: () => clearAllFilters(ref),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
  }
}

/// Stored VNDB filters carry a `vndb:` prefix; show the bare name.
String _tagLabel(String tag) =>
    tag.startsWith(vndbTagPrefix) ? tag.substring(vndbTagPrefix.length) : tag;

class _FilterPanelOverlay extends StatelessWidget {
  const _FilterPanelOverlay({required this.link, required this.onClose});

  final LayerLink link;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return Stack(
      children: [
        // Invisible and opaque: an outside click closes the panel and never
        // reaches the widget underneath.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onClose,
          ),
        ),
        CompositedTransformFollower(
          link: link,
          targetAnchor: Alignment.bottomRight,
          followerAnchor: Alignment.topRight,
          offset: const Offset(0, 6),
          child: _FilterPanel(maxHeight: height * 0.7, onClose: onClose),
        ),
      ],
    );
  }
}

class _FilterPanel extends ConsumerStatefulWidget {
  const _FilterPanel({required this.maxHeight, required this.onClose});

  final double maxHeight;
  final VoidCallback onClose;

  @override
  ConsumerState<_FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends ConsumerState<_FilterPanel> {
  /// VNDB tags listed before a search narrows the list.
  static const _vndbListLimit = 40;

  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'filter panel');
  var _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _clearAll() => clearAllFilters(ref);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final games = ref.watch(libraryProvider).value?.library.games ?? [];
    final includeTags = ref.watch(tagIncludeProvider);
    final excludeTags = ref.watch(tagExcludeProvider);
    final adult = ref.watch(adultFilterProvider);
    final installed = ref.watch(installedFilterPrefProvider);
    final includeStatuses = ref.watch(statusIncludeProvider);
    final excludeStatuses = ref.watch(statusExcludeProvider);
    final developer = ref.watch(developerFilterProvider);
    final needle = _query.trim().toLowerCase();
    final userTags = [
      for (final tag in allTags(games))
        if (needle.isEmpty || tag.toLowerCase().contains(needle)) tag,
    ];
    final allVndb = vndbTagCounts(games);
    final vndbTags = needle.isEmpty
        ? allVndb.take(_vndbListLimit).toList()
        : [
            for (final t in allVndb)
              if (t.$1.toLowerCase().contains(needle)) t,
          ];
    final activeCount = activeFilterCount(
      includeTags,
      excludeTags,
      adult,
      developer,
      installed: installed,
      includeStatuses: includeStatuses,
      excludeStatuses: excludeStatuses,
    );
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Focus(
        focusNode: _focus,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            widget.onClose();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: SizedBox(
          width: _kPanelWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: widget.maxHeight),
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PanelSection(
                      title: 'Installed',
                      child: ToolbarBox(
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Row(
                            children: [
                              for (final entry
                                  in installedFilterLabels.entries) ...[
                                if (entry.key != keys.InstalledFilter.all)
                                  const SizedBox(width: 2),
                                Expanded(
                                  child: ToolbarSegment(
                                    label: entry.value,
                                    selected: installed == entry.key,
                                    onTap: () => ref
                                        .read(
                                          installedFilterPrefProvider.notifier,
                                        )
                                        .set(entry.key),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    const _PanelDivider(),
                    _PanelSection(
                      title: 'Status',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final row in statusFilterRows)
                            _TagOption(
                              label: row.rowLabel,
                              state: _tagState(
                                row.key,
                                includeStatuses,
                                excludeStatuses,
                              ),
                              onTap: () => ref
                                  .read(statusIncludeProvider.notifier)
                                  .cycle(row.key),
                            ),
                        ],
                      ),
                    ),
                    const _PanelDivider(),
                    _PanelSection(
                      title: 'Adult',
                      child: ToolbarBox(
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Row(
                            children: [
                              for (final entry
                                  in adultFilterLabels.entries) ...[
                                if (entry.key != keys.AdultFilter.all)
                                  const SizedBox(width: 2),
                                Expanded(
                                  child: ToolbarSegment(
                                    label: entry.value,
                                    selected: adult == entry.key,
                                    onTap: () => ref
                                        .read(adultFilterProvider.notifier)
                                        .set(entry.key),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (developer != null) ...[
                      const _PanelDivider(),
                      _PanelSection(
                        title: 'Developer',
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TagChip(
                            label: developer.name,
                            onRemove: () => ref
                                .read(developerFilterProvider.notifier)
                                .set(null),
                          ),
                        ),
                      ),
                    ],
                    const _PanelDivider(),
                    _PanelSection(
                      title: 'Tags',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ToolbarBox(
                            child: Padding(
                              padding: const EdgeInsets.only(
                                left: 14,
                                right: 6,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    FluentIcons.search_20_regular,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: _kGap),
                                  Expanded(
                                    child: TextField(
                                      onChanged: (text) =>
                                          setState(() => _query = text),
                                      style: const TextStyle(fontSize: 14),
                                      decoration: InputDecoration.collapsed(
                                        hintText: 'Search tags…',
                                        hintStyle: TextStyle(
                                          color: scheme.outline,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          for (final tag in userTags)
                            _TagOption(
                              label: tag,
                              state: _tagState(tag, includeTags, excludeTags),
                              onTap: () => ref
                                  .read(tagIncludeProvider.notifier)
                                  .cycle(tag),
                            ),
                          if (vndbTags.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
                              child: Text(
                                'VNDB tags',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            for (final (name, count) in vndbTags)
                              _TagOption(
                                label: name,
                                count: count,
                                state: _tagState(
                                  vndbTagFilter(name),
                                  includeTags,
                                  excludeTags,
                                ),
                                onTap: () => ref
                                    .read(tagIncludeProvider.notifier)
                                    .cycle(vndbTagFilter(name)),
                              ),
                          ],
                        ],
                      ),
                    ),
                    if (activeCount > 0) ...[
                      const _PanelDivider(),
                      Align(
                        alignment: Alignment.centerRight,
                        child: BrandGlassButton(
                          height: 36,
                          expand: false,
                          onPressed: _clearAll,
                          label: const Text('Clear all'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PanelSection extends StatelessWidget {
  const _PanelSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class _PanelDivider extends StatelessWidget {
  const _PanelDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Divider(
        height: 1,
        thickness: 1,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
    );
  }
}

/// One row of the Tags list: a tri-state icon for the tag, its name and an
/// optional game count. Clicking cycles off, include, exclude, off.
class _TagOption extends StatelessWidget {
  const _TagOption({
    required this.label,
    required this.state,
    required this.onTap,
    this.count,
  });

  final String label;
  final _TagState state;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (state) {
      _TagState.off => Icon(
        Icons.check_box_outline_blank_rounded,
        size: 18,
        color: Theme.of(context).unselectedWidgetColor,
      ),
      _TagState.include => Icon(
        Icons.check_box_rounded,
        size: 18,
        color: scheme.primary,
      ),
      _TagState.exclude => Icon(
        Icons.disabled_by_default_rounded,
        size: 18,
        color: scheme.error,
      ),
    };
    final labelColor = switch (state) {
      _TagState.off => scheme.onSurface,
      _TagState.include => scheme.primary,
      _TagState.exclude => scheme.error,
    };
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            SizedBox(width: 18, child: icon),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, color: labelColor),
              ),
            ),
            if (count != null)
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 12.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _TagState { off, include, exclude }

_TagState _tagState(
  String tag,
  List<String> includeTags,
  List<String> excludeTags,
) {
  final lower = tag.toLowerCase();
  if (excludeTags.any((t) => t.toLowerCase() == lower)) return _TagState.exclude;
  if (includeTags.any((t) => t.toLowerCase() == lower)) return _TagState.include;
  return _TagState.off;
}

class ToolbarSegment extends StatelessWidget {
  const ToolbarSegment({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: enabled ? onTap : null,
      child: Container(
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? scheme.primaryContainer : null,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: !enabled
                ? scheme.outline
                : selected
                ? scheme.primary
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Plain search field: a search icon and hint text, no floating label.
class _ToolbarSearchField extends ConsumerStatefulWidget {
  const _ToolbarSearchField();

  @override
  ConsumerState<_ToolbarSearchField> createState() =>
      _ToolbarSearchFieldState();
}

class _ToolbarSearchFieldState extends ConsumerState<_ToolbarSearchField> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: ref.read(librarySearchProvider),
    );
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ToolbarBox(
      key: const ValueKey('toolbar-search'),
      child: Padding(
        padding: const EdgeInsets.only(left: 14, right: 6),
        child: Row(
          children: [
            Icon(
              FluentIcons.search_20_regular,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: _kGap),
            Expanded(
              child: TextField(
                controller: _controller,
                onChanged: (value) =>
                    ref.read(librarySearchProvider.notifier).set(value),
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration.collapsed(
                  hintText: 'Search visual novels…',
                  hintStyle: TextStyle(color: scheme.outline, fontSize: 14),
                ),
              ),
            ),
            if (_controller.text.isNotEmpty)
              IconButton(
                tooltip: 'Clear search',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                icon: const Icon(FluentIcons.dismiss_20_regular),
                onPressed: () {
                  _controller.clear();
                  ref.read(librarySearchProvider.notifier).set('');
                },
              ),
          ],
        ),
      ),
    );
  }
}
