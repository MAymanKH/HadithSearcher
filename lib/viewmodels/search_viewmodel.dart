import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/localization.dart';
import '../l10n/app_localizations_ar.dart';
import '../models/hadith.dart';
import '../models/search_params.dart';
import '../models/search_option.dart';
import '../services/api_service.dart';
import '../services/filter_catalog_service.dart';
import '../services/database_service.dart';
import '../services/favourite_details_service.dart';
import '../services/telemetry/telemetry_service.dart';

/// ViewModel for hadith search functionality.
class SearchViewModel extends ChangeNotifier {
  static const int maxSearchHistory = 20;
  static const int _maxEmptyExclusionPages = 10;
  static const String _searchHistoryKey = 'searchHistory';
  static final _arabicDiacritics = RegExp(r'[\u064B-\u065F\u0670\u0640]');
  static final _arabicAlef = RegExp(r'[أإآ]');
  static final _nonArabicLetter = RegExp(
    r'(?!\p{Script_Extensions=Arabic})\p{L}',
    unicode: true,
  );

  SearchViewModel() {
    _db.addListener(_refreshFavouriteIds);
  }

  final ApiService _api = ApiService();
  final DatabaseService _db = DatabaseService();

  // Search state
  List<Hadith> _results = [];
  Set<String> _favouriteIds = {};
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _hasMoreResults = true;
  String? _errorMessage;
  SearchParams? _currentParams;
  int _searchGeneration = 0;
  int _lastShareRevision = 0;
  Future<void>? _advancedPrefsInitialization;
  Future<void>? _savingAdvancedPrefs;
  bool _advancedPrefsDirty = false;
  Future<void>? _savingSearchHistory;
  bool _searchHistoryDirty = false;
  List<String> _searchHistory = [];
  SharedPreferences? _preferences;
  bool _disposed = false;
  final _catalogs = FilterCatalogService();
  Future<void>? _catalogPreload;
  bool _catalogPreloadStarted = false;
  List<SearchWay> _searchWays = [];
  List<SearchRange> _searchRanges = [];

  List<SearchWay> get searchWays => [
    if (!_searchWays.contains(_searchWay)) _searchWay,
    ..._searchWays,
  ];
  List<SearchRange> get searchRanges => [
    if (!_searchRanges.contains(_searchRange)) _searchRange,
    ..._searchRanges,
  ];

  Future<void> preloadCatalogs() {
    if (_disposed) return Future.value();
    _catalogPreloadStarted = true;
    return _catalogPreload ??= _preloadCatalogs().whenComplete(() {
      _catalogPreload = null;
    });
  }

  Future<void> _preloadCatalogs() async {
    // Small catalogs first; the narrator catalog is deliberately last.
    for (final endpoint in [
      'methodSearch',
      'zoneSearch',
      'degree',
      'mohdith',
      'book',
      'rawi',
    ]) {
      if (_disposed) return;
      final result = await _catalogs.loadCatalog(endpoint);
      if (_disposed) return;
      if (result.error == ApiError.noConnection ||
          result.error == ApiError.timeout) {
        return;
      }
      if (result.isSuccess) {
        if (endpoint == 'methodSearch') {
          _searchWays = result.data!
              .map((option) => SearchWay(option.apiCode, option.arabicName))
              .toList();
          notifyListeners();
        } else if (endpoint == 'zoneSearch') {
          _searchRanges = result.data!
              .map((option) => SearchRange(option.apiCode, option.arabicName))
              .toList();
          notifyListeners();
        }
      }
      // Yield between catalogs so startup and interactions can keep rendering.
      await Future<void>.delayed(Duration.zero);
    }
  }

  List<String> get activeFilters =>
      localizedActiveFilters(AppLocalizationsAr());

  List<String> localizedActiveFilters(AppLocalizations l) => [
    if (_searchWay != SearchWay.defaultMethod) _searchWay.label(l),
    if (_searchRange != SearchRange.all) _searchRange.label(l),
    if (_specialist) l.specialists,
    for (final filter in SearchFilter.values)
      if (excludedOptions(filter).isNotEmpty ||
          (selectedOptions(filter).isNotEmpty &&
              !selectedOptions(filter).any((option) => option.apiCode == '0')))
        '${filter.label(l)}: ${selectionLabel(filter, l)}',
    if (_excludedWords.trim().isNotEmpty) l.excludedWords(_excludedWords),
  ];

