// Copyright (c) 2026 Aaron Bamblett
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../link/link_models.dart';
import 'library_preferences.dart';
import 'library_query.dart';

Future<void> showFilterSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => const _FilterSheet(),
  );
}

class _FilterSheet extends ConsumerStatefulWidget {
  const _FilterSheet();

  @override
  ConsumerState<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends ConsumerState<_FilterSheet> {
  static const _vndbListLimit = 40;

  late final DraggableScrollableController _sheet =
      DraggableScrollableController();
  late final FocusNode _searchFocus = FocusNode();
  final _tagsKey = GlobalKey();
  var _search = '';

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(_growOnFocus);
  }

  void _growOnFocus() {
    if (!_searchFocus.hasFocus) return;
    _sheet.animateTo(
      1,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted || !_searchFocus.hasFocus) return;
      final target = _tagsKey.currentContext;
      if (target == null || !target.mounted) return;
      await Scrollable.ensureVisible(
        target,
        alignment: 0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _searchFocus.removeListener(_growOnFocus);
    _searchFocus.dispose();
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      controller: _sheet,
      builder: (context, scrollController) =>
          _content(context, scrollController),
    );
  }

  Widget _content(BuildContext context, ScrollController scrollController) {
    final ref = this.ref;
    final query = watchQuery(ref);
    final count = activeFilterCount(query);
    final games = watchLibrary(ref).library?.games ?? const <LinkGame>[];
    final vndbTags = watchLibrary(ref).library?.vndbTags ?? const <(String, int)>[];
    final needle = _search.trim().toLowerCase();
    final ownTags = [
      for (final tag in allTags(games))
        if (needle.isEmpty || tag.toLowerCase().contains(needle)) tag,
    ];
    final matchingVndb = [
      for (final tag in vndbTags)
        if (needle.isEmpty || tag.$1.toLowerCase().contains(needle)) tag,
    ];
    final shownVndb = needle.isEmpty
        ? matchingVndb.take(_vndbListLimit).toList()
        : matchingVndb;
    return SafeArea(
      top: true,
      bottom: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          children: [
            SizedBox(
              height: 48,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Filter',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (count > 0)
                    TextButton(
                      onPressed: () => clearAllFilters(ref),
                      child: const Text('Clear all'),
                    ),
                ],
                ),
              ),
            ),
            Expanded(
              child: CustomScrollView(
                key: const ValueKey('filterSheetScroll'),
                controller: scrollController,
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                      child: _SegmentRow(
                        labels: const ['All', 'Favourites'],
                        selected: query.favouritesOnly ? 1 : 0,
                        onSelected: (index) =>
                            setFavouritesOnly(ref, index == 1),
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: _Divider()),
                  SliverToBoxAdapter(
                    child: _Section(
                      title: 'Installed',
                      child: _SegmentRow(
                        labels: const ['All', 'Installed', 'Not installed'],
                        selected: query.installed.index,
                        onSelected: (index) => setInstalledFilter(
                          ref,
                          InstalledFilter.values[index],
                        ),
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: _Divider()),
                  SliverToBoxAdapter(
                    child: _Section(
                      title: 'Status',
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final row in statusFilterRows)
                            _OptionRow(
                              label: row.rowLabel,
                              state: _optionState(
                                row.key,
                                query.includeStatuses,
                                query.excludeStatuses,
                              ),
                              onTap: () => cycleStatus(ref, row.key),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: _Divider()),
                  SliverToBoxAdapter(
                    child: _Section(
                      title: 'Adult',
                      child: _SegmentRow(
                        labels: const [
                          'All games',
                          'Hide adult',
                          'Adult only',
                        ],
                        selected: query.adult.index,
                        onSelected: (index) =>
                            setAdultFilter(ref, AdultFilter.values[index]),
                      ),
                    ),
                  ),
                  if (query.developer != null) ...[
                    const SliverToBoxAdapter(child: _Divider()),
                    SliverToBoxAdapter(
                      child: _Section(
                        title: 'Developer',
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FilterRemoveChip(
                            label: query.developer!,
                            onRemove: () =>
                                setDeveloperFilter(ref, null),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SliverToBoxAdapter(child: _Divider()),
                  SliverToBoxAdapter(
                    key: _tagsKey,
                    child: _Section(
                      title: 'Tags',
                      child: _SearchBox(
                        focusNode: _searchFocus,
                        onChanged: (text) =>
                            setState(() => _search = text),
                      ),
                    ),
                  ),
                  SliverList.builder(
                    itemCount: ownTags.length,
                    itemBuilder: (context, index) {
                      final tag = ownTags[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _OptionRow(
                          label: tag,
                          state: _optionState(
                            tag,
                            query.includeTags,
                            query.excludeTags,
                          ),
                          onTap: () => cycleTag(ref, tag),
                        ),
                      );
                    },
                  ),
                  if (shownVndb.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(26, 12, 16, 4),
                        child: Text(
                          'VNDB tags',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  SliverList.builder(
                    itemCount: shownVndb.length,
                    itemBuilder: (context, index) {
                      final tag = shownVndb[index];
                      final value = vndbTagFilter(tag.$1);
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _OptionRow(
                          label: tag.$1,
                          count: tag.$2,
                          state: _optionState(
                            value,
                            query.includeTags,
                            query.excludeTags,
                          ),
                          onTap: () => cycleTag(ref, value),
                        ),
                      );
                    },
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FilterRemoveChip extends StatelessWidget {
  const FilterRemoveChip({
    super.key,
    required this.label,
    required this.onRemove,
    this.icon,
    this.iconColor,
  });

  final String label;
  final VoidCallback onRemove;
  final IconData? icon;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      alignment: Alignment.centerRight,
      children: [
        Container(
          height: 32,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: scheme.outlineVariant),
          ),
          padding: const EdgeInsets.only(left: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 14,
                  color: iconColor ?? scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
              ],
              Text(label, style: const TextStyle(fontSize: 12.5)),
              const SizedBox(width: 4),
              const SizedBox(width: 48, height: 32),
            ],
          ),
        ),
        SizedBox(
          width: 48,
          height: 48,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onRemove,
            child: Center(
              child: Icon(
                Icons.close_rounded,
                size: 14,
                color: scheme.onSurfaceVariant,
                semanticLabel: 'Remove $label',
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
      child: Divider(
        height: 1,
        thickness: 1,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
    );
  }
}

class _SegmentRow extends StatelessWidget {
  const _SegmentRow({
    required this.labels,
    required this.selected,
    required this.onSelected,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(7),
                onTap: () => onSelected(i),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == selected ? scheme.primaryContainer : null,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      labels[i],
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: i == selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: i == selected
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

enum _OptionState { off, include, exclude }

_OptionState _optionState(
  String tag,
  List<String> include,
  List<String> exclude,
) {
  final lower = tag.toLowerCase();
  if (exclude.any((t) => t.toLowerCase() == lower)) return _OptionState.exclude;
  if (include.any((t) => t.toLowerCase() == lower)) return _OptionState.include;
  return _OptionState.off;
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.state,
    required this.onTap,
    this.count,
  });

  final String label;
  final _OptionState state;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (state) {
      _OptionState.off => Icon(
        Icons.check_box_outline_blank_rounded,
        size: 18,
        color: Theme.of(context).unselectedWidgetColor,
      ),
      _OptionState.include => Icon(
        Icons.check_box_rounded,
        size: 18,
        color: scheme.primary,
      ),
      _OptionState.exclude => Icon(
        Icons.disabled_by_default_rounded,
        size: 18,
        color: scheme.error,
      ),
    };
    final labelColor = switch (state) {
      _OptionState.off => scheme.onSurface,
      _OptionState.include => scheme.primary,
      _OptionState.exclude => scheme.error,
    };
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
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
      ),
    );
  }
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.onChanged, required this.focusNode});

  final ValueChanged<String> onChanged;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.only(left: 14, right: 6),
      child: Row(
        children: [
          Icon(
            FluentIcons.search_20_regular,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              focusNode: focusNode,
              onChanged: onChanged,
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
    );
  }
}
