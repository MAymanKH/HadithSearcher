import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/hadith.dart';
import '../models/hadith_details.dart';
import '../models/settings.dart';
import '../viewmodels/search_viewmodel.dart';
import '../viewmodels/settings_viewmodel.dart';
import 'database_service.dart';
import 'notification_service.dart';
import 'telemetry/telemetry_service.dart';

/// User data categories supported for backup export and import.
enum DataCategory {
  settings('settings'),
  savedHadiths('savedHadiths'),
  savedFilters('savedFilters'),
  searchHistory('searchHistory');

  final String key;
  const DataCategory(this.key);

  static const Set<DataCategory> all = {
    settings,
    savedHadiths,
    savedFilters,
    searchHistory,
  };
}

/// Platform bridge for saving and picking backup files.
abstract class DataTransferFilePlatform {
  /// Opens a save-file dialog and writes [content] as UTF-8.
  /// Returns `true` if saved, or `false` if cancelled.
  Future<bool> saveFile({required String fileName, required String content});

  /// Opens a file picker and returns the selected file's UTF-8 contents,
  /// or `null` if cancelled.
  Future<String?> pickFile();
}

class MethodChannelDataTransferFilePlatform
    implements DataTransferFilePlatform {
  static const channel = MethodChannel('hadithsearcher/data_transfer');

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Future<bool> saveFile({
    required String fileName,
    required String content,
  }) async {
    if (!_isAndroid) {
      throw UnsupportedError('File export is only supported on Android');
    }
    final saved = await channel.invokeMethod<bool>('saveFile', {
      'fileName': fileName,
      'content': content,
    });
    return saved ?? false;
  }

  @override
  Future<String?> pickFile() async {
    if (!_isAndroid) {
      throw UnsupportedError('File import is only supported on Android');
    }
    try {
      return await channel.invokeMethod<String>('pickFile');
    } on PlatformException catch (error) {
      if (error.code == 'invalid_backup_file') {
        throw const FormatException('Invalid backup file');
      }
      rethrow;
    }
  }
}

/// Parsed representation of a Hadith Searcher backup file.
class DataBackup {
  final int schemaVersion;
  final DateTime? exportedAt;
  final AppSettings? settings;
  final List<FavouriteHadith>? savedHadiths;
  final List<Map<String, Object?>> sourceDetails;
  final Map<String, dynamic>? savedFilters;
  final List<String>? searchHistory;

  const DataBackup({
    required this.schemaVersion,
    this.exportedAt,
    this.settings,
    this.savedHadiths,
    this.sourceDetails = const [],
    this.savedFilters,
    this.searchHistory,
  });

  Set<DataCategory> get availableCategories => {
    if (settings != null) DataCategory.settings,
    if (savedHadiths != null) DataCategory.savedHadiths,
    if (savedFilters != null) DataCategory.savedFilters,
    if (searchHistory != null) DataCategory.searchHistory,
  };
}

/// Coordinates exporting and importing user data across settings, saved
/// hadiths, saved filters, and search history.
class DataTransferService {
  static const String appIdentifier = 'HadithSearcher';
  static const int currentSchemaVersion = 1;

  final DataTransferFilePlatform _filePlatform;
  final DatabaseService _database;
  final DateTime Function() _now;

  DataTransferService({
    DataTransferFilePlatform? filePlatform,
    DatabaseService? database,
    DateTime Function()? now,
  }) : _filePlatform = filePlatform ?? MethodChannelDataTransferFilePlatform(),
       _database = database ?? DatabaseService(),
       _now = now ?? DateTime.now;

  String defaultBackupFileName() {
    final now = _now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return 'hadith_searcher_backup_$y-$m-$d.json';
  }