  final _filters = <SearchFilter, List<SearchOption>>{};
  final _exclusions = <SearchFilter, List<SearchOption>>{};
  bool _specialist = false;
  bool _showActiveFilters = false;
  bool get showActiveFilters => _showActiveFilters;

  Future<void> setShowActiveFilters(bool value) async {
    _showActiveFilters = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('showActiveFilters', value);
  }

  bool get specialist => _specialist;

  List<SearchOption> selectedOptions(SearchFilter filter) =>
      _filters[filter] ?? const [];

  List<SearchOption> excludedOptions(SearchFilter filter) =>
      _exclusions[filter] ?? const [];

  String selectionLabel(
    SearchFilter filter, [
    AppLocalizations? localizations,
  ]) {
    final l = localizations ?? AppLocalizationsAr();
    final excluded = excludedOptions(filter);
    if (excluded.isNotEmpty) {
      final names = excluded
          .take(2)
          .map((option) => filter.optionLabel(option, l))
          .join(l.localeName == 'ar' ? '، ' : ', ');
      return l.allExcept(
        "$names${excluded.length > 2 ? ' +${excluded.length - 2}' : ''}",
      );
    }
    final selected = selectedOptions(filter);
    if (selected.isEmpty || selected.any((option) => option.apiCode == '0')) {
      return filter.optionLabel(filter.all, l);
    }
    final names = selected
        .take(2)
        .map((option) => filter.optionLabel(option, l))
        .join(l.localeName == 'ar' ? '، ' : ', ');
    return selected.length > 2 ? '$names +${selected.length - 2}' : names;
  }

  void setSelectedOptions(
    SearchFilter filter,
    List<SearchOption> options, {
    List<SearchOption> excluded = const [],
  }) {
    final uniqueExcluded = {
      for (final option in excluded)
        if (option.apiCode != '0') option.apiCode: option,
    };
    _exclusions[filter] = List.unmodifiable(
      uniqueExcluded.values.toList()
        ..sort((a, b) => a.apiCode.compareTo(b.apiCode)),
    );
    final all =
        uniqueExcluded.isNotEmpty ||
        options.any((option) => option.apiCode == '0');
    final unique = {
      for (final option in options)
        if (option.apiCode != '0') option.apiCode: option,
    };
    _filters[filter] = all
        ? List.unmodifiable([filter.all])
        : List.unmodifiable(
            unique.values.toList()
              ..sort((a, b) => a.apiCode.compareTo(b.apiCode)),
          );
    notifyListeners();
  }

  void setSpecialist(bool value) {
    _specialist = value;
    notifyListeners();
  }

  SearchParams _params(String keyword) => SearchParams(
    keyword: keyword,
    searchWay: _searchWay,
    searchRange: _searchRange,
    filters: _filters,
    exclusions: _exclusions,
    specialist: _specialist,
    excludedWords: _excludedWords,
  );

  // Advanced search state
  bool _isAdvancedSearchOpen = false;
  SearchWay _searchWay = SearchWay.defaultMethod;
  SearchRange _searchRange = SearchRange.all;
  String _excludedWords = '';
  bool _saveAdvancedSettings = true;
  String _searchQuery = '';

  String? _initialFilterQuery;

  // Getters
  List<Hadith> get results => _results;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  bool get hasMoreResults => _hasMoreResults;
  String? get errorMessage => _errorMessage;
  bool get submittedQueryHasNonArabicLetters =>
      _nonArabicLetter.hasMatch(_currentParams?.keyword ?? '');
  bool get isEmpty => _results.isEmpty && !_isLoading;
  bool get hasResults => _results.isNotEmpty;

