import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadithsearcher/app.dart';
import 'package:hadithsearcher/models/remote_notification.dart';
import 'package:hadithsearcher/services/notification_service.dart';
import 'package:hadithsearcher/services/shared_text_service.dart';
import 'package:hadithsearcher/services/telemetry/telemetry_service.dart';
import 'package:hadithsearcher/views/main_shell.dart';
import 'package:hadithsearcher/views/notifications/notification_history_view.dart';
import 'package:hadithsearcher/views/notifications/notification_setup_view.dart';
import 'package:hadithsearcher/views/settings/settings_view.dart';
import 'package:hadithsearcher/views/welcome/welcome_view.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'telemetry/fake_backend.dart';

class FakeNotificationPlatform implements NotificationPlatform {
  bool permissionGranted;
  String? cachedHistoryJson;
  String? historyJson;
  NotificationTapAction? pendingAction;
  void Function(NotificationTapAction action)? _handler;

  int requestPermissionCalls = 0;
  int openSettingsCalls = 0;
  int syncForegroundCalls = 0;
  final List<Map<String, Object?>> configureCalls = [];
  final List<({bool forceRefresh, bool cacheOnly})> historyCalls = [];

  FakeNotificationPlatform({
    this.permissionGranted = true,
    this.cachedHistoryJson,
    this.historyJson,
    this.pendingAction,
  });

  void emitAction(NotificationTapAction action) {
    _handler?.call(action);
  }

  @override
  Future<bool> requestPermission() async {
    requestPermissionCalls++;
    return permissionGranted;
  }

  @override
  Future<bool> hasPermission() async => permissionGranted;

  @override
  Future<void> openNotificationSettings() async {
    openSettingsCalls++;
  }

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
  Future<void> syncForeground({bool force = false}) async {
    syncForegroundCalls++;
  }

  @override
  Future<String?> getHistoryJson({
    required bool forceRefresh,
    bool cacheOnly = false,
  }) async {
    historyCalls.add((forceRefresh: forceRefresh, cacheOnly: cacheOnly));
    if (cacheOnly) return cachedHistoryJson ?? historyJson;
    return historyJson;
  }

  @override
  Future<NotificationTapAction?> consumePendingAction() async {
    final action = pendingAction;
    pendingAction = null;
    return action;
  }

