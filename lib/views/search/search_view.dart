import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';

import '../../l10n/localization.dart';
import '../../widgets/app_bar_back_button.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/app_dropdown.dart';
import '../../widgets/app_input_button.dart';
import '../../models/search_params.dart';
import '../../models/search_option.dart';
import '../../services/shared_text_service.dart';
import '../../services/telemetry/telemetry_service.dart';
import '../../widgets/search_option_picker.dart';
import '../../viewmodels/search_viewmodel.dart';
import '../../viewmodels/settings_viewmodel.dart';
import '../../widgets/back_to_top_button.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/hadith_card.dart';

class SearchView extends StatefulWidget {
  final SharedText? sharedText;
  final int shareRevision;
  const SearchView({super.key, this.sharedText, this.shareRevision = 0});

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> with ScrollToTopMixin {
  static const _filterGap = 10.0;
  final _textController = TextEditingController();
  final _searchFocusNode = _SearchFocusNode();
  final _searchTapRegionGroupId = Object();
  final _excludedWordsController = TextEditingController();
  bool _readyForSharedText = false;
  String? _textAtFocus;

  @override
  void initState() {
    super.initState();
    initScrollController();
    scrollController.addListener(_loadNearEnd);
    _searchFocusNode.addListener(_onSearchFocusChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final vm = context.read<SearchViewModel>();
      await vm.init();
      if (!mounted) return;
      _readyForSharedText = true;
      _acceptSharedText(vm);
      _textController.text = vm.searchQuery;
      _excludedWordsController.text = vm.excludedWords;
    });
  }