  // Advanced search getters
  bool get isAdvancedSearchOpen => _isAdvancedSearchOpen;
  SearchWay get searchWay => _searchWay;
  SearchRange get searchRange => _searchRange;
  String get excludedWords => _excludedWords;
  bool get saveAdvancedSettings => _saveAdvancedSettings;
  String get searchQuery => _searchQuery;
  int get resultRevision => _searchGeneration;
  List<String> get searchHistory => List.unmodifiable(_searchHistory);

  static String _normalizeHistoryQuery(String value) => value
      .trim()
      .replaceAll(_arabicDiacritics, '')
      .replaceAll(_arabicAlef, 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ة', 'ه')
      .toLowerCase();

  List<String> matchingSearchHistory(String query) {
    final normalized = _normalizeHistoryQuery(query);
    if (normalized.isEmpty) return searchHistory;
    return List.unmodifiable(
      _searchHistory.where(
        (item) => _normalizeHistoryQuery(item).contains(normalized),
      ),
    );
  }

  Future<void> removeSearchHistoryItem(String query) async {
    if (!_searchHistory.remove(query)) return;
    TelemetryService.event('search_history_item_removed', {
      'remaining_count': _searchHistory.length,
    });
    notifyListeners();
    await _saveSearchHistory();
  }

  Future<void> clearSearchHistory() async {
    if (_searchHistory.isEmpty) return;
    final clearedCount = _searchHistory.length;
    _searchHistory = [];
    TelemetryService.event('search_history_cleared', {
      'cleared_count': clearedCount,
    });
    notifyListeners();
    await _saveSearchHistory();
  }

  void _recordSearchHistory(String keyword) {
    _searchHistory = [
      keyword,
      ..._searchHistory.where((item) => item != keyword),
    ].take(maxSearchHistory).toList();
    unawaited(_saveSearchHistory());
  }

  Future<void> _saveSearchHistory() {
    _searchHistoryDirty = true;
    return _savingSearchHistory ??= _drainSearchHistorySaves().whenComplete(
      () => _savingSearchHistory = null,
    );
  }

  Future<void> _drainSearchHistorySaves() async {
    try {
      final prefs = _preferences ??= await SharedPreferences.getInstance();
      while (_searchHistoryDirty) {
        _searchHistoryDirty = false;
        final snapshot = List<String>.of(_searchHistory);
        if (snapshot.isEmpty) {
          if (prefs.containsKey(_searchHistoryKey)) {
            await prefs.remove(_searchHistoryKey);
          }
        } else {
          await prefs.setStringList(_searchHistoryKey, snapshot);
        }
      }
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'search.saveHistory');
    }
  }

  /// Initialize by loading saved preferences.
  Future<void> init() async {
    if (_preferences == null) {
      await (_advancedPrefsInitialization ??= _loadAdvancedPrefs());
    }
    await _loadFavouriteIds();
    if (!_disposed) notifyListeners();
  }

