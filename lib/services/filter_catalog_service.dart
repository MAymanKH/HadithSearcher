import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/search_option.dart';
import 'api_service.dart';

class _CachedCatalog {
  final int? savedAt;
  final List<SearchOption> options;

  const _CachedCatalog({required this.savedAt, required this.options});
}

_CachedCatalog? _decodeCachedCatalog(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic> && decoded['data'] is List) {
      final savedAt = decoded['savedAt'];
      final options = (decoded['data'] as List)
          .map<SearchOption>(
            (item) => SearchOption.fromJson(item as Map<String, dynamic>),
          )
          .toList();
      if (!options.any((option) => option.apiCode != '0')) return null;
      return _CachedCatalog(
        savedAt: savedAt is int ? savedAt : null,
        options: options,
      );
    }
    final options = SearchOption.decodeCatalog(body);
    if (!options.any((option) => option.apiCode != '0')) return null;
    return _CachedCatalog(savedAt: null, options: options);
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  } on NoSuchMethodError {
    return null;
  }
}

_CachedCatalog? _readAndDecodeCatalogFile(String filePath) {
  try {
    final file = File(filePath);
    if (!file.existsSync()) return null;
    return _decodeCachedCatalog(file.readAsStringSync());
  } on FileSystemException {
    return null;
  }
}

bool _encodeAndWriteCatalogFile(
  ({
    String directoryPath,
    String endpoint,
    int savedAt,
    List<SearchOption> options,
  })
  input,
) {
  try {
    final dir = Directory(input.directoryPath)..createSync(recursive: true);
    final encoded = jsonEncode({
      'savedAt': input.savedAt,
      'data': input.options.map((option) => option.toJson()).toList(),
    });
    final target = File(join(dir.path, '${input.endpoint}.json'));
    final tmp = File(
      join(
        dir.path,
        '${input.endpoint}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      ),
    );
    try {
      tmp.writeAsStringSync(encoded, flush: true);
      tmp.renameSync(target.path);
      return true;
    } on FileSystemException {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } on FileSystemException {
        // Ignore cleanup failures.
      }
      return false;
    }
  } on FileSystemException {
    return false;
  }
}

class FilterCatalogService {
  static const cacheLifetime = Duration(days: 7);

  @visibleForTesting
  static Directory? cacheDirectoryOverride;

  final _options = <String, List<SearchOption>>{};
  final _pending = <String, Future<ApiResult<List<SearchOption>>>>{};

  Future<ApiResult<List<SearchOption>>> load(SearchFilter filter) =>
      loadCatalog(filter.endpoint);

  Future<ApiResult<List<SearchOption>>> loadCatalog(String endpoint) {
    final options = _options[endpoint];
    if (options != null) return Future.value(ApiResult.success(options));
    return _pending.putIfAbsent(
      endpoint,
      () => _load(endpoint).whenComplete(() {
        _pending.remove(endpoint);
      }),
    );
  }

  Future<Directory?> _cacheDirectory() async {
    final override = cacheDirectoryOverride;
    if (override != null) return override;
    try {
      final base = await getDatabasesPath();
      return Directory(join(base, 'filter_catalogs'));
    } catch (_) {
      return null;
    }
  }

  Future<ApiResult<List<SearchOption>>> _load(String endpoint) async {
    final dir = await _cacheDirectory();
    List<SearchOption>? cached;
    int? savedAt;

    var loadedFromFile = false;
    if (dir != null) {
      final file = File(join(dir.path, '$endpoint.json'));
      if (file.existsSync()) {
        final decoded = await compute(_readAndDecodeCatalogFile, file.path);
        if (decoded != null) {
          cached = decoded.options;
          savedAt = decoded.savedAt;
          loadedFromFile = true;
        }
      }
    }

    // One-time migration from legacy SharedPreferences keys so existing users
    // shrink FlutterSharedPreferences.xml automatically on upgrade.
    final prefs = await SharedPreferences.getInstance();
    final legacyKey = 'filterCatalog.$endpoint';
    final legacySavedAtKey = '$legacyKey.savedAt';
    final hasLegacyBody = prefs.containsKey(legacyKey);
    final hasLegacySavedAt = prefs.containsKey(legacySavedAtKey);
    if (hasLegacyBody || hasLegacySavedAt) {
      var migratedToFile = false;
      if (!loadedFromFile && hasLegacyBody) {
        final legacyBody = prefs.getString(legacyKey);
        if (legacyBody != null) {
          final decoded = await compute(_decodeCachedCatalog, legacyBody);
          if (decoded != null) {
            cached = decoded.options;
            savedAt = prefs.getInt(legacySavedAtKey) ?? decoded.savedAt;
            if (dir != null && savedAt != null) {
              migratedToFile = await compute(_encodeAndWriteCatalogFile, (
                directoryPath: dir.path,
                endpoint: endpoint,
                savedAt: savedAt,
                options: cached,
              ));
            }
          }
        }
      }
      if (loadedFromFile ||
          cached == null ||
          (dir != null && (migratedToFile || savedAt == null))) {
        if (hasLegacyBody) await prefs.remove(legacyKey);
        if (hasLegacySavedAt) await prefs.remove(legacySavedAtKey);
      }
    }

    if (cached != null && savedAt != null) {
      final age = DateTime.now().millisecondsSinceEpoch - savedAt;
      if (age >= 0 && age < cacheLifetime.inMilliseconds) {
        _options[endpoint] = cached;
        return ApiResult.success(cached);
      }
    }

    final result = await ApiService().getFilterOptions(endpoint);
    if (result.isSuccess &&
        result.data!.any((option) => option.apiCode != '0')) {
      final options = result.data!;
      _options[endpoint] = options;
      if (dir != null) {
        final written = await compute(_encodeAndWriteCatalogFile, (
          directoryPath: dir.path,
          endpoint: endpoint,
          savedAt: DateTime.now().millisecondsSinceEpoch,
          options: options,
        ));
        if (written) {
          if (prefs.containsKey(legacyKey)) await prefs.remove(legacyKey);
          if (prefs.containsKey(legacySavedAtKey)) {
            await prefs.remove(legacySavedAtKey);
          }
        }
      }
      return ApiResult.success(options);
    }
    if (cached != null) {
      // Keep stale options usable offline, but retry the API next time.
      return ApiResult.success(cached);
    }
    return ApiResult.error(result.error ?? ApiError.notFound);
  }
}
