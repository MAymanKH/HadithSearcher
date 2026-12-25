import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadithsearcher/l10n/localization.dart';
import 'package:hadithsearcher/models/hadith.dart';
import 'package:hadithsearcher/models/hadith_details.dart';
import 'package:hadithsearcher/models/remote_notification.dart';
import 'package:hadithsearcher/models/search_option.dart';
import 'package:hadithsearcher/models/search_params.dart';
import 'package:hadithsearcher/models/settings.dart';
import 'package:hadithsearcher/services/data_transfer_service.dart';
import 'package:hadithsearcher/services/database_service.dart';
import 'package:hadithsearcher/services/notification_service.dart';
import 'package:hadithsearcher/services/telemetry/telemetry_service.dart';
import 'package:hadithsearcher/viewmodels/search_viewmodel.dart';
import 'package:hadithsearcher/viewmodels/settings_viewmodel.dart';
import 'package:hadithsearcher/views/settings/settings_view.dart';
import 'package:hadithsearcher/widgets/app_snack_bar.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'telemetry/fake_backend.dart';

class _FakeFilePlatform implements DataTransferFilePlatform {
  String? lastSavedFileName;
  String? lastSavedContent;
  bool saveResult = true;
  String? pickResult;
  Object? saveError;
  Object? pickError;

  @override
  Future<bool> saveFile({
    required String fileName,
    required String content,
  }) async {
    if (saveError != null) throw saveError!;
    lastSavedFileName = fileName;
    lastSavedContent = content;
    return saveResult;
  }

  @override
  Future<String?> pickFile() async {
    if (pickError != null) throw pickError!;
    return pickResult;
  }
}

class _FakeNotificationPlatform implements NotificationPlatform {
  final List<Map<String, Object?>> configureCalls = [];
  bool permissionGranted = true;
  int requestPermissionCalls = 0;

  @override
  Future<void> configure({
    required bool enabled,
    required String language,
    required String feedUrl,
    required bool resetBaseline,
  }) async {
    configureCalls.add({
      'enabled': enabled,
      'language': language,
      'feedUrl': feedUrl,
      'resetBaseline': resetBaseline,
    });
  }

  @override
  Future<NotificationTapAction?> consumePendingAction() async => null;

  @override
  Future<String?> getHistoryJson({
    required bool forceRefresh,
    bool cacheOnly = false,
  }) async => null;

  @override
  Future<bool> hasPermission() async => permissionGranted;

  @override
  Future<void> openNotificationSettings() async {}

  @override
  Future<bool> requestPermission() async {
    requestPermissionCalls++;
    return permissionGranted;
  }

  @override
  void setActionHandler(void Function(NotificationTapAction action)? handler) {}

  @override
  Future<void> syncForeground({bool force = false}) async {}
}