  /// Serializes the selected [categories] to a formatted JSON backup string.
  Future<String> exportJson({
    required Set<DataCategory> categories,
    required SettingsViewModel settingsViewModel,
    required SearchViewModel searchViewModel,
  }) async {
    final data = <String, Object?>{};
    final included = <String>[];

    if (categories.contains(DataCategory.settings)) {
      data[DataCategory.settings.key] = settingsViewModel.settings.toJson();
      included.add(DataCategory.settings.key);
    }

    if (categories.contains(DataCategory.savedHadiths)) {
      final favourites = await _database.getFavouritesForExport();
      final sourceDetails = await _database.getAllSourceDetails();
      data[DataCategory.savedHadiths.key] = {
        'favourites': favourites.map(_favouriteToJson).toList(),
        'sourceDetails': sourceDetails,
      };
      included.add(DataCategory.savedHadiths.key);
    }

    if (categories.contains(DataCategory.savedFilters)) {
      data[DataCategory.savedFilters.key] = await searchViewModel
          .exportSavedFilters();
      included.add(DataCategory.savedFilters.key);
    }

    if (categories.contains(DataCategory.searchHistory)) {
      data[DataCategory.searchHistory.key] = await searchViewModel
          .exportSearchHistory();
      included.add(DataCategory.searchHistory.key);
    }

    final payload = <String, Object?>{
      'app': appIdentifier,
      'schemaVersion': currentSchemaVersion,
      'exportedAt': _now().toUtc().toIso8601String(),
      'categories': included,
      'data': data,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Exports the selected [categories] to a user-chosen file.
  /// Returns `true` if saved, or `false` if cancelled.
  Future<bool> exportToFile({
    required Set<DataCategory> categories,
    required SettingsViewModel settingsViewModel,
    required SearchViewModel searchViewModel,
  }) async {
    final content = await exportJson(
      categories: categories,
      settingsViewModel: settingsViewModel,
      searchViewModel: searchViewModel,
    );
    final saved = await _filePlatform.saveFile(
      fileName: defaultBackupFileName(),
      content: content,
    );
    if (saved) {
      TelemetryService.event('data_exported', {
        'categories_count': categories.length,
      });
    }
    return saved;
  }

  /// Opens the file picker and parses the selected backup file.
  /// Returns `null` if the user cancels the picker.
  /// Throws [FormatException] if the file is not a valid backup.
  Future<DataBackup?> pickAndParseBackup() async {
    final content = await _filePlatform.pickFile();
    if (content == null) return null;
    return parseBackup(content);
  }

  /// Parses and validates a JSON backup string.
  /// Throws [FormatException] if the payload is invalid or contains no
  /// recognized data categories.
  DataBackup parseBackup(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException {
      throw const FormatException('Invalid JSON');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Expected a JSON object');
    }
    if (decoded['app'] != appIdentifier) {
      throw const FormatException('Unrecognized backup app identifier');
    }
    final schemaVersion = decoded['schemaVersion'];
    if (schemaVersion is! int ||
        schemaVersion < 1 ||
        schemaVersion > currentSchemaVersion) {
      throw const FormatException('Invalid schema version');
    }
    final rawData = decoded['data'];
    if (rawData is! Map<String, dynamic>) {
      throw const FormatException('Missing backup data object');
    }

    DateTime? exportedAt;
    if (decoded['exportedAt'] is String) {
      exportedAt = DateTime.tryParse(decoded['exportedAt'] as String);
    }

    AppSettings? settings;
    if (rawData.containsKey(DataCategory.settings.key)) {
      final raw = rawData[DataCategory.settings.key];
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Invalid settings payload');
      }
      settings = AppSettings.fromJson(
        raw,
        validFontFamilies: SettingsViewModel.fontFamilies,
        validFontSizes: SettingsViewModel.fontSizes,
        validPaddingValues: SettingsViewModel.paddingValues,
      );
    }

    List<FavouriteHadith>? savedHadiths;
    var sourceDetails = const <Map<String, Object?>>[];
    if (rawData.containsKey(DataCategory.savedHadiths.key)) {
      final raw = rawData[DataCategory.savedHadiths.key];
      if (raw is Map<String, dynamic>) {
        final rawFavs = raw['favourites'];
        if (rawFavs is! List) {
          throw const FormatException('Invalid favourites list');
        }
        savedHadiths = _parseFavourites(rawFavs);
        final rawSources = raw['sourceDetails'];
        if (rawSources is List) {
          sourceDetails = _parseSourceDetails(rawSources);
        }
      } else if (raw is List) {
        savedHadiths = _parseFavourites(raw);
      } else {
        throw const FormatException('Invalid savedHadiths payload');
      }
    }

    Map<String, dynamic>? savedFilters;
    if (rawData.containsKey(DataCategory.savedFilters.key)) {
      final raw = rawData[DataCategory.savedFilters.key];
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Invalid savedFilters payload');
      }
      savedFilters = raw;
    }

    List<String>? searchHistory;
    if (rawData.containsKey(DataCategory.searchHistory.key)) {
      final raw = rawData[DataCategory.searchHistory.key];
      if (raw is! List) {
        throw const FormatException('Invalid searchHistory payload');
      }
      searchHistory = raw.whereType<String>().toList();
    }

    final backup = DataBackup(
      schemaVersion: schemaVersion,
      exportedAt: exportedAt,
      settings: settings,
      savedHadiths: savedHadiths,
      sourceDetails: sourceDetails,
      savedFilters: savedFilters,
      searchHistory: searchHistory,
    );
    if (backup.availableCategories.isEmpty) {
      throw const FormatException('Backup contains no supported categories');
    }
    return backup;
  }

