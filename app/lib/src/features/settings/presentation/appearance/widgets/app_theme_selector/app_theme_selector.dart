// Copyright (c) 2026 Contributors to the Suwayomi project
// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../../constants/app_theme.dart';
import '../../../../../../utils/extensions/l10n.dart';
import '../../../../../../utils/motion/reduce_motion.dart';
import '../../../../../../utils/theme/app_color_scheme.dart';
import '../../../../../../utils/theme/theme_tokens.dart';
import 'app_theme_providers.dart';

/// Horizontal curated theme picker. Each card previews the theme's surface +
/// accents at the brightness currently in use, and shows a check when selected.
///
/// Give it a [title] to get a header row carrying that title plus a pair of
/// scroll arrows, shown only while the cards overflow.
class ThemeSelector extends HookConsumerWidget {
  const ThemeSelector({super.key, this.title});

  final Widget? title;

  /// Card height; 16px shorter than the 148 the scrollbar lane used to need.
  static const _cardsHeight = 132.0;
  static const _arrowSize = 34.0;

  /// Width of the right-edge fade in logical pixels.
  static const edgeFadeWidth = 40.0;

  /// Stops for the right-edge fade at the given row width, or null when no
  /// fade applies (nothing more to scroll right). The mask itself always
  /// stays in the tree: adding or removing it would remount the list and
  /// reset its scroll position just as it reaches the end.
  @visibleForTesting
  static List<double>? edgeFadeStops(double width, bool canScrollRight) {
    if (!canScrollRight) return null;
    return [0, (1 - edgeFadeWidth / width).clamp(0, 1), 1];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(appThemeKeyProvider) ?? kDefaultAppTheme;
    final controller = useScrollController();
    // Bumped on every scroll (controller listener) and on first layout or a
    // viewport resize (metrics notification), so the arrows track both ends.
    final rebuild = useState(0);
    useEffect(() {
      void onScroll() => rebuild.value++;
      controller.addListener(onScroll);
      return () => controller.removeListener(onScroll);
    }, [controller]);

    final position = controller.hasClients ? controller.position : null;
    final maxExtent = position?.maxScrollExtent ?? 0;
    final offset = position?.pixels ?? 0;
    final canScroll = maxExtent > 0;
    final canScrollRight = canScroll && offset < maxExtent;
    final cs = Theme.of(context).colorScheme;

    void scrollBy(double direction) {
      final position = controller.position;
      final target =
          position.pixels + direction * position.viewportDimension * 0.8;
      final clamped = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if (context.reduceMotion) {
        controller.jumpTo(clamped);
        return;
      }
      controller.animateTo(
        clamped,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }

    Widget arrow({
      required IconData icon,
      required String tooltip,
      required bool enabled,
      required VoidCallback onPressed,
    }) => Opacity(
      opacity: enabled ? 1 : 0.4,
      child: IconButton.outlined(
        onPressed: enabled ? onPressed : null,
        tooltip: tooltip,
        icon: Icon(icon, size: 20),
        style: IconButton.styleFrom(
          minimumSize: const Size.square(_arrowSize),
          maximumSize: const Size.square(_arrowSize),
          padding: EdgeInsets.zero,
          foregroundColor: cs.onSurface,
          backgroundColor: cs.surfaceContainer,
          side: BorderSide(color: cs.outlineVariant),
          shape: const CircleBorder(),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Row(
            children: [
              Expanded(child: title!),
              if (canScroll) ...[
                arrow(
                  icon: Icons.chevron_left_rounded,
                  tooltip: context.l10n.back,
                  enabled: offset > 0,
                  onPressed: () => scrollBy(-1),
                ),
                const SizedBox(width: 8),
                arrow(
                  icon: Icons.chevron_right_rounded,
                  tooltip: context.l10n.next,
                  enabled: offset < maxExtent,
                  onPressed: () => scrollBy(1),
                ),
              ],
              const SizedBox(width: 16),
            ],
          ),
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            rebuild.value++;
            return false;
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: SizedBox(
              height: _cardsHeight,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Size cards so the row always ends on half a card, which
                  // shows it scrolls at every width.
                  const slot = 104.0;
                  final whole = (constraints.maxWidth / slot - 0.5)
                      .floor()
                      .clamp(1, 100);
                  final cardWidth = constraints.maxWidth / (whole + 0.5) - 12;
                  final cards = ListView(
                    controller: controller,
                    scrollDirection: Axis.horizontal,
                    children: [
                      // Named themes first, Custom last (custom sits mid-enum
                      // because values are persisted by index — display order is
                      // independent).
                      for (final theme in [
                        ...AppTheme.values.where((t) => t != AppTheme.custom),
                        AppTheme.custom,
                      ])
                        _ThemeCard(
                          theme: theme,
                          width: cardWidth,
                          selected: theme == selected,
                          onTap: () => ref
                              .read(appThemeKeyProvider.notifier)
                              .update(theme),
                        ),
                    ],
                  );
                  // 40 px fade at the right edge, only while there is more
                  // to scroll right. The mask stays mounted either way so
                  // the list keeps its scroll position.
                  return ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) {
                      final stops = ThemeSelector.edgeFadeStops(
                        bounds.width,
                        canScrollRight,
                      );
                      if (stops == null) {
                        return const LinearGradient(
                          colors: [Colors.white, Colors.white],
                        ).createShader(bounds);
                      }
                      return LinearGradient(
                        colors: const [
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: stops,
                      ).createShader(bounds);
                    },
                    child: cards,
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.theme,
    required this.width,
    required this.selected,
    required this.onTap,
  });

  final AppTheme theme;
  final double width;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Preview the brightness the app is actually in, so light mode does not
    // show a wall of dark cards.
    final brightness = Theme.of(context).brightness;
    // Custom has no fixed tokens; preview with its swatch on a neutral bg.
    final ColorScheme preview = theme == AppTheme.custom
        ? (brightness == Brightness.dark
              ? const ColorScheme.dark()
              : const ColorScheme.light())
        : schemeFromTokens(tokensFor(theme, brightness), brightness);
    final (accent, accent2) = theme == AppTheme.custom
        ? theme.swatch
        : (preview.primary, preview.secondary);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          width: width,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: preview.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? accent : preview.outline,
              width: selected ? 2.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _dot(accent),
                  const SizedBox(width: 6),
                  _dot(accent2),
                  const Spacer(),
                  if (selected)
                    Icon(Icons.check_circle, size: 18, color: accent),
                ],
              ),
              const SizedBox(height: 10),
              Container(height: 8, width: 64, color: preview.onSurface),
              const SizedBox(height: 6),
              Container(height: 8, width: 44, color: preview.onSurfaceVariant),
              const Spacer(),
              Text(
                theme.label(context),
                style: TextStyle(color: preview.onSurface, fontSize: 12),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dot(Color c) => Container(
    width: 16,
    height: 16,
    decoration: BoxDecoration(color: c, shape: BoxShape.circle),
  );
}

/// Tile to pick a custom seed color; only meaningful when AppTheme.custom.
class CustomColorTile extends ConsumerWidget {
  const CustomColorTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorInt = ref.watch(customThemeColorProvider) ?? 0xFF7C7BFF;
    final color = Color(colorInt);
    return ListTile(
      title: Text(context.l10n.customColor),
      trailing: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Theme.of(context).colorScheme.outline),
        ),
      ),
      onTap: () async {
        final picked = await showColorPickerDialog(
          context,
          color,
          title: Text(context.l10n.customColor),
          pickersEnabled: const {ColorPickerType.wheel: true},
          enableShadesSelection: false,
        );
        if (!context.mounted) return;
        ref.read(customThemeColorProvider.notifier).update(picked.toARGB32());
      },
    );
  }
}
