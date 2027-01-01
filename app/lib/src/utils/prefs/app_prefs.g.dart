// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_prefs.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Cover grid tile width in logical pixels, clamped to 100..400.

@ProviderFor(CoverWidth)
final coverWidthProvider = CoverWidthProvider._();

/// Cover grid tile width in logical pixels, clamped to 100..400.
final class CoverWidthProvider extends $NotifierProvider<CoverWidth, int> {
  /// Cover grid tile width in logical pixels, clamped to 100..400.
  CoverWidthProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'coverWidthProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$coverWidthHash();

  @$internal
  @override
  CoverWidth create() => CoverWidth();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(int value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<int>(value),
    );
  }
}

String _$coverWidthHash() => r'8bda59ad9e39969548a9ccb92a65b7f0e620e381';

/// Cover grid tile width in logical pixels, clamped to 100..400.

abstract class _$CoverWidth extends $Notifier<int> {
  int build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<int, int>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<int, int>,
              int,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Library sort order. Stored as the enum index; out-of-range reads fall back
/// to [keys.SortField.added].

@ProviderFor(SortField)
final sortFieldProvider = SortFieldProvider._();

/// Library sort order. Stored as the enum index; out-of-range reads fall back
/// to [keys.SortField.added].
final class SortFieldProvider
    extends $NotifierProvider<SortField, keys.SortField> {
  /// Library sort order. Stored as the enum index; out-of-range reads fall back
  /// to [keys.SortField.added].
  SortFieldProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sortFieldProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sortFieldHash();

  @$internal
  @override
  SortField create() => SortField();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(keys.SortField value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<keys.SortField>(value),
    );
  }
}

String _$sortFieldHash() => r'd5df6d2c5e19f6934b5cf31ac645e734910acd0d';

/// Library sort order. Stored as the enum index; out-of-range reads fall back
/// to [keys.SortField.added].