PackageInfo _fakePackageInfo() => PackageInfo(
  appName: 'Hadith Searcher',
  packageName: 'com.moaymandev.hadithsearcher',
  version: '3.0.8',
  buildNumber: '270',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final db = DatabaseService();
  late Directory tempDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    tempDir = await Directory.systemTemp.createTemp('hadith-transfer-');
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDownAll(() async {
    final database = await db.database;
    await database.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final database = await db.database;
    await database.delete('favourites');
    await database.delete('source_details');
  });

  group('DataTransferService', () {
    test('exports and imports all four categories accurately', () async {
      final filePlatform = _FakeFilePlatform();

      final settingsVm = SettingsViewModel();
      await settingsVm.loadSettings();
      await settingsVm.setTheme(ThemePreference.dark);
      await settingsVm.setColorScheme(ColorSchemePreference.ocean);
      await settingsVm.setLanguage('en');
      await settingsVm.setFontFamily('Amiri');
      await settingsVm.setFontWeight(FontWeightPreference.normal);
      await settingsVm.setFontSize(30);
      await settingsVm.setPadding(20);
      await settingsVm.setAutomaticUpdateChecks(false);
      await settingsVm.setNotificationsEnabled(false);
      await settingsVm.setShowSearchHistory(false);

      final searchVm = SearchViewModel();
      await searchVm.init();
      await searchVm.setShowActiveFilters(true);
      searchVm.setSearchWay(SearchWay.exactMatch);
      searchVm.setSearchRange(SearchRange.qudsi);
      searchVm.setSpecialist(true);
      searchVm.setSelectedOptions(SearchFilter.grade, [
        const SearchOption('1', 'أحاديث صحيحة'),
      ]);
      searchVm.setSelectedOptions(
        SearchFilter.book,
        [SearchFilter.book.all],
        excluded: [const SearchOption('6216', 'صحيح البخاري')],
      );
      searchVm.setExcludedWords('السفر');
      await searchVm.saveAdvancedPrefs();
      await searchVm.importSearchHistory(['الصلاة', 'الزكاة']);

      const sampleHadith = Hadith(
        id: 'h-1',
        text: 'إنما الأعمال بالنيات',
        rawi: 'عمر بن الخطاب',
        mohdith: 'البخاري',
        book: 'صحيح البخاري',
        numberOrPage: '1',
        grade: 'صحيح',
        sharhId: 's-1',
        explanation: 'شرح الحديث',
        hasAlternateHadithSahih: true,
      );
      await db.addFavourite(
        hadithId: sampleHadith.id,
        hadithText: sampleHadith.text,
        hadithInfo: sampleHadith.formattedInfo,
        sharhId: sampleHadith.sharhId,
        hasAlternate: true,
        hadith: sampleHadith,
      );
      await db.saveOrigins(
        sampleHadith.id,
        const HadithOrigins([
          HadithSource(source: 'البخاري', chain: 'إسناد', text: 'متن'),
        ]),
      );
      await db.saveSourceDetails('book', '6216', {
        'name': 'صحيح البخاري',
        'author': 'البخاري',
      });

      final transfer = DataTransferService(
        filePlatform: filePlatform,
        database: db,
        now: () => DateTime.utc(2026, 12, 25),
      );

      final exported = await transfer.exportToFile(
        categories: DataCategory.all,
        settingsViewModel: settingsVm,
        searchViewModel: searchVm,
      );
      expect(exported, isTrue);
      expect(
        filePlatform.lastSavedFileName,
        'hadith_searcher_backup_2026-12-25.json',
      );
      expect(filePlatform.lastSavedContent, isNotNull);

      // Reset everything to simulate a fresh installation.
      SharedPreferences.setMockInitialValues({});
      final database = await db.database;
      await database.delete('favourites');
      await database.delete('source_details');

      final freshSettingsVm = SettingsViewModel();
      await freshSettingsVm.loadSettings();
      final freshSearchVm = SearchViewModel();
      await freshSearchVm.init();
      final freshNotifPlatform = _FakeNotificationPlatform();
      final freshNotifService = NotificationService(
        platform: freshNotifPlatform,
        packageInfo: () async => _fakePackageInfo(),
        now: () => DateTime.utc(2026, 2, 1),
      );

      filePlatform.pickResult = filePlatform.lastSavedContent;
      final backup = await transfer.pickAndParseBackup();
      expect(backup, isNotNull);
      expect(backup!.availableCategories, DataCategory.all);

      await transfer.applyBackup(
        backup: backup,
        categories: DataCategory.all,
        settingsViewModel: freshSettingsVm,
        searchViewModel: freshSearchVm,
        notificationService: freshNotifService,
      );

      // Verify settings
      expect(freshSettingsVm.settings.theme, ThemePreference.dark);
      expect(freshSettingsVm.settings.colorScheme, ColorSchemePreference.ocean);
      expect(freshSettingsVm.settings.language, 'en');
      expect(freshSettingsVm.settings.fontFamily, 'Amiri');
      expect(freshSettingsVm.settings.fontWeight, FontWeightPreference.normal);
      expect(freshSettingsVm.settings.fontSize, 30);
      expect(freshSettingsVm.settings.padding, 20);
      expect(freshSettingsVm.settings.automaticUpdateChecks, isFalse);
      expect(freshSettingsVm.settings.notificationsEnabled, isFalse);
      expect(freshSettingsVm.settings.showSearchHistory, isFalse);
      expect(freshNotifPlatform.configureCalls, isNotEmpty);

      // Verify saved hadiths + offline details
      final restoredFavs = await db.getFavourites();
      expect(restoredFavs, hasLength(1));
      expect(restoredFavs.first.hadithId, 'h-1');
      expect(restoredFavs.first.explanation, 'شرح الحديث');
      expect(restoredFavs.first.hasAlternate, isTrue);
      expect(restoredFavs.first.origins?.sources, hasLength(1));
      final restoredSource = await db.getSourceDetails('book', '6216');
      expect(restoredSource?['name'], 'صحيح البخاري');

      // Verify saved filters
      expect(freshSearchVm.showActiveFilters, isTrue);
      expect(freshSearchVm.searchWay, SearchWay.exactMatch);
      expect(freshSearchVm.searchRange, SearchRange.qudsi);
      expect(freshSearchVm.specialist, isTrue);
      expect(
        freshSearchVm.selectedOptions(SearchFilter.grade).single.apiCode,
        '1',
      );
      expect(
        freshSearchVm.excludedOptions(SearchFilter.book).single.apiCode,
        '6216',
      );
      expect(freshSearchVm.excludedWords, 'السفر');

      // Verify search history
      expect(freshSearchVm.searchHistory, ['الصلاة', 'الزكاة']);

      searchVm.dispose();
      freshSearchVm.dispose();
      freshNotifService.dispose();
    });

    test('supports partial export and selective import', () async {
      final filePlatform = _FakeFilePlatform();
      final transfer = DataTransferService(
        filePlatform: filePlatform,
        database: db,
      );

      final settingsVm = SettingsViewModel();
      await settingsVm.loadSettings();
      await settingsVm.setTheme(ThemePreference.light);
      final searchVm = SearchViewModel();
      await searchVm.init();
      await searchVm.importSearchHistory(['الصبر']);

      final json = await transfer.exportJson(
        categories: {DataCategory.settings, DataCategory.searchHistory},
        settingsViewModel: settingsVm,
        searchViewModel: searchVm,
      );

      final backup = transfer.parseBackup(json);
      expect(backup.availableCategories, {
        DataCategory.settings,
        DataCategory.searchHistory,
      });

      // Reset and apply ONLY searchHistory (leaving settings untouched).
      await settingsVm.setTheme(ThemePreference.dark);
      await searchVm.clearSearchHistory();

      await transfer.applyBackup(
        backup: backup,
        categories: {DataCategory.searchHistory},
        settingsViewModel: settingsVm,
        searchViewModel: searchVm,
      );

      expect(settingsVm.settings.theme, ThemePreference.dark);
      expect(searchVm.searchHistory, ['الصبر']);

      searchVm.dispose();
    });

    test('rejects invalid backup files', () {
      final transfer = DataTransferService(
        filePlatform: _FakeFilePlatform(),
        database: db,
      );

      expect(() => transfer.parseBackup('not json'), throwsFormatException);
      expect(() => transfer.parseBackup('{}'), throwsFormatException);
      expect(
        () => transfer.parseBackup(
          jsonEncode({'app': 'OtherApp', 'schemaVersion': 1, 'data': {}}),
        ),
        throwsFormatException,
      );
      expect(
        () => transfer.parseBackup(
          jsonEncode({'app': 'HadithSearcher', 'schemaVersion': 1, 'data': {}}),
        ),
        throwsFormatException,
      );
      expect(
        () => transfer.parseBackup(
          jsonEncode({
            'app': 'HadithSearcher',
            'schemaVersion': 99,
            'data': {'searchHistory': ['a']},
          }),
        ),
        throwsFormatException,
      );
    });

    test('skips malformed sourceDetails and preserves existing offline details on import', () async {
      final transfer = DataTransferService(
        filePlatform: _FakeFilePlatform(),
        database: db,
      );
      const richHadith = Hadith(
        id: 'preserve-1',
        text: 'نص',
        rawi: 'راو',
        mohdith: 'محدث',
        book: 'كتاب',
        numberOrPage: '1',
        grade: 'صحيح',
        explanation: 'شرح محلي',
        hasAlternateHadithSahih: true,
      );
      await db.addFavourite(
        hadithId: richHadith.id,
        hadithText: richHadith.text,
        hadithInfo: richHadith.formattedInfo,
        hadith: richHadith,
        hasAlternate: true,
      );

      final backup = transfer.parseBackup(
        jsonEncode({
          'app': 'HadithSearcher',
          'schemaVersion': 1,
          'data': {
            'savedHadiths': {
              'favourites': [
                {
                  'hadithId': 'preserve-1',
                  'hadithText': 'نص',
                  'hadithInfo': richHadith.formattedInfo,
                },
              ],
              'sourceDetails': [
                {
                  'kind': 'book',
                  'sourceId': 'bad',
                  'details': {'name': 123},
                },
                {
                  'kind': 'other',
                  'sourceId': 'x',
                  'details': {'name': 'ignored'},
                },
              ],
            },
          },
        }),
      );
      expect(backup.sourceDetails, isEmpty);

      final settingsVm = SettingsViewModel();
      await settingsVm.loadSettings();
      final searchVm = SearchViewModel();
      await searchVm.init();
      await transfer.applyBackup(
        backup: backup,
        categories: {DataCategory.savedHadiths},
        settingsViewModel: settingsVm,
        searchViewModel: searchVm,
      );

      final restored = (await db.getFavourite('preserve-1'))!;
      expect(restored.explanation, 'شرح محلي');
      expect(restored.details?.id, 'preserve-1');
      expect(restored.hasAlternate, isTrue);
      searchVm.dispose();
    });

    test('importing enabled notifications enforces OS permission and resets baseline', () async {
      final transfer = DataTransferService(
        filePlatform: _FakeFilePlatform(),
        database: db,
      );
      final settingsVm = SettingsViewModel();
      await settingsVm.loadSettings();
      await settingsVm.setNotificationsEnabled(false);
      final searchVm = SearchViewModel();
      await searchVm.init();

      final deniedPlatform = _FakeNotificationPlatform()
        ..permissionGranted = false;
      final deniedNotifications = NotificationService(
        platform: deniedPlatform,
        packageInfo: () async => _fakePackageInfo(),
      );
      final backup = transfer.parseBackup(
        jsonEncode({
          'app': 'HadithSearcher',
          'schemaVersion': 1,
          'data': {
            'settings': const AppSettings(notificationsEnabled: true).toJson(),
          },
        }),
      );

      await transfer.applyBackup(
        backup: backup,
        categories: {DataCategory.settings},
        settingsViewModel: settingsVm,
        searchViewModel: searchVm,
        notificationService: deniedNotifications,
      );
      expect(deniedPlatform.requestPermissionCalls, 1);
      expect(settingsVm.settings.notificationsEnabled, isFalse);
      expect(deniedPlatform.configureCalls.last['enabled'], isFalse);

      final grantedPlatform = _FakeNotificationPlatform()
        ..permissionGranted = true;
      final grantedNotifications = NotificationService(
        platform: grantedPlatform,
        packageInfo: () async => _fakePackageInfo(),
      );
      await transfer.applyBackup(
        backup: backup,
        categories: {DataCategory.settings},
        settingsViewModel: settingsVm,
        searchViewModel: searchVm,
        notificationService: grantedNotifications,
      );
      expect(settingsVm.settings.notificationsEnabled, isTrue);
      expect(grantedPlatform.configureCalls.last['enabled'], isTrue);
      expect(grantedPlatform.configureCalls.last['resetBaseline'], isTrue);

      searchVm.dispose();
      deniedNotifications.dispose();
      grantedNotifications.dispose();
    });
  });

  group('SettingsView export and import UI', () {
    Future<void> pumpSettings(
      WidgetTester tester, {
      required SettingsViewModel settingsVm,
      required SearchViewModel searchVm,
      required DataTransferService transfer,
      required NotificationService notifications,
      bool showPrivacy = true,
    }) async {
      final prefs = await SharedPreferences.getInstance();
      final telemetry = TelemetryService(
        preferences: prefs,
        backend: FakeBackend(),
        policy: showPrivacy ? TelemetryPolicy.optIn : TelemetryPolicy.alwaysOn,
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: telemetry),
            ChangeNotifierProvider.value(value: settingsVm),
            ChangeNotifierProvider.value(value: searchVm),
            ChangeNotifierProvider.value(value: notifications),
            Provider.value(value: transfer),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const AppScaffoldMessenger(child: SettingsView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('places export and import tiles just above telemetry tile', (
      tester,
    ) async {
      final settingsVm = SettingsViewModel();
      await settingsVm.loadSettings();
      await settingsVm.setLanguage('en');
      final searchVm = SearchViewModel();
      await searchVm.init();
      final notifications = NotificationService(
        platform: _FakeNotificationPlatform(),
        packageInfo: () async => _fakePackageInfo(),
      );
      final transfer = DataTransferService(
        filePlatform: _FakeFilePlatform(),
        database: db,
      );

      await pumpSettings(
        tester,
        settingsVm: settingsVm,
        searchVm: searchVm,
        transfer: transfer,
        notifications: notifications,
      );

      final exportTile = find.byKey(const Key('settings-export-data'));
      final importTile = find.byKey(const Key('settings-import-data'));
      final privacyTile = find.text('Privacy and optional analytics');

      await tester.scrollUntilVisible(privacyTile, 200);
      await tester.pumpAndSettle();

      expect(exportTile, findsOneWidget);
      expect(importTile, findsOneWidget);
      expect(privacyTile, findsOneWidget);

      final exportY = tester.getTopLeft(exportTile).dy;
      final importY = tester.getTopLeft(importTile).dy;
      final privacyY = tester.getTopLeft(privacyTile).dy;
      expect(exportY, lessThan(importY));
      expect(importY, lessThan(privacyY));

      searchVm.dispose();
      notifications.dispose();
    });

    testWidgets('export sheet lets user choose categories and exports file', (
      tester,
    ) async {
      final filePlatform = _FakeFilePlatform();
      final settingsVm = SettingsViewModel();
      await settingsVm.loadSettings();
      await settingsVm.setLanguage('en');
      final searchVm = SearchViewModel();
      await searchVm.init();
      final notifications = NotificationService(
        platform: _FakeNotificationPlatform(),
        packageInfo: () async => _fakePackageInfo(),
      );
      final transfer = DataTransferService(
        filePlatform: filePlatform,
        database: db,
      );

      await pumpSettings(
        tester,
        settingsVm: settingsVm,
        searchVm: searchVm,
        transfer: transfer,
        notifications: notifications,
      );

      final exportTile = find.byKey(const Key('settings-export-data'));
      await tester.scrollUntilVisible(exportTile, 200);
      await tester.ensureVisible(exportTile);
      await tester.pumpAndSettle();
      await tester.tap(exportTile);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('data-transfer-all')), findsOneWidget);
      expect(find.byKey(const Key('data-transfer-settings')), findsOneWidget);
      expect(
        find.byKey(const Key('data-transfer-savedHadiths')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('data-transfer-savedFilters')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('data-transfer-searchHistory')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('data-transfer-notificationHistory')),
        findsNothing,
      );

      // Uncheck All -> confirm button disabled.
      await tester.tap(find.byKey(const Key('data-transfer-all')));
      await tester.pumpAndSettle();
      final disabledButton = tester.widget<FilledButton>(
        find.byKey(const Key('data-transfer-confirm')),
      );
      expect(disabledButton.onPressed, isNull);

      // Select only Settings and Search history.
      await tester.tap(find.byKey(const Key('data-transfer-settings')));
      await tester.tap(find.byKey(const Key('data-transfer-searchHistory')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('data-transfer-confirm')));
      await tester.pumpAndSettle();

      expect(filePlatform.lastSavedContent, isNotNull);
      final parsed = transfer.parseBackup(filePlatform.lastSavedContent!);
      expect(parsed.availableCategories, {
        DataCategory.settings,
        DataCategory.searchHistory,
      });
      expect(find.text('Data exported.'), findsOneWidget);

      searchVm.dispose();
      notifications.dispose();
    });

    testWidgets(
      'import sheet shows available categories and applies chosen data',
      (tester) async {
        final filePlatform = _FakeFilePlatform()
          ..pickResult = jsonEncode({
            'app': 'HadithSearcher',
            'schemaVersion': 1,
            'data': {
              'settings': const AppSettings(
                theme: ThemePreference.dark,
                language: 'en',
                fontSize: 40,
              ).toJson(),
              'searchHistory': ['الإخلاص'],
            },
          });

        final settingsVm = SettingsViewModel();
        await settingsVm.loadSettings();
        await settingsVm.setLanguage('en');
        final searchVm = SearchViewModel();
        await searchVm.init();
        final notifications = NotificationService(
          platform: _FakeNotificationPlatform(),
          packageInfo: () async => _fakePackageInfo(),
        );
        final transfer = DataTransferService(
          filePlatform: filePlatform,
          database: db,
        );

        await pumpSettings(
          tester,
          settingsVm: settingsVm,
          searchVm: searchVm,
          transfer: transfer,
          notifications: notifications,
        );

        final importTile = find.byKey(const Key('settings-import-data'));
        await tester.scrollUntilVisible(importTile, 200);
        await tester.ensureVisible(importTile);
        await tester.pumpAndSettle();
        await tester.tap(importTile);
        await tester.pumpAndSettle();

        // Unavailable category tile is disabled.
        final savedHadithsTile = tester.widget<ListTile>(
          find.descendant(
            of: find.byKey(const Key('data-transfer-savedHadiths')),
            matching: find.byType(ListTile),
          ),
        );
        expect(savedHadithsTile.enabled, isFalse);

        // Confirm importing all available categories.
        await tester.tap(find.byKey(const Key('data-transfer-confirm')));
        await tester.pumpAndSettle();

        expect(settingsVm.settings.theme, ThemePreference.dark);
        expect(settingsVm.settings.fontSize, 40);
        expect(searchVm.searchHistory, ['الإخلاص']);
        expect(find.text('Data imported.'), findsOneWidget);

        searchVm.dispose();
        notifications.dispose();
      },
    );

    testWidgets('shows error snackbar when importing invalid backup file', (
      tester,
    ) async {
      final filePlatform = _FakeFilePlatform()..pickResult = 'broken-json';
      final settingsVm = SettingsViewModel();
      await settingsVm.loadSettings();
      await settingsVm.setLanguage('en');
      final searchVm = SearchViewModel();
      await searchVm.init();
      final notifications = NotificationService(
        platform: _FakeNotificationPlatform(),
        packageInfo: () async => _fakePackageInfo(),
      );
      final transfer = DataTransferService(
        filePlatform: filePlatform,
        database: db,
      );

      await pumpSettings(
        tester,
        settingsVm: settingsVm,
        searchVm: searchVm,
        transfer: transfer,
        notifications: notifications,
      );

      final importTile = find.byKey(const Key('settings-import-data'));
      await tester.scrollUntilVisible(importTile, 200);
      await tester.ensureVisible(importTile);
      await tester.pumpAndSettle();
      await tester.tap(importTile);
      await tester.pumpAndSettle();

      expect(find.text('This file is not a valid backup.'), findsOneWidget);
      expect(find.byKey(const Key('data-transfer-confirm')), findsNothing);

      searchVm.dispose();
      notifications.dispose();
    });
  });
}
