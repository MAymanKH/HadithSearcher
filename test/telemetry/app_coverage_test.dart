import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadithsearcher/l10n/localization.dart';
import 'package:hadithsearcher/models/remote_notification.dart';
import 'package:hadithsearcher/models/settings.dart';
import 'package:hadithsearcher/services/api_service.dart';
import 'package:hadithsearcher/services/notification_service.dart';
import 'package:hadithsearcher/services/settings_service.dart';
import 'package:hadithsearcher/services/telemetry/telemetry_service.dart';
import 'package:hadithsearcher/services/update_service.dart';
import 'package:hadithsearcher/viewmodels/search_viewmodel.dart';
import 'package:hadithsearcher/viewmodels/settings_viewmodel.dart';
import 'package:hadithsearcher/views/about/about_view.dart';
import 'package:hadithsearcher/views/main_shell.dart';
import 'package:hadithsearcher/views/notifications/notification_history_view.dart';
import 'package:hadithsearcher/views/search/search_view.dart';
import 'package:hadithsearcher/views/welcome/welcome_view.dart';
import 'package:hadithsearcher/widgets/hadith_reading_sheet.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TelemetryService telemetry;
  late FakeBackend backend;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    backend = FakeBackend();
    telemetry = TelemetryService(
      preferences: await SharedPreferences.getInstance(),
      backend: backend,
    );
    TelemetryService.instance = telemetry;
    await telemetry.save(diagnostics: true, analytics: true);
  });

  tearDown(() {
    TelemetryService.instance = null;
    telemetry.dispose();
  });

  test(
    'settings fallback reports its failure and still returns defaults',
    () async {
      await telemetry.preferences.setInt('theme', 42);
      final settings = await SettingsService().getSettings();
      expect(settings.themeMode, ThemeMode.system);
      expect(backend.reports, ['settings.getSettings']);
    },
  );

  test('update failures are reported without blocking app use', () async {
    final updates = UpdateService(
      channel: UpdateChannel.play,
      packageInfo: () async => PackageInfo(
        appName: 'Hadith Searcher',
        packageName: UpdateService.packageName,
        version: '1.0.0',
        buildNumber: '1',
      ),
      playVersion: () async => throw StateError('Store unavailable'),
    );
    addTearDown(updates.dispose);
    expect(await updates.check(), isEmpty);
    expect(updates.failed, true);
    expect(backend.reports, ['updates.play.check']);
  });

  test('F-Droid gateway timeout preserves the GitHub update', () async {
    var fdroidRequests = 0;
    final updates = UpdateService(
      channel: UpdateChannel.foss,
      packageInfo: () async => PackageInfo(
        appName: 'Hadith Searcher',
        packageName: UpdateService.packageName,
        version: '3.0.7',
        buildNumber: '261',
      ),
      supportedAbis: () async => ['arm64-v8a'],
      get: (url) async {
        if (url.host == 'f-droid.org') {
          fdroidRequests++;
          return http.Response('', 504);
        }
        return http.Response('''{
          "draft": false,
          "prerelease": false,
          "tag_name": "3.0.8",
          "assets": [{
            "state": "uploaded",
            "name": "HadithSearcher-3.0.8+271-foss-arm64-v8a.apk"
          }]
        }''', 200);
      },
    );
    addTearDown(updates.dispose);
    expect((await updates.check()).single.source, UpdateSource.github);
    expect(fdroidRequests, 2);
    expect(updates.failed, isTrue);
    expect(backend.reports, isEmpty);
  });

  test(
    'Play unavailable is handled without filing an application error',
    () async {
      final updates = UpdateService(
        channel: UpdateChannel.play,
        packageInfo: () async => PackageInfo(
          appName: 'Hadith Searcher',
          packageName: UpdateService.packageName,
          version: '1.0.0',
          buildNumber: '1',
        ),
        playVersion: () async => throw PlatformException(
          code: 'play_update_unavailable',
          details: -10,
        ),
      );
      addTearDown(updates.dispose);
      expect(await updates.check(), isEmpty);
      expect(updates.failed, isTrue);
      expect(backend.reports, isEmpty);
    },
  );

  for (final fallbackSucceeds in [true, false]) {
    testWidgets(
      'About handles a missing browser (fallback succeeds: $fallbackSucceeds)',
      (tester) async {
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        final messenger = tester.binding.defaultBinaryMessenger;
        final webViewAttempts = <bool>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          final useWebView = call.arguments['useWebView'] as bool;
          webViewAttempts.add(useWebView);
          if (!useWebView) throw PlatformException(code: 'ACTIVITY_NOT_FOUND');
          return fallbackSucceeds;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final updates = UpdateService();
        addTearDown(updates.dispose);
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: updates,
            child: const MaterialApp(
              locale: Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AboutView(),
            ),
          ),
        );
        await tester.tap(find.byIcon(Icons.code_rounded));
        await tester.pumpAndSettle();
        expect(webViewAttempts, [false, true]);
        expect(tester.takeException(), isNull);
        expect(
          find.text('Unexpected error'),
          fallbackSucceeds ? findsNothing : findsOneWidget,
        );
        expect(backend.reports, fallbackSucceeds ? [] : ['about.open_link']);
      },
    );
  }

  test('language changes are captured only after a successful save', () async {
    final settings = SettingsViewModel();
    addTearDown(settings.dispose);
    await settings.setLanguage('en');
    expect(backend.events, ['language_changed']);
    expect(backend.properties.single, {'language': 'en'});
    await telemetry.save(diagnostics: false, analytics: false);
    await settings.setLanguage('ar');
    expect(backend.events, ['language_changed']);
  });

  testWidgets('offline explanation views are tracked without an API call', (
    tester,
  ) async {
    final settings = SettingsViewModel();
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showExplanationSheet(
                  context,
                  load: () async => ApiResult.success('Saved explanation'),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Saved explanation'), findsOneWidget);
    expect(backend.events, ['explanation_opened']);
  });

  testWidgets('welcome screen respects the current analytics choice', (
    tester,
  ) async {
    final settings = SettingsViewModel();
    addTearDown(settings.dispose);
    Future<void> mount(Key key) => tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settings,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: WelcomeView(key: key),
        ),
      ),
    );
    await mount(const ValueKey('enabled'));
    expect(backend.events, ['screen_viewed']);
    expect(backend.properties.single, {'screen': 'welcome'});
    await telemetry.save(diagnostics: false, analytics: false);
    await mount(const ValueKey('disabled'));
    expect(backend.events, ['screen_viewed']);
  });

  test('notification service reports loadHistory and syncForeground errors', () async {
    final platform = _FailingNotificationPlatform();
    final notifications = NotificationService(
      platform: platform,
      packageInfo: () async => PackageInfo(
        appName: 'Hadith Searcher',
        packageName: UpdateService.packageName,
        version: '3.0.8',
        buildNumber: '270',
      ),
    );
    addTearDown(notifications.dispose);

    await notifications.syncForeground();
    await notifications.loadHistory();

    expect(backend.reports, [
      'notifications.syncForeground',
      'notifications.loadHistory',
    ]);
  });

  testWidgets('notification history tracks actions and reports link failures', (
    tester,
  ) async {
    final platform = _StaticHistoryPlatform('''{
      "notifications": [{
        "id": 42,
        "category": "announcement",
        "title": "News",
        "body": "Read more",
        "published_at": "2026-12-24T10:00:00Z",
        "action": "url",
        "url": "https://example.com/news"
      }]
    }''');
    final notifications = NotificationService(
      platform: platform,
      packageInfo: () async => PackageInfo(
        appName: 'Hadith Searcher',
        packageName: UpdateService.packageName,
        version: '3.0.8',
        buildNumber: '270',
      ),
      openUrl: (_) async => throw StateError('No browser'),
    );
    final settings = SettingsViewModel();
    addTearDown(notifications.dispose);
    addTearDown(settings.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: notifications),
          ChangeNotifierProvider.value(value: settings),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NotificationHistoryView(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open link'));
    await tester.pumpAndSettle();

    expect(backend.events, ['screen_viewed', 'notification_history_action']);
    expect(backend.properties.last, {
      'action': 'url',
      'category': 'others',
      'notification_id': 42,
    });
    expect(backend.reports, ['notifications.open_link']);
    expect(backend.reportDetails.single, {'host': 'example.com'});
  });

  test(
    'search history preference, removal, clear, and corrupt load telemetry exclude query text',
    () async {
      final settings = SettingsViewModel();
      addTearDown(settings.dispose);
      await settings.setShowSearchHistory(false);
      expect(backend.events, ['search_history_preference_changed']);
      expect(backend.properties.last, {'enabled': false});

      await telemetry.preferences.setStringList('searchHistory', [
        'secret query one',
        'secret query two',
      ]);
      final search = SearchViewModel();
      addTearDown(search.dispose);
      await search.init();

      await search.removeSearchHistoryItem('secret query one');
      await search.clearSearchHistory();

      expect(backend.events, [
        'search_history_preference_changed',
        'search_history_item_removed',
        'search_history_cleared',
      ]);
      expect(backend.properties[1], {'remaining_count': 1});
      expect(backend.properties[2], {'cleared_count': 1});
      for (final props in backend.properties) {
        expect(props.toString(), isNot(contains('secret query')));
      }

      await telemetry.preferences.setInt('searchHistory', 99);
      final corrupt = SearchViewModel();
      addTearDown(corrupt.dispose);
      await corrupt.init();
      expect(corrupt.searchHistory, isEmpty);
      expect(backend.reports, contains('search.loadHistory'));
    },
  );

  testWidgets(
    'selecting a search history item emits metadata without the query text',
    (tester) async {
      await telemetry.preferences.setStringList('searchHistory', [
        'private first query',
        'private second query',
      ]);
      final search = SearchViewModel();
      final settings = SettingsViewModel();
      addTearDown(search.dispose);
      addTearDown(settings.dispose);
      await settings.loadSettings();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: search),
            ChangeNotifierProvider.value(value: settings),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SearchView(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final field = find.byType(TextField);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'second');
      await tester.pumpAndSettle();

      await http.runWithClient(
        () async {
          await tester.tap(find.text('private second query'));
          await tester.pumpAndSettle();
        },
        () => _EmptySearchClient(),
      );

      final selectedIndex = backend.events.indexOf('search_history_selected');
      expect(selectedIndex, isNonNegative);
      expect(backend.properties[selectedIndex], {
        'position': 0,
        'filtered': true,
        'history_count': 2,
      });
      expect(
        backend.properties[selectedIndex].toString(),
        isNot(contains('private')),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('main shell emits a settings_snapshot with all current settings', (
    tester,
  ) async {
    final settings = SettingsViewModel();
    final search = SearchViewModel();
    addTearDown(settings.dispose);
    addTearDown(search.dispose);
    await settings.loadSettings();
    await settings.setTheme(ThemePreference.dark);
    await settings.setShowSearchHistory(false);
    backend.events.clear();
    backend.properties.clear();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: search),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MainShell(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final index = backend.events.indexOf('settings_snapshot');
    expect(index, isNonNegative);
    expect(backend.properties[index], {
      'theme': 'dark',
      'color_scheme': 'classic',
      'language': 'ar',
      'font_family': 'Roboto',
      'font_weight': 'bold',
      'font_size': 20,
      'padding': 10,
      'automatic_update_checks': true,
      'notifications_enabled': true,
      'show_search_history': false,
    });
    await tester.pumpWidget(const SizedBox());
  });
}

class _EmptySearchClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = '{"metadata":{"hasNextPage":false},"data":[]}';
    return http.StreamedResponse(
      Stream.value(body.codeUnits),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

class _FailingNotificationPlatform implements NotificationPlatform {
  @override
  Future<void> configure({
    required bool enabled,
    required String language,
    required String feedUrl,
    required bool resetBaseline,
  }) async => throw StateError('configure failed');

  @override
  Future<NotificationTapAction?> consumePendingAction() async => null;

  @override
  Future<String?> getHistoryJson({
    required bool forceRefresh,
    bool cacheOnly = false,
  }) async => throw StateError('history failed');

  @override
  Future<bool> hasPermission() async => false;

  @override
  Future<void> openNotificationSettings() async {}

  @override
  Future<bool> requestPermission() async => false;

  @override
  void setActionHandler(void Function(NotificationTapAction action)? handler) {}

  @override
  Future<void> syncForeground({bool force = false}) async =>
      throw StateError('sync failed');
}

class _StaticHistoryPlatform extends _FailingNotificationPlatform {
  final String json;
  _StaticHistoryPlatform(this.json);

  @override
  Future<String?> getHistoryJson({
    required bool forceRefresh,
    bool cacheOnly = false,
  }) async => json;
}
