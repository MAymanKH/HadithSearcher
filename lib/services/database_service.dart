import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../models/hadith_citation.dart';
import '../models/hadith.dart';
import '../models/hadith_details.dart';
import 'telemetry/telemetry_service.dart';

/// Service for local SQLite database operations (favourites only).
class DatabaseService extends ChangeNotifier {
  static final DatabaseService _instance = DatabaseService._internal();
  factory DatabaseService() => _instance;
  DatabaseService._internal();

  static Database? _db;
  static Future<Database>? _opening;

  /// Get database instance, initializing if needed.
  Future<Database> get database async {
    final existing = _db;
    if (existing != null) return existing;
    final pending = _opening ??= _initDb();
    try {
      return _db ??= await pending;
    } finally {
      if (identical(_opening, pending)) _opening = null;
    }
  }

  /// Initialize the database.
  Future<Database> _initDb() async {
    final databasePath = await getDatabasesPath();
    final path = join(databasePath, 'hadithsearcher.db');

    return openDatabase(
      path,
      version: 5,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await _createSourceDetails(db);
    await db.execute('''
      CREATE TABLE favourites (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        hadithtext TEXT NOT NULL,
        hadithinfo TEXT NOT NULL,
        hadithid TEXT NOT NULL UNIQUE,
        sharhid TEXT,
        explanation TEXT,
        details TEXT,
        origins TEXT,
        hasalternate INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 5) await _createSourceDetails(db);
    // Drop settings table if upgrading from version 1
    if (oldVersion < 2) {
      await db.execute('DROP TABLE IF EXISTS settings');
    }
    if (oldVersion < 4) {
      await db.execute('ALTER TABLE favourites ADD COLUMN details TEXT');
      await db.execute('ALTER TABLE favourites ADD COLUMN origins TEXT');
    }
    if (oldVersion < 3) {
      await db.execute('ALTER TABLE favourites ADD COLUMN sharhid TEXT');
      await db.execute('ALTER TABLE favourites ADD COLUMN explanation TEXT');
      await db.execute(
        'ALTER TABLE favourites ADD COLUMN hasalternate INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  Future<void> _createSourceDetails(Database db) => db.execute(
    'CREATE TABLE source_details ('
    'kind TEXT NOT NULL, source_id TEXT NOT NULL, details TEXT NOT NULL, '
    'PRIMARY KEY (kind, source_id))',
  );

  Future<Map<String, dynamic>?> getSourceDetails(String kind, String id) async {
    final db = await database;
    final rows = await db.query(
      'source_details',
      where: 'kind = ? AND source_id = ?',
      whereArgs: [kind, id],
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : jsonDecode(rows.single['details'] as String) as Map<String, dynamic>;
  }

  Future<void> saveSourceDetails(
    String kind,
    String id,
    Map<String, dynamic> details,
  ) async {
    final db = await database;
    await db.insert('source_details', {
      'kind': kind,
      'source_id': id,
      'details': jsonEncode(details),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ==================== FAVOURITES ====================

  /// Get all favourite hadiths.
  Future<List<FavouriteHadith>> getFavourites() async {
    try {
      final db = await database;
      final results = await db.query('favourites', orderBy: 'id DESC');

      return results.map((row) => FavouriteHadith.fromDatabase(row)).toList();
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'database.getFavourites');
      return [];
    }
  }

  /// Check if a hadith is in favourites.
  Future<bool> isFavourite(String hadithId) async {
    try {
      final db = await database;
      final results = await db.query(
        'favourites',
        where: 'hadithid = ?',
        whereArgs: [hadithId],
        limit: 1,
      );
      return results.isNotEmpty;
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'database.isFavourite');
      return false;
    }
  }

  /// Add a hadith to favourites.
  Future<bool> addFavourite({
    required String hadithId,
    required String hadithText,
    required String hadithInfo,
    String? sharhId,
    bool hasAlternate = false,
    Hadith? hadith,
  }) async {
    try {
      final db = await database;
      final inserted = await TelemetryService.trace(
        'database.addFavourite',
        () => db.insert('favourites', {
          'details': hadith == null ? null : jsonEncode(hadith.toJson()),
          'hadithid': hadithId,
          'hadithtext': hadithText,
          'hadithinfo': hadithInfo,
          'sharhid': sharhId ?? hadith?.sharhId,
          'explanation': hadith?.explanation,
          'hasalternate': hasAlternate ? 1 : 0,
        }, conflictAlgorithm: ConflictAlgorithm.ignore),
      );
      if (inserted != 0) {
        TelemetryService.event('favourite_added', {'hadith_id': hadithId});
        notifyListeners();
      }
      return true;
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'database.addFavourite');
      return false;
    }
  }

  /// Remove a hadith from favourites.
  Future<bool> removeFavourite(String hadithId) async {
    try {
      final db = await database;
      final removed = await TelemetryService.trace(
        'database.removeFavourite',
        () => db.delete(
          'favourites',
          where: 'hadithid = ?',
          whereArgs: [hadithId],
        ),
      );
      if (removed > 0) {
        TelemetryService.event('favourite_removed', {'hadith_id': hadithId});
        notifyListeners();
      }
      return true;
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'database.removeFavourite');
      return false;
    }
  }

  Future<FavouriteHadith?> getFavourite(String hadithId) async {
    try {
      final db = await database;
      final rows = await db.query(
        'favourites',
        where: 'hadithid = ?',
        whereArgs: [hadithId],
        limit: 1,
      );
      return rows.isEmpty ? null : FavouriteHadith.fromDatabase(rows.first);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'database.getFavourite');
      return null;
    }
  }

  Future<bool> restoreFavourite(FavouriteHadith favourite) async {
    try {
      final db = await database;
      await db.insert(
        'favourites',
        favourite.toDatabase(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      notifyListeners();
      return true;
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'database.restoreFavourite');
      return false;
    }
  }

  Future<void> saveExplanation(
    String hadithId,
    String? sharhId,
    String explanation,
  ) async {
    try {
      final db = await database;
      final changed = await db.update(
        'favourites',
        {'sharhid': sharhId, 'explanation': explanation},
        where: 'hadithid = ?',
        whereArgs: [hadithId],
      );
      if (changed > 0) notifyListeners();
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'database.saveExplanation');
    }
  }

  Future<void> saveDetails(Hadith hadith) async {
    final db = await database;
    final changed = await db.update(
      'favourites',
      {
        'details': jsonEncode(hadith.toJson()),
        if (hadith.hasAlternateHadithSahih) 'hasalternate': 1,
      },
      where: 'hadithid = ?',
      whereArgs: [hadith.id],
    );
    if (changed > 0) notifyListeners();
  }

  Future<void> saveOrigins(String hadithId, HadithOrigins origins) async {
    final db = await database;
    final changed = await db.update(
      'favourites',
      {'origins': jsonEncode(origins.toJson())},
      where: 'hadithid = ?',
      whereArgs: [hadithId],
    );
    if (changed > 0) notifyListeners();
  }

  /// Get all favourite hadith IDs (for bulk checking).
  Future<Set<String>> getFavouriteIds() async {
    try {
      final db = await database;
      final results = await db.query('favourites', columns: ['hadithid']);
      return results.map((row) => row['hadithid'] as String).toSet();
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'database.getFavouriteIds');
      return {};
    }
  }

  /// Get all favourites ordered oldest-first so re-importing preserves order.
  Future<List<FavouriteHadith>> getFavouritesForExport() async {
    final db = await database;
    final results = await db.query('favourites', orderBy: 'id ASC');
    return results.map((row) => FavouriteHadith.fromDatabase(row)).toList();
  }

  /// Get all cached offline scholar/book source details.
  Future<List<Map<String, Object?>>> getAllSourceDetails() async {
    final db = await database;
    final rows = await db.query('source_details');
    final result = <Map<String, Object?>>[];
    for (final row in rows) {
      try {
        final decoded = jsonDecode(row['details'] as String);
        if (decoded is! Map<String, dynamic>) continue;
        result.add(<String, Object?>{
          'kind': row['kind'] as String,
          'sourceId': row['source_id'] as String,
          'details': decoded,
        });
      } catch (_) {
        continue;
      }
    }
    return result;
  }

  /// Import favourites and optional cached source details atomically.
  /// Existing favourites with the same hadithId are updated; others are kept.
  Future<void> importFavourites(
    List<FavouriteHadith> favourites, {
    List<Map<String, Object?>> sourceDetails = const [],
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final favourite in favourites) {
        final values = <String, Object?>{
          'hadithid': favourite.hadithId,
          'hadithtext': favourite.hadithText,
          'hadithinfo': favourite.hadithInfo,
          'sharhid': favourite.sharhId,
          'explanation': favourite.explanation,
          'details': favourite.details == null
              ? null
              : jsonEncode(favourite.details!.toJson()),
          'origins': favourite.origins == null
              ? null
              : jsonEncode(favourite.origins!.toJson()),
          'hasalternate': favourite.hasAlternate ? 1 : 0,
        };
        final existing = await txn.query(
          'favourites',
          columns: ['sharhid', 'explanation', 'details', 'origins', 'hasalternate'],
          where: 'hadithid = ?',
          whereArgs: [favourite.hadithId],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert('favourites', values);
        } else {
          final current = existing.single;
          await txn.update(
            'favourites',
            {
              ...values,
              'sharhid': values['sharhid'] ?? current['sharhid'],
              'explanation': values['explanation'] ?? current['explanation'],
              'details': values['details'] ?? current['details'],
              'origins': values['origins'] ?? current['origins'],
              'hasalternate':
                  favourite.hasAlternate || current['hasalternate'] == 1
                  ? 1
                  : 0,
            },
            where: 'hadithid = ?',
            whereArgs: [favourite.hadithId],
          );
        }
      }
      for (final entry in sourceDetails) {
        final kind = entry['kind'];
        final sourceId = entry['sourceId'];
        final details = entry['details'];
        if (kind is! String ||
            sourceId is! String ||
            details is! Map<String, dynamic>) {
          continue;
        }
        await txn.insert('source_details', {
          'kind': kind,
          'source_id': sourceId,
          'details': jsonEncode(details),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
    notifyListeners();
  }
}

/// Favourite hadith with stored text and info.
class FavouriteHadith {
  final int id;
  final String hadithId;
  final String hadithText;
  final String hadithInfo;
  final String? sharhId;
  final String? explanation;
  final bool _hasAlternate;
  final Hadith? details;
  final HadithOrigins? origins;

  const FavouriteHadith({
    required this.id,
    required this.hadithId,
    required this.hadithText,
    required this.hadithInfo,
    this.sharhId,
    this.explanation,
    bool hasAlternate = false,
    this.details,
    this.origins,
  }) : _hasAlternate = hasAlternate;

  bool get hasAlternate =>
      _hasAlternate || (details?.hasAlternateHadithSahih ?? false);

  bool get hasSimilarHadith => details?.hasSimilarHadith ?? false;

  bool get hasExplanation =>
      details?.hasExplanation == true ||
      (sharhId != null && sharhId!.isNotEmpty && sharhId != '0') ||
      explanation?.trim().isNotEmpty == true;

  factory FavouriteHadith.fromDatabase(Map<String, dynamic> row) {
    return FavouriteHadith(
      id: row['id'] as int,
      hadithId: row['hadithid'] as String,
      hadithText: row['hadithtext'] as String,
      hadithInfo: row['hadithinfo'] as String,
      sharhId: row['sharhid'] as String?,
      explanation: row['explanation'] as String?,
      hasAlternate: row['hasalternate'] == 1,
      details: _tryDecodeJson(row['details'], Hadith.fromJson),
      origins: _tryDecodeJson(row['origins'], HadithOrigins.fromJson),
    );
  }

  static T? _tryDecodeJson<T>(
    Object? raw,
    T Function(Map<String, dynamic>) parse,
  ) {
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? parse(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> toDatabase() => {
    'details': details == null ? null : jsonEncode(details!.toJson()),
    'origins': origins == null ? null : jsonEncode(origins!.toJson()),
    'id': id,
    'hadithid': hadithId,
    'hadithtext': hadithText,
    'hadithinfo': hadithInfo,
    'sharhid': sharhId,
    'explanation': explanation,
    'hasalternate': hasAlternate ? 1 : 0,
  };

  /// Full text for display.
  String get displayText => '$hadithText\n\n$hadithInfo';

  /// Full text for sharing.
  String get shareText {
    final citation = HadithCitation.tryParse(hadithInfo);
    return '$hadithText\n\n${citation?.combinedInfo ?? hadithInfo}';
  }
}