  @override
  void setActionHandler(void Function(NotificationTapAction action)? handler) {
    _handler = handler;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedTextService.instance.takePendingText();
  });

  group('RemoteNotification feed parsing & routing', () {
    test('parses wrapped and bare arrays, skips malformed & duplicate IDs', () {
      const wrapped = '''
      {
        "notifications": [
          {
            "id": 1,
            "category": "hadith",
            "title": "حديث اليوم",
            "body": "خيركم من تعلم القرآن وعلمه",
            "published_at": "2026-12-25T12:00:00+02:00",
            "expires_at": "2027-01-01T12:00:00+02:00",
            "action": "search"
          },
          {
            "id": 1,
            "category": "hadith",
            "title": "duplicate",
            "body": "should be skipped",
            "published_at": "2026-12-25T12:00:00+02:00"
          },
          {
            "id": 2,
            "category": "announcement",
            "title": "News",
            "body": "Visit our page",
            "published_at": "2026-12-24T10:00:00Z",
            "action": "url",
            "url": "not-a-valid-url"
          },
          {
            "id": -5,
            "category": "hadith",
            "title": "Bad ID",
            "body": "Ignored",
            "published_at": "2026-12-24T10:00:00Z"
          }
        ]
      }
      ''';

      final items = RemoteNotification.parseFeed(wrapped);
      expect(items, hasLength(2));
      expect(items[0].id, 1);
      expect(items[0].channel, NotificationChannelType.hadiths);
      expect(items[0].action, NotificationActionType.search);

      expect(items[1].id, 2);
      expect(items[1].channel, NotificationChannelType.others);
      // Invalid URL falls back to none.
      expect(items[1].action, NotificationActionType.none);
      expect(items[1].url, isNull);

      final bare = RemoteNotification.parseFeed(
        jsonEncode([items[0].toJson()]),
      );
      expect(bare, hasLength(1));
      expect(bare.single.id, 1);
    });

    test('routes dynamic categories to Hadiths, Updates, and Others', () {
      expect(
        NotificationChannelType.fromCategory('hadith'),
        NotificationChannelType.hadiths,
      );
      expect(
        NotificationChannelType.fromCategory('UPDATE'),
        NotificationChannelType.updates,
      );
      expect(
        NotificationChannelType.fromCategory('ramadan'),
        NotificationChannelType.others,
      );
      expect(
        NotificationChannelType.fromCategory('announcement'),
        NotificationChannelType.others,
      );
    });

    test('compares semantic versions accurately', () {
      expect(compareSemanticVersions('3.0.8', '3.0.8'), 0);
      expect(compareSemanticVersions('3.0.8+270', '3.0.8'), 0);
      expect(compareSemanticVersions('3.0.10', '3.0.8'), greaterThan(0));
      expect(compareSemanticVersions('3.0.7', '3.0.8'), lessThan(0));
      expect(compareSemanticVersions('3.1.0', '3.0.99'), greaterThan(0));
    });
  });

  group('NotificationDeliveryPlanner', () {
    final now = DateTime.parse('2026-12-25T15:00:00Z');
    final baseline = DateTime.parse('2026-12-24T12:00:00Z');

    final feed = [
      // Historical (before baseline) - skipped for delivery, shown in history.
      RemoteNotification(
        id: 1,
        category: 'hadith',
        title: 'Old hadith',
        body: 'Old body',
        publishedAt: DateTime.parse('2026-12-23T12:00:00Z'),
        action: NotificationActionType.search,
      ),
      // Missed & unexpired (after baseline) - delivered & shown in history.
      RemoteNotification(
        id: 2,
        category: 'hadith',
        title: 'Missed hadith',
        body: 'Missed body',
        publishedAt: DateTime.parse('2026-12-25T08:00:00Z'),
        expiresAt: DateTime.parse('2026-12-30T08:00:00Z'),
        action: NotificationActionType.search,
      ),
      // Already delivered - not delivered again, shown in history.
      RemoteNotification(
        id: 3,
        category: 'update',
        title: 'Update 3.1.0',
        body: 'New version',
        publishedAt: DateTime.parse('2026-12-25T09:00:00Z'),
        action: NotificationActionType.update,
      ),
      // Expired after baseline - not delivered, still shown in history.
      RemoteNotification(
        id: 4,
        category: 'announcement',
        title: 'Expired notice',
        body: 'Ended',
        publishedAt: DateTime.parse('2026-12-24T15:00:00Z'),
        expiresAt: DateTime.parse('2026-12-25T10:00:00Z'),
      ),
      // Future dated - neither delivered nor shown in history.
      RemoteNotification(
        id: 5,
        category: 'hadith',
        title: 'Future hadith',
        body: 'Tomorrow',
        publishedAt: DateTime.parse('2026-12-26T12:00:00Z'),
      ),
      // Version targeted (min_version > installed) - neither delivered nor shown.
      RemoteNotification(
        id: 6,
        category: 'update',
        title: 'For newer version',
        body: 'Newer only',
        publishedAt: DateTime.parse('2026-12-25T10:00:00Z'),
        minVersion: '4.0.0',
      ),
      // Second missed & unexpired - delivered after #2.
      RemoteNotification(
        id: 7,
        category: 'hadith',
        title: 'Latest hadith',
        body: 'Latest body',
        publishedAt: DateTime.parse('2026-12-25T12:00:00Z'),
        action: NotificationActionType.search,
      ),
    ];

    test('selectForDelivery skips historical, expired, delivered, future, and version-mismatched', () {
      final deliverable = NotificationDeliveryPlanner.selectForDelivery(
        feed: feed,
        appVersion: '3.0.8',
        now: now,
        baseline: baseline,
        deliveredIds: {3},
      );
      expect(deliverable.map((e) => e.id).toList(), [2, 7]);
    });

    test('selectForHistory includes historical and expired, newest first', () {
      final history = NotificationDeliveryPlanner.selectForHistory(
        feed: feed,
        appVersion: '3.0.8',
        now: now,
      );
      expect(history.map((e) => e.id).toList(), [7, 3, 2, 4, 1]);
    });
  });

  group('UI flows', () {
    Future<TelemetryService> makeTelemetry({bool decided = true}) async {
      final prefs = await SharedPreferences.getInstance();
      if (decided) {
        await prefs.setString(
          TelemetryService.consentKey,
          const TelemetryConsent(decided: true).encode(),
        );
      }
      return TelemetryService(
        preferences: prefs,
        backend: FakeBackend(),
        policy: TelemetryPolicy.alwaysOn,
      );
    }

    NotificationService makeNotificationService(
      FakeNotificationPlatform platform, {
      Future<bool> Function(Uri)? openUrl,
    }) => NotificationService(
      platform: platform,
      packageInfo: () async => PackageInfo(
        appName: 'Hadith Searcher',
        packageName: 'com.moaymandev.hadithsearcher',
        version: '3.0.8',
        buildNumber: '270',
      ),
      openUrl: openUrl,
    );

    testWidgets('WelcomeView shows Notifications and Automatic update checks toggles and requests permission on Continue', (
      tester,
    ) async {
      final platform = FakeNotificationPlatform(permissionGranted: true);
      final notifications = makeNotificationService(platform);
      final telemetry = await makeTelemetry();
      addTearDown(telemetry.dispose);
      addTearDown(notifications.dispose);

      await tester.pumpWidget(
        HadithSearcherApp(
          initialThemeMode: ThemeMode.light,
          telemetry: telemetry,
          notificationService: notifications,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WelcomeView), findsOneWidget);
      expect(find.byKey(const Key('welcome-notifications-toggle')), findsOneWidget);
      expect(find.byKey(const Key('welcome-updates-toggle')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('complete-welcome')));
      await tester.tap(find.byKey(const Key('complete-welcome')));
      await tester.pumpAndSettle();

      expect(platform.requestPermissionCalls, 1);
      expect(platform.configureCalls.last['enabled'], isTrue);
      expect(platform.configureCalls.last['resetBaseline'], isTrue);
      expect(find.byType(MainShell), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('existing users see NotificationSetupView once and then proceed to MainShell', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'welcomeCompleted': true});
      final platform = FakeNotificationPlatform(permissionGranted: true);
      final notifications = makeNotificationService(platform);
      final telemetry = await makeTelemetry();
      addTearDown(telemetry.dispose);
      addTearDown(notifications.dispose);

      await tester.pumpWidget(
        HadithSearcherApp(
          initialThemeMode: ThemeMode.light,
          telemetry: telemetry,
          notificationService: notifications,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NotificationSetupView), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const Key('complete-notifications-setup')),
      );
      await tester.tap(find.byKey(const Key('complete-notifications-setup')));
      await tester.pumpAndSettle();

      expect(platform.requestPermissionCalls, 1);
      expect(platform.configureCalls.last['resetBaseline'], isTrue);
      expect(find.byType(MainShell), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('notificationsSetupCompleted'), isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Settings shows Automatic update checks above Notifications and Notification History; archive stays accessible when disabled', (
      tester,
    ) async {
      final now = DateTime.now();
      final feedJson = jsonEncode({
        'notifications': [
          {
            'id': 10,
            'category': 'hadith',
            'title': 'حديث اليوم',
            'body': 'خيركم من تعلم القرآن وعلمه',
            'published_at': now.subtract(const Duration(hours: 1)).toIso8601String(),
            'expires_at': now.add(const Duration(days: 7)).toIso8601String(),
            'action': 'search',
          },
          {
            'id': 9,
            'category': 'announcement',
            'title': 'إعلان قديم',
            'body': 'تفاصيل الإعلان',
            'published_at': now.subtract(const Duration(days: 2)).toIso8601String(),
            'expires_at': now.subtract(const Duration(days: 1)).toIso8601String(),
            'action': 'none',
          },
        ],
      });

      SharedPreferences.setMockInitialValues({
        'welcomeCompleted': true,
        'notificationsSetupCompleted': true,
        'notificationsEnabled': true,
      });
      final platform = FakeNotificationPlatform(historyJson: feedJson);
      final notifications = makeNotificationService(platform);
      final telemetry = await makeTelemetry();
      addTearDown(telemetry.dispose);
      addTearDown(notifications.dispose);

      await tester.pumpWidget(
        HadithSearcherApp(
          initialThemeMode: ThemeMode.light,
          telemetry: telemetry,
          notificationService: notifications,
        ),
      );
      await tester.pumpAndSettle();

      // Open Settings tab.
      await tester.tap(find.text('الإعدادات'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsView), findsOneWidget);

      // Scroll to notifications controls.
      final sectionHeading = find.text('عام');
      final notifToggle = find.byKey(const Key('settings-notifications-toggle'));
      final historyTile = find.byKey(const Key('settings-notification-history'));
      final updatesToggle = find.text('التحقق التلقائي من التحديثات');

      await tester.scrollUntilVisible(historyTile, 200);
      await tester.pumpAndSettle();

      expect(sectionHeading, findsOneWidget);
      expect(notifToggle, findsOneWidget);
      expect(historyTile, findsOneWidget);
      expect(updatesToggle, findsOneWidget);
      expect(find.byType(Divider), findsNothing);

      // Verify ordering: heading -> Automatic update checks -> Notifications -> Notification History.
      expect(
        tester.getTopLeft(sectionHeading).dy,
        lessThan(tester.getTopLeft(updatesToggle).dy),
      );
      expect(
        tester.getTopLeft(updatesToggle).dy,
        lessThan(tester.getTopLeft(notifToggle).dy),
      );
      expect(
        tester.getTopLeft(notifToggle).dy,
        lessThan(tester.getTopLeft(historyTile).dy),
      );

      // Disable notifications.
      await tester.tap(notifToggle);
      await tester.pumpAndSettle();
      expect(platform.configureCalls.last['enabled'], isFalse);

      // Notification History remains accessible even when disabled.
      await tester.tap(historyTile);
      await tester.pumpAndSettle();
      expect(find.byType(NotificationHistoryView), findsOneWidget);
      expect(find.text('حديث اليوم'), findsOneWidget);
      expect(find.text('خيركم من تعلم القرآن وعلمه'), findsOneWidget);
      // Expired entry is also visible in history.
      expect(find.text('إعلان قديم'), findsOneWidget);
      // Hadith search action is present.
      expect(find.text('البحث عن الحديث'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });

    test('loadHistory shows cached entries immediately then refreshes and keeps cache on offline failure', () async {
      final now = DateTime.parse('2026-12-25T15:00:00Z');
      final cached = jsonEncode({
        'notifications': [
          {
            'id': 1,
            'category': 'hadith',
            'title': 'Cached entry',
            'body': 'Old body',
            'published_at': '2026-12-25T10:00:00Z',
            'max_version': null,
            'min_version': null,
          },
        ],
      });
      final fresh = jsonEncode({
        'notifications': [
          {
            'id': 2,
            'category': 'hadith',
            'title': 'Fresh entry',
            'body': 'New body',
            'published_at': '2026-12-25T12:00:00Z',
          },
          {
            'id': 1,
            'category': 'hadith',
            'title': 'Cached entry',
            'body': 'Old body',
            'published_at': '2026-12-25T10:00:00Z',
          },
        ],
      });

      final platform = FakeNotificationPlatform(
        cachedHistoryJson: cached,
        historyJson: fresh,
      );
      final service = NotificationService(
        platform: platform,
        packageInfo: () async => PackageInfo(
          appName: 'Hadith Searcher',
          packageName: 'com.moaymandev.hadithsearcher',
          version: '3.0.8',
          buildNumber: '270',
        ),
        now: () => now,
      );
      addTearDown(service.dispose);

      await service.loadHistory();
      expect(platform.historyCalls, [
        (forceRefresh: false, cacheOnly: true),
        (forceRefresh: true, cacheOnly: false),
      ]);
      expect(service.history.map((e) => e.id).toList(), [2, 1]);
      expect(service.historyFailed, isFalse);

      // Offline refresh keeps previously loaded entries without failing.
      platform.historyJson = null;
      await service.loadHistory(forceRefresh: true);
      expect(service.history.map((e) => e.id).toList(), [2, 1]);
      expect(service.historyFailed, isFalse);
    });

    test('malformed action types are skipped instead of throwing', () {
      final raw = jsonEncode({
        'notifications': [
          {
            'id': 1,
            'category': 'hadith',
            'title': 'Bad action',
            'body': 'Body',
            'published_at': '2026-12-25T10:00:00Z',
            'action': 42,
          },
          {
            'id': 2,
            'category': 'hadith',
            'title': 'Valid',
            'body': 'Body',
            'published_at': '2026-12-25T11:00:00Z',
            'action': 'none',
          },
        ],
      });

      final parsed = RemoteNotification.parseFeed(raw);
      expect(parsed.map((e) => e.id).toList(), [2]);
      expect(
        NotificationTapAction.tryParse({'action': 123, 'body': 456, 'url': 789}),
        isNotNull,
      );
      expect(
        NotificationTapAction.tryParse({'action': 'url', 'url': 123}),
        isNull,
      );
    });

    test('loadHistory queues forceRefresh while an initial load is in flight', () async {
      final firstFetch = Completer<String?>();
      final platform = _DelayedHistoryPlatform(
        firstFetch: firstFetch.future,
        secondFetch: jsonEncode({
          'notifications': [
            {
              'id': 5,
              'category': 'hadith',
              'title': 'Updated',
              'body': 'Body',
              'published_at': '2026-12-25T12:00:00Z',
            },
          ],
        }),
      );
      final service = NotificationService(
        platform: platform,
        packageInfo: () async => PackageInfo(
          appName: 'Hadith Searcher',
          packageName: 'com.moaymandev.hadithsearcher',
          version: '3.0.8',
          buildNumber: '270',
        ),
        now: () => DateTime.parse('2026-12-25T15:00:00Z'),
      );
      addTearDown(service.dispose);

      final initial = service.loadHistory();
      await Future<void>.delayed(Duration.zero);
      final refresh = service.loadHistory(forceRefresh: true);
      firstFetch.complete(jsonEncode({'notifications': []}));

      await Future.wait([initial, refresh]);
      expect(platform.remoteFetches, 2);
      expect(service.history.map((e) => e.id).toList(), [5]);
    });
  });
}

class _DelayedHistoryPlatform extends FakeNotificationPlatform {
  final Future<String?> firstFetch;
  final String secondFetch;
  int remoteFetches = 0;

  _DelayedHistoryPlatform({
    required this.firstFetch,
    required this.secondFetch,
  });

  @override
  Future<String?> getHistoryJson({
    required bool forceRefresh,
    bool cacheOnly = false,
  }) {
    historyCalls.add((forceRefresh: forceRefresh, cacheOnly: cacheOnly));
    if (cacheOnly) return Future.value(null);
    remoteFetches++;
    return remoteFetches == 1 ? firstFetch : Future.value(secondFetch);
  }
}