  /// Applies the selected [categories] from [backup] to app state and storage.
  Future<void> applyBackup({
    required DataBackup backup,
    required Set<DataCategory> categories,
    required SettingsViewModel settingsViewModel,
    required SearchViewModel searchViewModel,
    NotificationService? notificationService,
  }) async {
    final applied = <DataCategory>{};

    if (categories.contains(DataCategory.settings) && backup.settings != null) {
      final wasNotificationsEnabled =
          settingsViewModel.settings.notificationsEnabled;
      var importedSettings = backup.settings!;
      if (importedSettings.notificationsEnabled &&
          notificationService != null) {
        final granted =
            await notificationService.hasPermission() ||
            await notificationService.requestPermission();
        if (!granted) {
          importedSettings = importedSettings.copyWith(
            notificationsEnabled: false,
          );
        }
      }
      final saved = await settingsViewModel.applySettings(importedSettings);
      if (!saved) {
        throw StateError('Failed to save imported settings');
      }
      if (notificationService != null) {
        try {
          await notificationService.configure(
            enabled: importedSettings.notificationsEnabled,
            language: importedSettings.language,
            resetBaseline:
                !wasNotificationsEnabled &&
                importedSettings.notificationsEnabled,
          );
        } catch (_) {
          // Best-effort sync with native notification scheduler.
        }
      }
      applied.add(DataCategory.settings);
    }

    if (categories.contains(DataCategory.savedHadiths) &&
        backup.savedHadiths != null) {
      await _database.importFavourites(
        backup.savedHadiths!,
        sourceDetails: backup.sourceDetails,
      );
      applied.add(DataCategory.savedHadiths);
    }

    if (categories.contains(DataCategory.savedFilters) &&
        backup.savedFilters != null) {
      await searchViewModel.importSavedFilters(backup.savedFilters!);
      applied.add(DataCategory.savedFilters);
    }

    if (categories.contains(DataCategory.searchHistory) &&
        backup.searchHistory != null) {
      await searchViewModel.importSearchHistory(backup.searchHistory!);
      applied.add(DataCategory.searchHistory);
    }

    if (applied.isNotEmpty) {
      TelemetryService.event('data_imported', {
        'categories_count': applied.length,
      });
    }
  }

  static Map<String, Object?> _favouriteToJson(FavouriteHadith favourite) => {
    'hadithId': favourite.hadithId,
    'hadithText': favourite.hadithText,
    'hadithInfo': favourite.hadithInfo,
    if (favourite.sharhId != null) 'sharhId': favourite.sharhId,
    if (favourite.explanation != null) 'explanation': favourite.explanation,
    'hasAlternate': favourite.hasAlternate,
    if (favourite.details != null) 'details': favourite.details!.toJson(),
    if (favourite.origins != null) 'origins': favourite.origins!.toJson(),
  };

  static List<FavouriteHadith> _parseFavourites(List<Object?> rawList) {
    final result = <FavouriteHadith>[];
    final seenIds = <String>{};
    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;
      final hadithId = item['hadithId'];
      final hadithText = item['hadithText'];
      final hadithInfo = item['hadithInfo'];
      if (hadithId is! String ||
          hadithId.trim().isEmpty ||
          hadithText is! String ||
          hadithInfo is! String) {
        continue;
      }
      if (!seenIds.add(hadithId)) continue;
      Hadith? details;
      final rawDetails = item['details'];
      if (rawDetails is Map<String, dynamic>) {
        try {
          details = Hadith.fromJson(rawDetails);
        } catch (_) {
          details = null;
        }
      }
      HadithOrigins? origins;
      final rawOrigins = item['origins'];
      if (rawOrigins is Map<String, dynamic>) {
        try {
          origins = HadithOrigins.fromJson(rawOrigins);
        } catch (_) {
          origins = null;
        }
      }
      result.add(
        FavouriteHadith(
          id: 0,
          hadithId: hadithId,
          hadithText: hadithText,
          hadithInfo: hadithInfo,
          sharhId: item['sharhId'] is String ? item['sharhId'] as String : null,
          explanation: item['explanation'] is String
              ? item['explanation'] as String
              : null,
          hasAlternate: item['hasAlternate'] == true,
          details: details,
          origins: origins,
        ),
      );
    }
    return result;
  }

  static List<Map<String, Object?>> _parseSourceDetails(
    List<Object?> rawSources,
  ) {
    final result = <Map<String, Object?>>[];
    for (final entry in rawSources) {
      if (entry is! Map<String, dynamic>) continue;
      final kind = entry['kind'];
      final sourceId = entry['sourceId'];
      final details = entry['details'];
      if ((kind != 'book' && kind != 'scholar') ||
          sourceId is! String ||
          sourceId.trim().isEmpty ||
          details is! Map<String, dynamic>) {
        continue;
      }
      try {
        final normalized = kind == 'book'
            ? BookDetails.fromJson(details).toJson()
            : ScholarDetails.fromJson(details).toJson();
        result.add({
          'kind': kind,
          'sourceId': sourceId,
          'details': normalized,
        });
      } catch (_) {
        continue;
      }
    }
    return result;
  }
}