  @override
  void didUpdateWidget(SearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_readyForSharedText &&
        widget.shareRevision != oldWidget.shareRevision) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final vm = context.read<SearchViewModel>();
        if (!_acceptSharedText(vm)) return;
        _textController.text = vm.searchQuery;
        _excludedWordsController.text = vm.excludedWords;
      });
    }
  }

  bool _acceptSharedText(SearchViewModel vm) {
    final sharedText = widget.sharedText;
    if (sharedText == null ||
        !vm.acceptSharedText(
          sharedText.text,
          widget.shareRevision,
          autoSearch: sharedText.autoSearch,
        )) {
      return false;
    }
    if (sharedText.autoSearch) {
      FocusScope.of(context).unfocus();
      hideBackToTopButton();
    }
    return true;
  }

  void _loadNearEnd() {
    final position = activeScrollPosition;
    if (position != null &&
        position.hasContentDimensions &&
        position.extentAfter < 500) {
      context.read<SearchViewModel>().loadMore();
    }
  }

  void _onSearchFocusChanged() {
    if (_searchFocusNode.hasFocus) {
      _textAtFocus = _textController.text;
    } else {
      _textAtFocus = null;
    }
  }

  @override
  void dispose() {
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _textController.dispose();
    _excludedWordsController.dispose();
    scrollController.removeListener(_loadNearEnd);
    disposeScrollController();
    super.dispose();
  }

  Future<void> _onSearch({bool savePrefs = true}) async {
    FocusScope.of(context).unfocus();
    final vm = context.read<SearchViewModel>();
    hideBackToTopButton();
    vm.closeAdvancedSearch();
    vm.setSearchQuery(_textController.text);
    if (savePrefs) unawaited(vm.saveAdvancedPrefs());
    await vm.search(_textController.text);

    if (vm.errorMessage == 'emptySearch' && mounted) {
      showAppSnackBar(
        context,
        SnackBar(
          content: Text(context.l10n.emptySearch),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      vm.clearError();
    }
    // Network/timeout errors are handled in _buildResults as inline messages
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<SearchViewModel>();
    final screenWidth = MediaQuery.of(context).size.width;

    return Scaffold(
      appBar: AppBar(
        leading: appBarBackButton(context),
        title: Text(
          context.l10n.search,
          style: const TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.bold,
            height: 1.1,
          ),
        ),
        actionsPadding: const EdgeInsetsDirectional.only(end: 10),
        actions: [
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: vm.activeFilters.isNotEmpty
                ? IconButton(
                    key: const ValueKey('active-filters-toggle'),
                    tooltip: vm.showActiveFilters
                        ? context.l10n.hideActiveFilters
                        : context.l10n.showActiveFilters,
                    onPressed: () =>
                        vm.setShowActiveFilters(!vm.showActiveFilters),
                    icon: Badge(
                      label: Text('${vm.activeFilters.length}'),
                      backgroundColor: Theme.of(
                        context,
                      ).colorScheme.surfaceContainer,
                      textColor: Theme.of(context).colorScheme.onSurface,
                      child: Icon(
                        vm.showActiveFilters
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                      ),
                    ),
                  )
                : const SizedBox.shrink(
                    key: ValueKey('active-filters-toggle-empty'),
                  ),
          ),
          TextButton.icon(
            onPressed: () async {
              final vm = context.read<SearchViewModel>();
              if (vm.isAdvancedSearchOpen) {
                // Closing the panel - check if settings changed
                final hasChanged = vm.hasSettingsChanged();
                unawaited(vm.saveAdvancedPrefs());
                vm.toggleAdvancedSearch();

                // If settings changed and there's a search query, re-search
                if (hasChanged && _textController.text.trim().isNotEmpty) {
                  await _onSearch(savePrefs: false);
                }
              } else {
                // Opening the panel
                vm.toggleAdvancedSearch();
              }
            },
            icon: const Icon(Icons.tune_rounded, size: 22),
            label: Text(context.l10n.filters, style: TextStyle(fontSize: 14)),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 48),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ],
      ),
      body: Center(
        child: Column(
          children: [
            _buildSearchBar(screenWidth),
            const SizedBox(height: _filterGap),
            Expanded(
              child: Stack(
                children: [
                  Column(
                    children: [
                      AnimatedSize(
                        key: const ValueKey('active-filters-transition'),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 300),
                        curve: Curves.easeInOutCubic,
                        alignment: Alignment.topCenter,
                        child:
                            vm.activeFilters.isNotEmpty && vm.showActiveFilters
                            ? Padding(
                                padding: const EdgeInsets.only(
                                  bottom: _filterGap,
                                ),
                                child: _buildActiveFilters(vm),
                              )
                            : const SizedBox(width: double.infinity, height: 0),
                      ),
                      if (vm.isAdvancedSearchOpen)
                        _buildAdvancedSearch(vm)
                      else if (vm.isLoading)
                        const Expanded(child: AppLoadingIndicator())
                      else
                        _buildResults(vm),
                    ],
                  ),
                  _buildSearchHistoryOverlay(
                    vm,
                    context.select<SettingsViewModel, bool>(
                      (settings) => settings.settings.showSearchHistory,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: buildBackToTopButton(),
    );
  }

  Widget _buildSearchBar(double screenWidth) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Expanded(
            child: ListenableBuilder(
              listenable: _textController,
              builder: (context, _) => TextField(
                autofocus: false,
                focusNode: _searchFocusNode,
                groupId: _searchTapRegionGroupId,
                onTap: _searchFocusNode.requestFocusFromTap,
                onTapAlwaysCalled: true,
                textInputAction: TextInputAction.search,
                controller: _textController,
                decoration: AppTheme.searchInputDecoration(context).copyWith(
                  hintText: context.l10n.searchHint,
                  constraints: const BoxConstraints(minHeight: 60),
                  suffixIcon: _textController.text.isEmpty
                      ? null
                      : TapRegion(
                          groupId: _searchTapRegionGroupId,
                          child: IconButton(
                            tooltip: context.l10n.clearSearch,
                            icon: const Icon(Icons.close_rounded, size: 20),
                            onPressed: () {
                              _textController.clear();
                              _textAtFocus = null;
                              context.read<SearchViewModel>().setSearchQuery(
                                '',
                              );
                            },
                          ),
                        ),
                ),
                style: const TextStyle(fontSize: 16),
                onChanged: (value) {
                  if (_textAtFocus != null && value != _textAtFocus) {
                    _textAtFocus = null;
                  }
                  context.read<SearchViewModel>().setSearchQuery(value);
                },
                onSubmitted: (_) => _onSearch(),
              ),
            ),
          ),
          const SizedBox(width: 10),
          ElevatedButton.icon(
            icon: const Icon(Icons.search_rounded, size: 30),
            label: Text(context.l10n.searchAction),
            onPressed: _onSearch,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(0, 60),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(30),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchHistoryOverlay(
    SearchViewModel vm,
    bool showSearchHistory,
  ) {
    if (!showSearchHistory) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: Listenable.merge([_searchFocusNode, _textController]),
      builder: (context, _) {
        if (!_searchFocusNode.hasFocus || vm.isAdvancedSearchOpen) {
          return const SizedBox.shrink();
        }
        final filterQuery =
            _textAtFocus != null && _textController.text == _textAtFocus
            ? ''
            : _textController.text;
        final history = vm.matchingSearchHistory(filterQuery);
        if (history.isEmpty) {
          return const SizedBox.shrink();
        }

        final colors = Theme.of(context).colorScheme;
        final animate = !MediaQuery.disableAnimationsOf(context);

        final panel = TapRegion(
          groupId: _searchTapRegionGroupId,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: Material(
                key: const ValueKey('search-history-panel'),
                color: colors.surfaceContainerHigh,
                elevation: 3,
                shadowColor: colors.shadow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        16,
                        6,
                        8,
                        2,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              context.l10n.recentSearches,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: vm.clearSearchHistory,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              minimumSize: const Size(0, 36),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              context.l10n.clearHistory,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: colors.outlineVariant),
                    Flexible(
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        shrinkWrap: true,
                        itemCount: history.length,
                        itemBuilder: (context, index) {
                          final query = history[index];
                          return InkWell(
                            onTap: () {
                              TelemetryService.event(
                                'search_history_selected',
                                {
                                  'position': index,
                                  'filtered': filterQuery.trim().isNotEmpty,
                                  'history_count': vm.searchHistory.length,
                                },
                              );
                              _textController.value = TextEditingValue(
                                text: query,
                                selection: TextSelection.collapsed(
                                  offset: query.length,
                                ),
                              );
                              _onSearch();
                            },
                            child: Padding(
                              padding: const EdgeInsetsDirectional.fromSTEB(
                                16,
                                2,
                                4,
                                2,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.history_rounded,
                                    size: 20,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      query,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        color: colors.onSurface,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: context.l10n.removeFromHistory,
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                      color: colors.onSurfaceVariant,
                                    ),
                                    onPressed: () =>
                                        vm.removeSearchHistoryItem(query),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        return Positioned.fill(
          child: Align(
            alignment: Alignment.topCenter,
            child: animate ? panel.animate().fadeIn(duration: 150.ms) : panel,
          ),
        );
      },
    );
  }

  Widget _buildAdvancedSearch(SearchViewModel vm) {
    return Expanded(
      child: SingleChildScrollView(
        child: Column(
          children: [
            const SizedBox(height: 15),
            Text(
              context.l10n.advancedSearch,
              style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 15),
            _buildFilterSwitch(
              title: context.l10n.rememberFilters,
              subtitle: context.l10n.rememberFiltersHelp,
              value: vm.saveAdvancedSettings,
              onChanged: vm.setSaveAdvancedSettings,
            ),
            _buildDropdownRow(
              context.l10n.searchMethod,
              vm.searchWay,
              vm.searchWays,
              (value) {
                if (value != null) vm.setSearchWay(value);
              },
              itemLabel: (value) => value.label(context.l10n),
              isDefault: vm.searchWay == SearchWay.defaultMethod,
            ),
            _buildCatalogField(SearchFilter.grade, vm),
            _buildDropdownRow(
              context.l10n.searchRange,
              vm.searchRange,
              vm.searchRanges,
              (value) {
                if (value != null) vm.setSearchRange(value);
              },
              itemLabel: (value) => value.label(context.l10n),
              isDefault: vm.searchRange == SearchRange.all,
            ),
            for (final filter in SearchFilter.values)
              if (filter != SearchFilter.grade) _buildCatalogField(filter, vm),
            _buildDropdownRow<bool>(
              context.l10n.specialistSearch,
              vm.specialist,
              const [false, true],
              (value) {
                if (value != null) vm.setSpecialist(value);
              },
              itemLabel: (value) =>
                  value ? context.l10n.enabled : context.l10n.disabled,
              isDefault: !vm.specialist,
            ),
            _buildExcludedWordsField(vm),
            const SizedBox(height: 20),
          ],
        ),
      ),
    ).animate().fade(duration: 200.ms);
  }

  Future<void> _clearFilters(SearchViewModel vm) async {
    vm.resetFilters();
    _excludedWordsController.clear();
    unawaited(vm.saveAdvancedPrefs());
    if (mounted && _textController.text.trim().isNotEmpty) {
      await _onSearch(savePrefs: false);
    }
  }

  Widget _buildActiveFilters(SearchViewModel vm) => SizedBox(
    key: const ValueKey('active-filters-row'),
    height: 48,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      children: [
        TextButton(
          onPressed: () => _clearFilters(vm),
          child: Text(context.l10n.clearFilters),
        ),
        ...vm
            .localizedActiveFilters(context.l10n)
            .map(
              (label) => Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Chip(label: Text(label)),
              ),
            ),
      ],
    ),
  );

  TextStyle? _filterLabelStyle(bool active) =>
      active ? TextStyle(color: Theme.of(context).colorScheme.primary) : null;

  bool _isCatalogCustomized(SearchFilter filter, SearchViewModel vm) =>
      vm.excludedOptions(filter).isNotEmpty ||
      vm.selectedOptions(filter).any((option) => option.apiCode != '0');

  Widget _customizedIndicator() => Icon(
    Icons.circle_rounded,
    key: const Key('filter-customized-indicator'),
    size: 8,
    color: Theme.of(context).colorScheme.primary,
  );

  Widget _filterLabel(String text, bool customized) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: text),
        if (customized)
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 6),
              child: _customizedIndicator(),
            ),
          ),
      ],
    ),
    overflow: TextOverflow.ellipsis,
  );

  Widget _buildCatalogField(SearchFilter filter, SearchViewModel vm) {
    final customized = _isCatalogCustomized(filter, vm);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: AppInputButton(
        onTap: () async {
          FocusScope.of(context).unfocus();
          await showSearchOptionPicker(
            context,
            filter: filter,
            loadOptions: () => vm.loadFilterOptions(filter),
            selected: vm.selectedOptions(filter),
            excluded: vm.excludedOptions(filter),
            onChanged: (value, excluded) {
              vm.setSelectedOptions(filter, value, excluded: excluded);
              unawaited(vm.saveAdvancedPrefs());
            },
          );
          if (!mounted) return;
          // Prevent focus restoration to the search bar when the sheet pops.
          FocusScope.of(context).unfocus();
          unawaited(vm.saveAdvancedPrefs());
        },
        decoration: InputDecoration(
          label: _filterLabel(filter.label(context.l10n), customized),
          labelStyle: _filterLabelStyle(customized),
          floatingLabelStyle: _filterLabelStyle(customized),
          suffixIcon: Icon(
            filter == SearchFilter.grade
                ? Icons.expand_more_rounded
                : Icons.search_rounded,
          ),
        ),
        child: Text(
          vm.selectionLabel(filter, context.l10n),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  Widget _buildDropdownRow<T>(
    String label,
    T value,
    List<T> items,
    void Function(T?) onChanged, {
    required String Function(T) itemLabel,
    required bool isDefault,
  }) {
    final customized = !isDefault;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: AppDropdown<T>(
        title: label,
        key: ValueKey('$label:$value'),
        value: value,
        decoration: InputDecoration(
          label: _filterLabel(label, customized),
          labelStyle: _filterLabelStyle(customized),
          floatingLabelStyle: _filterLabelStyle(customized),
        ),
        onChanged: onChanged,
        items: items
            .map(
              (item) => DropdownMenuItem(
                value: item,
                child: Text(itemLabel(item), overflow: TextOverflow.ellipsis),
              ),
            )
            .toList(),
      ),
    );
  }

  Widget _buildExcludedWordsField(SearchViewModel vm) {
    final customized = vm.excludedWords.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: TextField(
        controller: _excludedWordsController,
        decoration: InputDecoration(
          label: _filterLabel(context.l10n.excludeWordsHint, customized),
          hintText: context.l10n.excludeWordsPlaceholder,
          labelStyle: _filterLabelStyle(customized),
          floatingLabelStyle: _filterLabelStyle(customized),
        ),
        onChanged: vm.setExcludedWords,
      ),
    );
  }

  Widget _buildFilterSwitch({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Material(
        type: MaterialType.transparency,
        child: SwitchListTile.adaptive(
          value: value,
          onChanged: onChanged,
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          tileColor: colors.surfaceContainerHigh,
          title: Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            subtitle,
            style: TextStyle(
              fontSize: 13,
              height: 1.3,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResults(SearchViewModel vm) {
    // Show error states inline
    if (vm.errorMessage != null && vm.errorMessage != 'emptySearch') {
      IconData icon;
      String title;

      final hasNoResults = vm.errorMessage == 'noResults';
      if (hasNoResults) {
        icon = Icons.search_off_rounded;
        title = context.l10n.noResults;
      } else if (vm.errorMessage!.contains('خطأ بالإتصال')) {
        icon = Icons.wifi_off_rounded;
        title = context.l10n.connectionError;
      } else if (vm.errorMessage!.contains('نفذ الوقت')) {
        icon = Icons.timer_off_rounded;
        title = context.l10n.timeout;
      } else {
        icon = Icons.error_outline_rounded;
        title = localizedError(vm.errorMessage!, context.l10n);
      }

      return Expanded(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Icon(
                  icon,
                  size: 100,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                if (hasNoResults && vm.submittedQueryHasNonArabicLetters) ...[
                  const SizedBox(height: 10),
                  Text(
                    context.l10n.arabicOnlySearchNotice,
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 20),
                ElevatedButton.icon(
                  onPressed: () => _onSearch(),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(context.l10n.retry),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 30,
                      vertical: 15,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (vm.isEmpty) {
      return Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: TweenAnimationBuilder<double>(
                  key: const ValueKey('search-placeholder-fade'),
                  tween: Tween(
                    begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0,
                    end: 1,
                  ),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 700),
                  curve: Curves.easeOutCubic,
                  builder: (context, opacity, child) =>
                      Opacity(opacity: opacity, child: child),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 100,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      Text(
                        context.l10n.searchEmpty,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 20,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Expanded(
      child: Column(
        children: [
          Expanded(
            child: ListView.builder(
              key: PageStorageKey<String>(
                'search-results-${vm.resultRevision}',
              ),
              controller: scrollController,
              itemCount: vm.results.length + (vm.isLoadingMore ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == vm.results.length) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: AppLoadingIndicator(padding: EdgeInsets.zero),
                    ),
                  );
                }

                final hadith = vm.results[index];
                return HadithCard(
                  key: PageStorageKey<String>('search-hadith-${hadith.id}'),
                  hadith: hadith,
                  margin: index == 0
                      ? const EdgeInsets.fromLTRB(10, 0, 10, 10)
                      : const EdgeInsets.all(10),
                  isFavourite: vm.isFavourite(hadith.id),
                  onFavouriteToggle: () async {
                    final error = await vm.toggleFavourite(hadith);
                    if (error != null && context.mounted) {
                      showAppSnackBar(
                        context,
                        SnackBar(
                          content: Text(localizedError(error, context.l10n)),
                          duration: const Duration(seconds: 2),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                );
              },
            ).animate().fade(duration: 200.ms),
          ),
        ],
      ),
    );
  }
}

class _SearchFocusNode extends FocusNode {
  _SearchFocusNode() : super(skipTraversal: true);

  bool _handlingTap = false;

  @override
  bool get canRequestFocus =>
      super.canRequestFocus && (hasFocus || _handlingTap);

  void requestFocusFromTap() {
    _handlingTap = true;
    try {
      requestFocus();
    } finally {
      _handlingTap = false;
    }
  }
}