  /// Load saved advanced search preferences.
  Future<void> _loadAdvancedPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('searchQuery');
    await prefs.remove('recentSearches');
    await _migrateSearchMethodDefault(prefs);
    _preferences = prefs;
    if (!_disposed) {
      _restoreSearchHistory(prefs);
      _restoreAdvancedPrefs(prefs);
    }
  }

  void _restoreSearchHistory(SharedPreferences prefs) {
    try {
      final saved = prefs.getStringList(_searchHistoryKey) ?? const [];
      final seen = <String>{};
      final restored = <String>[];
      for (final raw in saved) {
        final item = raw.trim();
        if (item.isEmpty || !seen.add(item)) continue;
        restored.add(item);
        if (restored.length == maxSearchHistory) break;
      }
      _searchHistory = restored;
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'search.loadHistory');
      _searchHistory = [];
    }
  }

  Future<void> _migrateSearchMethodDefault(SharedPreferences prefs) async {
    const migrationKey = 'searchWay.allWordsDefaultMigrated';
    if (prefs.getBool(migrationKey) == true) return;

    final savedCode = prefs.getString('searchWay.code');
    final usedOldDefault = savedCode == null
        ? prefs.getString('searchWay') == SearchWay.anyWord.arabicName
        : savedCode == SearchWay.anyWord.apiCode;
    if (usedOldDefault) {
      final method = SearchWay.defaultMethod;
      if (!await prefs.setString('searchWay', method.arabicName)) return;
      if (!await prefs.setString('searchWay.code', method.apiCode)) return;
    }
    await prefs.setBool(migrationKey, true);
  }

  void _restoreAdvancedPrefs(SharedPreferences prefs) {
    _resetFilters();
    _showActiveFilters = prefs.getBool('showActiveFilters') ?? false;
    _saveAdvancedSettings = prefs.getBool('advancedSaveCheckbox') ?? true;
    if (!_saveAdvancedSettings) return;

    final wayCode = prefs.getString('searchWay.code');
    final rangeCode = prefs.getString('searchRange.code');
    final wayStr = prefs.getString('searchWay');
    if (wayStr != null) {
      _searchWay = wayCode == null
          ? SearchWay.fromArabic(wayStr)
          : SearchWay(wayCode, wayStr);
    }

    final rangeStr = prefs.getString('searchRange');
    if (rangeStr != null) {
      _searchRange = rangeCode == null
          ? SearchRange.fromArabic(rangeStr)
          : SearchRange(rangeCode, rangeStr);
    }

    _specialist = prefs.getBool('searchSpecialist') ?? false;
    final savedFilters = prefs.getString('searchFilters');
    if (savedFilters != null) {
      try {
        final decoded = jsonDecode(savedFilters) as Map<String, dynamic>;
        for (final filter in SearchFilter.values) {
          final saved = decoded[filter.name] as List? ?? const [];
          setSelectedOptions(
            filter,
            saved
                .map(
                  (item) => SearchOption.fromJson(item as Map<String, dynamic>),
                )
                .toList(),
          );
        }
      } on FormatException {
        _filters.clear();
      } on TypeError {
        _filters.clear();
      }
    } else {
      for (final entry in {
        SearchFilter.grade: 'searchGrade',
        SearchFilter.scholar: 'searchMohdith',
        SearchFilter.book: 'searchBook',
        SearchFilter.narrator: 'searchRawi',
      }.entries) {
        final option = _restoreOption(prefs, entry.value, entry.key);
        setSelectedOptions(entry.key, option.apiCode == '0' ? [] : [option]);
      }
    }

    final savedExclusions = prefs.getString('searchFilterExclusions');
    if (savedExclusions != null) {
      try {
        final decoded = jsonDecode(savedExclusions) as Map<String, dynamic>;
        for (final filter in SearchFilter.values) {
          final options = (decoded[filter.name] as List? ?? const [])
              .map(
                (item) => SearchOption.fromJson(item as Map<String, dynamic>),
              )
              .toList();
          if (options.isNotEmpty) {
            setSelectedOptions(filter, [filter.all], excluded: options);
          }
        }
      } on FormatException {
        _exclusions.clear();
      } on TypeError {
        _exclusions.clear();
      }
    }
    _excludedWords = prefs.getString('searchExcludedWords') ?? '';
  }

  // Only used to migrate label-only preferences from releases before API catalogs.
  static const _legacyLabels = <SearchFilter, Map<String, String>>{
    SearchFilter.grade: {
      'أحاديث صحيحة': '1',
      'أحاديث أسانيدها صحيحة': '2',
      'أحاديث ضعيفة': '3',
      'أحاديث أسانيدها ضعيفة': '4',
    },
    SearchFilter.scholar: {
      'الإمام مالك': '179',
      'الإمام المالك': '179',
      'الإمام الشافعي': '204',
      'البخاري': '256',
      'مسلم': '261',
      'الدارقطني': '385',
      'ابن حجر العسقلاني': '852',
      'يحيى بن معين': '232',
    },
    SearchFilter.book: {
      'الأربعون النووية': '13457',
      'صحيح البخاري': '6216',
      'صحيح مسلم': '3088',
      'الصحيح المسند': '96',
    },
  };

  SearchOption _restoreOption(
    SharedPreferences prefs,
    String key,
    SearchFilter filter,
  ) {
    final saved = prefs.getString(key);
    if (saved == null || saved == '0' || saved == filter.all.arabicName) {
      return filter.all;
    }
    final code = _legacyLabels[filter]?[saved];
    if (code != null) return SearchOption(code, saved);
    final label = prefs.getString('$key.label');
    if (label != null) return SearchOption(saved, label);
    // Older versions also stored catalog IDs without a separate label.
    if (int.tryParse(saved) != null) return SearchOption(saved, saved);
    return filter.all;
  }

  Future<ApiResult<List<SearchOption>>> loadFilterOptions(
    SearchFilter filter,
  ) => _catalogs.load(filter);

  void resetFilters() {
    _resetFilters();
    notifyListeners();
  }

  void _resetFilters() {
    _searchWay = SearchWay.defaultMethod;
    _searchRange = SearchRange.all;
    _filters.clear();
    _exclusions.clear();
    _specialist = false;
    _excludedWords = '';
  }

  bool acceptSharedText(String text, int revision, {required bool autoSearch}) {
    if (revision == _lastShareRevision) return false;
    _lastShareRevision = revision;
    _searchGeneration++;
    _searchQuery = text;
    _results = [];
    _currentParams = null;
    _errorMessage = null;
    _isLoading = false;
    _isLoadingMore = false;
    _isAdvancedSearchOpen = false;
    if (autoSearch) {
      final prefs = _preferences;
      if (prefs != null) {
        _restoreAdvancedPrefs(prefs);
        unawaited(search(text));
      } else {
        unawaited(_acceptAutoSearchAfterInit(text, _searchGeneration));
      }
    } else {
      notifyListeners();
    }
    return true;
  }

  Future<void> _acceptAutoSearchAfterInit(String text, int generation) async {
    await (_advancedPrefsInitialization ??= _loadAdvancedPrefs());
    if (_disposed || generation != _searchGeneration) return;
    final prefs = _preferences;
    if (prefs != null) {
      _restoreAdvancedPrefs(prefs);
    }
    await search(text);
  }

  /// Load favourite hadith IDs for checking.
  Future<void> _loadFavouriteIds() async {
    _favouriteIds = await _db.getFavouriteIds();
  }

  Future<void> _refreshFavouriteIds() async {
    final ids = await _db.getFavouriteIds();
    if (_disposed) return;
    _favouriteIds = ids;
    notifyListeners();
  }

  /// Check if a hadith is favourited.
  bool isFavourite(String hadithId) => _favouriteIds.contains(hadithId);

  /// Search for hadiths with given keyword.
  Future<void> search(String keyword) async {
    if (keyword.trim().isEmpty) {
      _errorMessage = 'emptySearch';
      notifyListeners();
      return;
    }

    keyword = keyword.trim();
    _searchQuery = keyword;
    _recordSearchHistory(keyword);
    final generation = ++_searchGeneration;
    _isLoading = true;
    _isLoadingMore = false;
    _errorMessage = null;
    _results = [];
    _hasMoreResults = true;
    notifyListeners();
    Future<void>? compactionSave;
    for (final filter in SearchFilter.values) {
      final selected = selectedOptions(filter);
      if (filter.exclusionQueryKey == null || selected.length < 100) continue;
      final catalog = await _catalogs.load(filter);
      if (generation != _searchGeneration) return;
      if (catalog.isSuccess) {
        final options = catalog.data!
            .where((option) => option.apiCode != '0')
            .toList();
        final codes = selected.map((option) => option.apiCode).toSet();
        final catalogCodes = options.map((option) => option.apiCode).toSet();
        if (selected.length > options.length / 2 &&
            codes.every(catalogCodes.contains)) {
          setSelectedOptions(
            filter,
            [filter.all],
            excluded: options
                .where((option) => !codes.contains(option.apiCode))
                .toList(),
          );
          compactionSave = saveAdvancedPrefs();
        }
      }
    }
    if (generation != _searchGeneration) return;
    _currentParams = _params(keyword);
    final favourites = _loadFavouriteIds();
    final result = await _loadMatchingPage(_currentParams!, generation);
    if (generation != _searchGeneration || result == null) return;

    if (result.isSuccess) {
      _results = result.data!;
      _hasMoreResults = result.hasNextPage ?? false;
      await favourites;
      if (generation != _searchGeneration) return;

      if (_results.isEmpty) {
        _errorMessage = 'noResults';
      }
    } else {
      _errorMessage = result.error!.arabicTitle;
    }

    if (compactionSave != null) {
      await compactionSave;
      if (generation != _searchGeneration) return;
    }

    _isLoading = false;
    if (!_disposed) notifyListeners();
  }

  /// Load more results (pagination).
  Future<void> loadMore() async {
    if (_disposed ||
        _isLoading ||
        _isLoadingMore ||
        !_hasMoreResults ||
        _currentParams == null) {
      return;
    }
    final generation = _searchGeneration;
    final params = _currentParams!.nextPage();
    _isLoadingMore = true;
    notifyListeners();

    final result = await _loadMatchingPage(params, generation, retry: true);
    if (_disposed || generation != _searchGeneration || result == null) return;
    if (result.isSuccess) {
      _results.addAll(result.data!);
      _hasMoreResults = result.hasNextPage ?? false;
    }
    _isLoadingMore = false;
    notifyListeners();
  }

  Future<ApiResult<List<Hadith>>?> _loadMatchingPage(
    SearchParams params,
    int generation, {
    bool retry = false,
  }) async {
    var emptyPages = 0;
    while (!_disposed && generation == _searchGeneration) {
      var result = await _api.searchHadith(params);
      if (_disposed || generation != _searchGeneration) return null;
      if (retry && result.isError) {
        result = await _api.searchHadith(params);
        if (_disposed || generation != _searchGeneration) return null;
      }
      _currentParams = params;
      if (result.isError ||
          result.data!.isNotEmpty ||
          params.exclusions.values.every((options) => options.isEmpty) ||
          result.hasNextPage != true) {
        return result;
      }
      if (++emptyPages >= _maxEmptyExclusionPages) {
        return ApiResult.success(const [], hasNextPage: false);
      }
      params = params.nextPage();
    }
    return null;
  }

  /// Toggle favourite status for a hadith.
  Future<String?> toggleFavourite(Hadith hadith) async {
    if (_favouriteIds.contains(hadith.id)) {
      final success = await _db.removeFavourite(hadith.id);
      if (success) {
        _favouriteIds.remove(hadith.id);
        if (!_disposed) notifyListeners();
        return null;
      } else {
        return 'فشل إزالة الحديث من المفضلة';
      }
    } else {
      final success = await _db.addFavourite(
        hadith: hadith,
        hadithId: hadith.id,
        hadithText: hadith.text,
        hadithInfo: hadith.formattedInfo,
        sharhId: hadith.sharhId,
        hasAlternate: hadith.hasAlternateHadithSahih,
      );
      if (success) {
        unawaited(FavouriteDetailsService().saveOffline(hadith));
        _favouriteIds.add(hadith.id);
        if (!_disposed) notifyListeners();
        return null;
      } else {
        return 'فشل إضافة الحديث للمفضلة';
      }
    }
  }

  /// Toggle advanced search panel.
  void toggleAdvancedSearch() {
    if (!_isAdvancedSearchOpen) {
      _saveInitialState();
      if (_catalogPreloadStarted) unawaited(preloadCatalogs());
    }
    _isAdvancedSearchOpen = !_isAdvancedSearchOpen;
    notifyListeners();
  }

  /// Save the initial state of advanced search settings.
  void _saveInitialState() {
    _initialFilterQuery = _params('').toQueryString();
  }

  bool hasSettingsChanged() =>
      _initialFilterQuery != _params('').toQueryString();

  /// Close advanced search panel.
  void closeAdvancedSearch() {
    _isAdvancedSearchOpen = false;
    notifyListeners();
  }

  // Advanced search setters
  void setSearchWay(SearchWay value) {
    _searchWay = value;
    notifyListeners();
  }

  void setSearchRange(SearchRange value) {
    _searchRange = value;
    notifyListeners();
  }

  void setExcludedWords(String value) {
    _excludedWords = value;
    notifyListeners();
  }

  void setSearchQuery(String value) {
    _searchQuery = value;
    // Don't notify listeners to avoid rebuild during typing
  }

  Future<void> setSaveAdvancedSettings(bool value) async {
    _saveAdvancedSettings = value;
    notifyListeners();
    await saveAdvancedPrefs();
  }

  /// Save advanced search settings if enabled.
  ///
  /// Concurrent calls are serialized and coalesced so rapid background saves
  /// never interleave or overwrite newer state with older values.
  Future<void> saveAdvancedPrefs() {
    _advancedPrefsDirty = true;
    return _savingAdvancedPrefs ??= _drainAdvancedPrefsSaves().whenComplete(
      () => _savingAdvancedPrefs = null,
    );
  }

  Future<void> _drainAdvancedPrefsSaves() async {
    final prefs = _preferences ??= await SharedPreferences.getInstance();
    while (_advancedPrefsDirty) {
      _advancedPrefsDirty = false;
      await _writeAdvancedPrefs(prefs);
    }
  }

  Future<void> _writeAdvancedPrefs(SharedPreferences prefs) async {
    Future<void> setBoolIfChanged(String key, bool value) async {
      if (prefs.get(key) != value) await prefs.setBool(key, value);
    }

    Future<void> setStringIfChanged(String key, String value) async {
      if (prefs.get(key) != value) await prefs.setString(key, value);
    }

    Future<void> removeIfPresent(String key) async {
      if (prefs.containsKey(key)) await prefs.remove(key);
    }

    final saveEnabled = _saveAdvancedSettings;
    final searchWay = _searchWay;
    final searchRange = _searchRange;
    final specialist = _specialist;
    final excludedWords = _excludedWords;
    final filtersJson = saveEnabled
        ? jsonEncode({
            for (final entry in _filters.entries)
              entry.key.name: entry.value
                  .map((option) => option.toJson())
                  .toList(),
          })
        : null;
    final exclusionsJson = saveEnabled
        ? jsonEncode({
            for (final entry in _exclusions.entries)
              if (entry.value.isNotEmpty)
                entry.key.name: entry.value
                    .map((option) => option.toJson())
                    .toList(),
          })
        : null;

    await setBoolIfChanged('advancedSaveCheckbox', saveEnabled);
    for (final key in const [
      'searchGrade',
      'searchMohdith',
      'searchMohdith.label',
      'searchBook',
      'searchBook.label',
      'searchRawi',
      'searchRawi.label',
    ]) {
      await removeIfPresent(key);
    }
    if (!saveEnabled) {
      for (final key in const [
        'searchWay',
        'searchWay.code',
        'searchRange',
        'searchRange.code',
        'searchFilters',
        'searchFilterExclusions',
        'searchSpecialist',
        'searchExcludedWords',
      ]) {
        await removeIfPresent(key);
      }
      return;
    }
    await setStringIfChanged('searchWay.code', searchWay.apiCode);
    await setStringIfChanged('searchRange.code', searchRange.apiCode);
    await setStringIfChanged('searchWay', searchWay.arabicName);
    await setStringIfChanged('searchRange', searchRange.arabicName);
    await setBoolIfChanged('searchSpecialist', specialist);
    await setStringIfChanged('searchFilters', filtersJson!);
    await setStringIfChanged('searchFilterExclusions', exclusionsJson!);
    await setStringIfChanged('searchExcludedWords', excludedWords);
  }

  @override
  void dispose() {
    _disposed = true;
    _db.removeListener(_refreshFavouriteIds);
    _searchGeneration++;
    super.dispose();
  }

  /// Export current search history (ensuring preferences are loaded first).
  Future<List<String>> exportSearchHistory() async {
    if (_preferences == null) {
      await (_advancedPrefsInitialization ??= _loadAdvancedPrefs());
    }
    return List<String>.of(_searchHistory);
  }

  /// Import search history items, merging imported entries ahead of existing
  /// entries while deduplicating and respecting [maxSearchHistory].
  Future<void> importSearchHistory(List<String> items) async {
    if (_preferences == null) {
      await (_advancedPrefsInitialization ??= _loadAdvancedPrefs());
    }
    final seen = <String>{};
    final merged = <String>[];
    for (final raw in [...items, ..._searchHistory]) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || !seen.add(trimmed)) continue;
      merged.add(trimmed);
      if (merged.length == maxSearchHistory) break;
    }
    _searchHistory = merged;
    if (!_disposed) notifyListeners();
    await _saveSearchHistory();
  }

  /// Export saved search filter preferences as a JSON-compatible map.
  Future<Map<String, Object?>> exportSavedFilters() async {
    if (_preferences == null) {
      await (_advancedPrefsInitialization ??= _loadAdvancedPrefs());
    }
    return {
      'showActiveFilters': _showActiveFilters,
      'saveAdvancedSettings': _saveAdvancedSettings,
      'searchWay': _searchWay.toJson(),
      'searchRange': _searchRange.toJson(),
      'specialist': _specialist,
      'filters': {
        for (final filter in SearchFilter.values)
          filter.name: selectedOptions(
            filter,
          ).map((option) => option.toJson()).toList(),
      },
      'exclusions': {
        for (final filter in SearchFilter.values)
          if (excludedOptions(filter).isNotEmpty)
            filter.name: excludedOptions(
              filter,
            ).map((option) => option.toJson()).toList(),
      },
      'excludedWords': _excludedWords,
    };
  }

  /// Import saved search filter preferences and apply them immediately.
  Future<void> importSavedFilters(Map<String, dynamic> data) async {
    if (_preferences == null) {
      await (_advancedPrefsInitialization ??= _loadAdvancedPrefs());
    }
    _resetFilters();
    final showActive = data['showActiveFilters'];
    if (showActive is bool) {
      _showActiveFilters = showActive;
    }
    final saveAdvanced = data['saveAdvancedSettings'];
    _saveAdvancedSettings = saveAdvanced is bool ? saveAdvanced : true;

    final rawWay = data['searchWay'];
    if (rawWay is Map<String, dynamic> &&
        rawWay['key'] != null &&
        rawWay['value'] is String) {
      _searchWay = SearchWay(
        rawWay['key'].toString(),
        rawWay['value'] as String,
      );
    }

    final rawRange = data['searchRange'];
    if (rawRange is Map<String, dynamic> &&
        rawRange['key'] != null &&
        rawRange['value'] is String) {
      _searchRange = SearchRange(
        rawRange['key'].toString(),
        rawRange['value'] as String,
      );
    }

    if (data['specialist'] is bool) {
      _specialist = data['specialist'] as bool;
    }

    final rawFilters = data['filters'];
    if (rawFilters is Map) {
      for (final filter in SearchFilter.values) {
        final rawList = rawFilters[filter.name];
        if (rawList is! List) continue;
        final options = <SearchOption>[];
        for (final item in rawList) {
          if (item is Map<String, dynamic> &&
              item['key'] != null &&
              item['value'] is String) {
            options.add(SearchOption.fromJson(item));
          }
        }
        setSelectedOptions(filter, options);
      }
    }

    final rawExclusions = data['exclusions'];
    if (rawExclusions is Map) {
      for (final filter in SearchFilter.values) {
        final rawList = rawExclusions[filter.name];
        if (rawList is! List) continue;
        final options = <SearchOption>[];
        for (final item in rawList) {
          if (item is Map<String, dynamic> &&
              item['key'] != null &&
              item['value'] is String) {
            options.add(SearchOption.fromJson(item));
          }
        }
        if (options.isNotEmpty) {
          setSelectedOptions(filter, [filter.all], excluded: options);
        }
      }
    }

    if (data['excludedWords'] is String) {
      _excludedWords = data['excludedWords'] as String;
    }

    final prefs = _preferences ??= await SharedPreferences.getInstance();
    await prefs.setBool('showActiveFilters', _showActiveFilters);
    await saveAdvancedPrefs();
    if (!_disposed) notifyListeners();
  }

  /// Clear error message.
  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }
}