abstract class _$SortField extends $Notifier<keys.SortField> {
  keys.SortField build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<keys.SortField, keys.SortField>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<keys.SortField, keys.SortField>,
              keys.SortField,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// False sorts descending.

@ProviderFor(SortAscending)
final sortAscendingProvider = SortAscendingProvider._();

/// False sorts descending.
final class SortAscendingProvider
    extends $NotifierProvider<SortAscending, bool> {
  /// False sorts descending.
  SortAscendingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'sortAscendingProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$sortAscendingHash();

  @$internal
  @override
  SortAscending create() => SortAscending();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$sortAscendingHash() => r'a04312eb0a6b5cda524a9f2155a1b79c4a2c2ea3';

/// False sorts descending.

abstract class _$SortAscending extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(FavouritesOnly)
final favouritesOnlyProvider = FavouritesOnlyProvider._();

final class FavouritesOnlyProvider
    extends $NotifierProvider<FavouritesOnly, bool> {
  FavouritesOnlyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'favouritesOnlyProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$favouritesOnlyHash();

  @$internal
  @override
  FavouritesOnly create() => FavouritesOnly();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$favouritesOnlyHash() => r'180acb92a021fb52411791937b4afc0d1afb5e7f';

abstract class _$FavouritesOnly extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Adult filter; stored as the enum index, out-of-range reads fall back to
/// [keys.AdultFilter.all].

@ProviderFor(AdultFilter)
final adultFilterProvider = AdultFilterProvider._();

/// Adult filter; stored as the enum index, out-of-range reads fall back to
/// [keys.AdultFilter.all].
final class AdultFilterProvider
    extends $NotifierProvider<AdultFilter, keys.AdultFilter> {
  /// Adult filter; stored as the enum index, out-of-range reads fall back to
  /// [keys.AdultFilter.all].
  AdultFilterProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'adultFilterProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$adultFilterHash();

  @$internal
  @override
  AdultFilter create() => AdultFilter();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(keys.AdultFilter value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<keys.AdultFilter>(value),
    );
  }
}

String _$adultFilterHash() => r'c8d997f5e490a8a40886af14624fad610499440c';

/// Adult filter; stored as the enum index, out-of-range reads fall back to
/// [keys.AdultFilter.all].

abstract class _$AdultFilter extends $Notifier<keys.AdultFilter> {
  keys.AdultFilter build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<keys.AdultFilter, keys.AdultFilter>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<keys.AdultFilter, keys.AdultFilter>,
              keys.AdultFilter,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Installed filter, stored by enum name (`all`, `installed`, `notInstalled`).

@ProviderFor(InstalledFilterPref)
final installedFilterPrefProvider = InstalledFilterPrefProvider._();

/// Installed filter, stored by enum name (`all`, `installed`, `notInstalled`).
final class InstalledFilterPrefProvider
    extends $NotifierProvider<InstalledFilterPref, keys.InstalledFilter> {
  /// Installed filter, stored by enum name (`all`, `installed`, `notInstalled`).
  InstalledFilterPrefProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'installedFilterPrefProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$installedFilterPrefHash();

  @$internal
  @override
  InstalledFilterPref create() => InstalledFilterPref();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(keys.InstalledFilter value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<keys.InstalledFilter>(value),
    );
  }
}

String _$installedFilterPrefHash() =>
    r'811bd3f898e13d40e54b92bc4e7357caaf7c2366';

/// Installed filter, stored by enum name (`all`, `installed`, `notInstalled`).

abstract class _$InstalledFilterPref extends $Notifier<keys.InstalledFilter> {
  keys.InstalledFilter build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<keys.InstalledFilter, keys.InstalledFilter>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<keys.InstalledFilter, keys.InstalledFilter>,
              keys.InstalledFilter,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Play statuses included in the library filter (any-of). Empty means no
/// include filter. Keys are `none`, `playing`, `finished`, `stalled`, `dropped`.

@ProviderFor(StatusInclude)
final statusIncludeProvider = StatusIncludeProvider._();

/// Play statuses included in the library filter (any-of). Empty means no
/// include filter. Keys are `none`, `playing`, `finished`, `stalled`, `dropped`.
final class StatusIncludeProvider
    extends $NotifierProvider<StatusInclude, List<String>> {
  /// Play statuses included in the library filter (any-of). Empty means no
  /// include filter. Keys are `none`, `playing`, `finished`, `stalled`, `dropped`.
  StatusIncludeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'statusIncludeProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$statusIncludeHash();

  @$internal
  @override
  StatusInclude create() => StatusInclude();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$statusIncludeHash() => r'606c813b8f2b2cde8373b88372b685d495c56035';

/// Play statuses included in the library filter (any-of). Empty means no
/// include filter. Keys are `none`, `playing`, `finished`, `stalled`, `dropped`.

abstract class _$StatusInclude extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Play statuses excluded from the library filter (exclude wins over include).

@ProviderFor(StatusExclude)
final statusExcludeProvider = StatusExcludeProvider._();

/// Play statuses excluded from the library filter (exclude wins over include).
final class StatusExcludeProvider
    extends $NotifierProvider<StatusExclude, List<String>> {
  /// Play statuses excluded from the library filter (exclude wins over include).
  StatusExcludeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'statusExcludeProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$statusExcludeHash();

  @$internal
  @override
  StatusExclude create() => StatusExclude();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$statusExcludeHash() => r'8b920dc7c49ddec3af7c9541bcaa48aeef62bdb7';

/// Play statuses excluded from the library filter (exclude wins over include).

abstract class _$StatusExclude extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Tags the library is filtered to; a game matches when it carries any of
/// them. Empty means no include filter.

@ProviderFor(TagInclude)
final tagIncludeProvider = TagIncludeProvider._();

/// Tags the library is filtered to; a game matches when it carries any of
/// them. Empty means no include filter.
final class TagIncludeProvider
    extends $NotifierProvider<TagInclude, List<String>> {
  /// Tags the library is filtered to; a game matches when it carries any of
  /// them. Empty means no include filter.
  TagIncludeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tagIncludeProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tagIncludeHash();

  @$internal
  @override
  TagInclude create() => TagInclude();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$tagIncludeHash() => r'8ffac47819e715b7cfd20ec50f4bcdf5c14e2492';

/// Tags the library is filtered to; a game matches when it carries any of
/// them. Empty means no include filter.

abstract class _$TagInclude extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Tags that remove a game from the library even when it matches an include
/// tag. A tag is never in both lists.

@ProviderFor(TagExclude)
final tagExcludeProvider = TagExcludeProvider._();

/// Tags that remove a game from the library even when it matches an include
/// tag. A tag is never in both lists.
final class TagExcludeProvider
    extends $NotifierProvider<TagExclude, List<String>> {
  /// Tags that remove a game from the library even when it matches an include
  /// tag. A tag is never in both lists.
  TagExcludeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'tagExcludeProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$tagExcludeHash();

  @$internal
  @override
  TagExclude create() => TagExclude();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<String>>(value),
    );
  }
}

String _$tagExcludeHash() => r'6d71509f23525168b85d88835ef6c1eb075da41b';

/// Tags that remove a game from the library even when it matches an include
/// tag. A tag is never in both lists.

abstract class _$TagExclude extends $Notifier<List<String>> {
  List<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<List<String>, List<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<List<String>, List<String>>,
              List<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Default Wine/Proton prefix for games.

@ProviderFor(LaunchPrefix)
final launchPrefixProvider = LaunchPrefixProvider._();

/// Default Wine/Proton prefix for games.
final class LaunchPrefixProvider
    extends $NotifierProvider<LaunchPrefix, String> {
  /// Default Wine/Proton prefix for games.
  LaunchPrefixProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launchPrefixProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launchPrefixHash();

  @$internal
  @override
  LaunchPrefix create() => LaunchPrefix();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$launchPrefixHash() => r'8a7c03e64dbd282e1108a1c02e83cd58cdb6de30';

/// Default Wine/Proton prefix for games.

abstract class _$LaunchPrefix extends $Notifier<String> {
  String build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Default Proton runner override; null means umu's default.

@ProviderFor(LaunchRunner)
final launchRunnerProvider = LaunchRunnerProvider._();

/// Default Proton runner override; null means umu's default.
final class LaunchRunnerProvider
    extends $NotifierProvider<LaunchRunner, String?> {
  /// Default Proton runner override; null means umu's default.
  LaunchRunnerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launchRunnerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launchRunnerHash();

  @$internal
  @override
  LaunchRunner create() => LaunchRunner();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$launchRunnerHash() => r'55cec9eef11589afbac25570a8c52ba6e4002c92';

/// Default Proton runner override; null means umu's default.

abstract class _$LaunchRunner extends $Notifier<String?> {
  String? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String?, String?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String?, String?>,
              String?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Default locale for launched games.

@ProviderFor(LaunchLocale)
final launchLocaleProvider = LaunchLocaleProvider._();

/// Default locale for launched games.
final class LaunchLocaleProvider
    extends $NotifierProvider<LaunchLocale, String> {
  /// Default locale for launched games.
  LaunchLocaleProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launchLocaleProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launchLocaleHash();

  @$internal
  @override
  LaunchLocale create() => LaunchLocale();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$launchLocaleHash() => r'2a5a3e48beb99e36da04a33c1745211cd040b5fa';

/// Default locale for launched games.

abstract class _$LaunchLocale extends $Notifier<String> {
  String build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Default UMU game id for launched games.

@ProviderFor(LaunchUmuGameId)
final launchUmuGameIdProvider = LaunchUmuGameIdProvider._();

/// Default UMU game id for launched games.
final class LaunchUmuGameIdProvider
    extends $NotifierProvider<LaunchUmuGameId, String> {
  /// Default UMU game id for launched games.
  LaunchUmuGameIdProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'launchUmuGameIdProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$launchUmuGameIdHash();

  @$internal
  @override
  LaunchUmuGameId create() => LaunchUmuGameId();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$launchUmuGameIdHash() => r'97d5d0fad52354fdbcecc674b3dc0a327adb9234';

/// Default UMU game id for launched games.

abstract class _$LaunchUmuGameId extends $Notifier<String> {
  String build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// SteamGridDB API key, user-supplied. Empty means the source is off.

@ProviderFor(SteamGridDbKey)
final steamGridDbKeyProvider = SteamGridDbKeyProvider._();

/// SteamGridDB API key, user-supplied. Empty means the source is off.
final class SteamGridDbKeyProvider
    extends $NotifierProvider<SteamGridDbKey, String> {
  /// SteamGridDB API key, user-supplied. Empty means the source is off.
  SteamGridDbKeyProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'steamGridDbKeyProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$steamGridDbKeyHash();

  @$internal
  @override
  SteamGridDbKey create() => SteamGridDbKey();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$steamGridDbKeyHash() => r'18684dedf18e948deca7b701a74a8558b1cbffd4';

/// SteamGridDB API key, user-supplied. Empty means the source is off.

abstract class _$SteamGridDbKey extends $Notifier<String> {
  String build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Info tab sections shown on the details panel. Stored as a string list, a
/// missing key or any unknown entry means every field is shown.

@ProviderFor(DetailFields)
final detailFieldsProvider = DetailFieldsProvider._();

/// Info tab sections shown on the details panel. Stored as a string list, a
/// missing key or any unknown entry means every field is shown.
final class DetailFieldsProvider
    extends $NotifierProvider<DetailFields, Set<String>> {
  /// Info tab sections shown on the details panel. Stored as a string list, a
  /// missing key or any unknown entry means every field is shown.
  DetailFieldsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'detailFieldsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$detailFieldsHash();

  @$internal
  @override
  DetailFields create() => DetailFields();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$detailFieldsHash() => r'307d6bc5a0bdbb75b63efa8bc83960b14a773a78';

/// Info tab sections shown on the details panel. Stored as a string list, a
/// missing key or any unknown entry means every field is shown.

abstract class _$DetailFields extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Suggestion keys the grouping notice was dismissed with. The notice hides
/// while the current suggestion keys equal these; any change shows it again.
/// Stored as a string list; a missing key means it was never dismissed.

@ProviderFor(DismissedSuggestionNotice)
final dismissedSuggestionNoticeProvider = DismissedSuggestionNoticeProvider._();

/// Suggestion keys the grouping notice was dismissed with. The notice hides
/// while the current suggestion keys equal these; any change shows it again.
/// Stored as a string list; a missing key means it was never dismissed.
final class DismissedSuggestionNoticeProvider
    extends $NotifierProvider<DismissedSuggestionNotice, Set<String>> {
  /// Suggestion keys the grouping notice was dismissed with. The notice hides
  /// while the current suggestion keys equal these; any change shows it again.
  /// Stored as a string list; a missing key means it was never dismissed.
  DismissedSuggestionNoticeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dismissedSuggestionNoticeProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dismissedSuggestionNoticeHash();

  @$internal
  @override
  DismissedSuggestionNotice create() => DismissedSuggestionNotice();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$dismissedSuggestionNoticeHash() =>
    r'ce78dc8a2519f26ece9856df7cc1496cc4a75fe4';

/// Suggestion keys the grouping notice was dismissed with. The notice hides
/// while the current suggestion keys equal these; any change shows it again.
/// Stored as a string list; a missing key means it was never dismissed.

abstract class _$DismissedSuggestionNotice extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether Tsumige checks GitHub releases for a newer version on launch.

@ProviderFor(CheckForUpdatesOnLaunch)
final checkForUpdatesOnLaunchProvider = CheckForUpdatesOnLaunchProvider._();

/// Whether Tsumige checks GitHub releases for a newer version on launch.
final class CheckForUpdatesOnLaunchProvider
    extends $NotifierProvider<CheckForUpdatesOnLaunch, bool> {
  /// Whether Tsumige checks GitHub releases for a newer version on launch.
  CheckForUpdatesOnLaunchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'checkForUpdatesOnLaunchProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$checkForUpdatesOnLaunchHash();

  @$internal
  @override
  CheckForUpdatesOnLaunch create() => CheckForUpdatesOnLaunch();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$checkForUpdatesOnLaunchHash() =>
    r'bad79493191ae743da8050b9a8b2a9cd9c58bd23';

/// Whether Tsumige checks GitHub releases for a newer version on launch.

abstract class _$CheckForUpdatesOnLaunch extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(RemotePlayEnabled)
final remotePlayEnabledProvider = RemotePlayEnabledProvider._();

final class RemotePlayEnabledProvider
    extends $NotifierProvider<RemotePlayEnabled, bool> {
  RemotePlayEnabledProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'remotePlayEnabledProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$remotePlayEnabledHash();

  @$internal
  @override
  RemotePlayEnabled create() => RemotePlayEnabled();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$remotePlayEnabledHash() => r'472013468ab7b722bd15322661602a10bfefda0e';

abstract class _$RemotePlayEnabled extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(MinimizeToTray)
final minimizeToTrayProvider = MinimizeToTrayProvider._();

final class MinimizeToTrayProvider
    extends $NotifierProvider<MinimizeToTray, bool> {
  MinimizeToTrayProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'minimizeToTrayProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$minimizeToTrayHash();

  @$internal
  @override
  MinimizeToTray create() => MinimizeToTray();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$minimizeToTrayHash() => r'3975f67f163bfd93a9def13fc2b6ce4f9bb6d4e0';

abstract class _$MinimizeToTray extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(RunAtStartup)
final runAtStartupProvider = RunAtStartupProvider._();

final class RunAtStartupProvider extends $NotifierProvider<RunAtStartup, bool> {
  RunAtStartupProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'runAtStartupProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$runAtStartupHash();

  @$internal
  @override
  RunAtStartup create() => RunAtStartup();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$runAtStartupHash() => r'44b5d4f3fcc3bc42a14610554cb87c7ed829831e';

abstract class _$RunAtStartup extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Version string the user chose to skip from launch update prompts.

@ProviderFor(DismissedUpdateVersion)
final dismissedUpdateVersionProvider = DismissedUpdateVersionProvider._();

/// Version string the user chose to skip from launch update prompts.
final class DismissedUpdateVersionProvider
    extends $NotifierProvider<DismissedUpdateVersion, String?> {
  /// Version string the user chose to skip from launch update prompts.
  DismissedUpdateVersionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'dismissedUpdateVersionProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$dismissedUpdateVersionHash();

  @$internal
  @override
  DismissedUpdateVersion create() => DismissedUpdateVersion();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }
}

String _$dismissedUpdateVersionHash() =>
    r'ab9fa488562aaa26d0e1cf1ed66037d8854d69d2';

/// Version string the user chose to skip from launch update prompts.

abstract class _$DismissedUpdateVersion extends $Notifier<String?> {
  String? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String?, String?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String?, String?>,
              String?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
