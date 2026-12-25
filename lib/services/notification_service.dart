import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/constants/app_config.dart';
import '../models/remote_notification.dart';
import 'retry_get.dart';
import 'telemetry/telemetry_service.dart';

/// Platform bridge to Android WorkManager and native local notifications.
abstract class NotificationPlatform {
  Future<bool> requestPermission();
  Future<bool> hasPermission();
  Future<void> openNotificationSettings();
  Future<void> configure({
    required bool enabled,
    required String language,
    required String feedUrl,
    required bool resetBaseline,
  });
  Future<void> syncForeground({bool force = false});
  Future<String?> getHistoryJson({
    required bool forceRefresh,
    bool cacheOnly = false,
  });
  Future<NotificationTapAction?> consumePendingAction();
  void setActionHandler(void Function(NotificationTapAction action)? handler);
}

class MethodChannelNotificationPlatform implements NotificationPlatform {
  static const channel = MethodChannel('hadithsearcher/notifications');

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Future<bool> requestPermission() async {
    if (!_isAndroid) return true;
    try {
      return await channel.invokeMethod<bool>('requestPermission') ?? true;
    } on MissingPluginException {
      return true;
    }
  }

  @override
  Future<bool> hasPermission() async {
    if (!_isAndroid) return true;
    try {
      return await channel.invokeMethod<bool>('hasPermission') ?? true;
    } on MissingPluginException {
      return true;
    }
  }

  @override
  Future<void> openNotificationSettings() async {
    if (!_isAndroid) return;
    try {
      await channel.invokeMethod<void>('openNotificationSettings');
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }

  @override
  Future<void> configure({
    required bool enabled,
    required String language,
    required String feedUrl,
    required bool resetBaseline,
  }) async {
    if (!_isAndroid) return;
    try {
      await channel.invokeMethod<void>('configure', {
        'enabled': enabled,
        'language': language,
        'feedUrl': feedUrl,
        'resetBaseline': resetBaseline,
      });
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }

  @override
  Future<void> syncForeground({bool force = false}) async {
    if (!_isAndroid) return;
    try {
      await channel.invokeMethod<void>('syncForeground', {'force': force});
    } on MissingPluginException {
      // No-op on unsupported platforms.
    }
  }

  @override
  Future<String?> getHistoryJson({
    required bool forceRefresh,
    bool cacheOnly = false,
  }) async {
    if (!_isAndroid) return null;
    try {
      return await channel.invokeMethod<String>('getHistoryJson', {
        'forceRefresh': forceRefresh,
        'cacheOnly': cacheOnly,
      });
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<NotificationTapAction?> consumePendingAction() async {
    if (!_isAndroid) return null;
    try {
      final raw = await channel.invokeMethod<Object>('consumePendingAction');
      return NotificationTapAction.tryParse(raw);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  void setActionHandler(void Function(NotificationTapAction action)? handler) {
    if (handler == null) {
      channel.setMethodCallHandler(null);
      return;
    }
    channel.setMethodCallHandler((call) async {
      if (call.method == 'notificationAction') {
        final action = NotificationTapAction.tryParse(call.arguments);
        if (action != null) handler(action);
      }
    });
  }
}

/// Manages remote notification scheduling, foreground checks, history cache,
/// and notification tap action routing.
class NotificationService extends ChangeNotifier {
  final NotificationPlatform _platform;
  final Future<PackageInfo> Function() _packageInfo;
  final Future<http.Response> Function(Uri) _httpGet;
  final DateTime Function() _now;
  final String feedUrl;
  final Future<bool> Function(Uri) openUrl;

  NotificationTapAction? _pendingAction;
  int _actionRevision = 0;
  List<RemoteNotification> _history = const [];
  bool _isLoadingHistory = false;
  bool _historyFailed = false;
  bool _disposed = false;
  Future<void>? _activeHistoryLoad;
  bool _pendingForceRefresh = false;

  int get actionRevision => _actionRevision;
  List<RemoteNotification> get history => _history;
  bool get isLoadingHistory => _isLoadingHistory;
  bool get historyFailed => _historyFailed;

  NotificationService({
    NotificationPlatform? platform,
    Future<PackageInfo> Function()? packageInfo,
    Future<http.Response> Function(Uri)? httpGet,
    DateTime Function()? now,
    this.feedUrl = notificationsFeedUrl,
    Future<bool> Function(Uri)? openUrl,
  }) : _platform = platform ?? MethodChannelNotificationPlatform(),
       _packageInfo = packageInfo ?? PackageInfo.fromPlatform,
       _httpGet = httpGet ?? http.get,
       _now = now ?? DateTime.now,
       openUrl =
           openUrl ??
           ((url) => launchUrl(url, mode: LaunchMode.externalApplication));

  @override
  void dispose() {
    _disposed = true;
    _platform.setActionHandler(null);
    super.dispose();
  }

  Future<void> initialize({
    required bool enabled,
    required String language,
    required bool setupCompleted,
  }) async {
    _platform.setActionHandler(_receiveAction);
    final initialAction = await _platform.consumePendingAction();
    if (initialAction != null) {
      _receiveAction(initialAction);
    }
    if (setupCompleted) {
      await _platform.configure(
        enabled: enabled,
        language: language,
        feedUrl: feedUrl,
        resetBaseline: false,
      );
    }
  }

  void _receiveAction(NotificationTapAction action) {
    if (_disposed) return;
    _pendingAction = action;
    _actionRevision++;
    notifyListeners();
  }

  NotificationTapAction? takePendingAction() {
    final action = _pendingAction;
    _pendingAction = null;
    return action;
  }

  Future<bool> requestPermission() async {
    try {
      return await _platform.requestPermission();
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'notifications.requestPermission');
      return false;
    }
  }

  Future<bool> hasPermission() async {
    try {
      return await _platform.hasPermission();
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'notifications.hasPermission');
      return false;
    }
  }

  Future<void> openNotificationSettings() async {
    try {
      await _platform.openNotificationSettings();
    } catch (error, stack) {
      TelemetryService.report(
        error,
        stack,
        'notifications.openNotificationSettings',
      );
    }
  }

  /// Applies notification enabled state and language to the native scheduler.
  /// Pass [resetBaseline] = true on first setup, migration, or re-enabling so
  /// historical notifications are skipped.
  Future<void> configure({
    required bool enabled,
    required String language,
    required bool resetBaseline,
  }) async {
    try {
      await _platform.configure(
        enabled: enabled,
        language: language,
        feedUrl: feedUrl,
        resetBaseline: resetBaseline,
      );
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'notifications.configure');
      rethrow;
    }
  }

  /// Runs a foreground notification check subject to the 30-minute cooldown.
  Future<void> syncForeground({bool force = false}) async {
    try {
      await _platform.syncForeground(force: force);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'notifications.syncForeground');
    }
  }

  /// Loads Notification History: returns all published, applicable entries
  /// (including expired ones and entries predating installation), sorted newest
  /// first, cached for offline access.
  ///
  /// When [forceRefresh] is false, cached entries are displayed immediately
  /// before revalidating against the remote feed in the same call.
  Future<void> loadHistory({bool forceRefresh = false}) {
    if (_activeHistoryLoad != null) {
      if (forceRefresh) _pendingForceRefresh = true;
      return _activeHistoryLoad!;
    }
    final load = _runLoadHistory(forceRefresh: forceRefresh);
    _activeHistoryLoad = load;
    load.whenComplete(() {
      if (identical(_activeHistoryLoad, load)) {
        _activeHistoryLoad = null;
      }
    });
    return load;
  }

  Future<void> _runLoadHistory({required bool forceRefresh}) async {
    _isLoadingHistory = true;
    _historyFailed = false;
    if (!_disposed) notifyListeners();

    try {
      var effectiveForceRefresh = forceRefresh;
      do {
        _pendingForceRefresh = false;
        await TelemetryService.trace('notifications.loadHistory', () async {
          final info = await _packageInfo();
          final appVersion = info.version;

          if (!effectiveForceRefresh) {
            final cachedJson = await _platform.getHistoryJson(
              forceRefresh: false,
              cacheOnly: true,
            );
            if (cachedJson != null && cachedJson.trim().isNotEmpty) {
              _applyHistoryJson(cachedJson, appVersion);
              if (!_disposed) notifyListeners();
            }
          }

          String? rawJson = await _platform.getHistoryJson(
            forceRefresh: true,
            cacheOnly: false,
          );

          // Fallback for non-Android platforms or widget tests without a native bridge.
          final shouldUseDartFallback =
              rawJson == null &&
              _platform is MethodChannelNotificationPlatform &&
              (kIsWeb || !Platform.isAndroid);
          if (shouldUseDartFallback) {
            try {
              final uri = Uri.parse(feedUrl);
              final response = await retryGet(
                () => _httpGet(uri),
                const Duration(seconds: 10),
              );
              if (response.statusCode == 200) {
                rawJson = utf8.decode(response.bodyBytes);
              } else {
                TelemetryService.report(
                  StateError('Notification history HTTP failure'),
                  StackTrace.current,
                  'notifications.loadHistory',
                  details: {
                    'status_code': response.statusCode,
                    'host': uri.host,
                  },
                );
                if (_history.isEmpty) {
                  _historyFailed = true;
                }
              }
            } catch (_) {
              if (_history.isEmpty) {
                _historyFailed = true;
              }
            }
          }

          if (rawJson != null && rawJson.trim().isNotEmpty) {
            _applyHistoryJson(rawJson, appVersion);
          } else if (_history.isEmpty) {
            _historyFailed = rawJson == null;
          }
        });
        effectiveForceRefresh = true;
      } while (_pendingForceRefresh && !_disposed);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'notifications.loadHistory');
      if (_history.isEmpty) {
        _historyFailed = true;
      }
    } finally {
      _pendingForceRefresh = false;
      _isLoadingHistory = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _applyHistoryJson(String rawJson, String appVersion) {
    final parsed = RemoteNotification.parseFeed(rawJson);
    _history = NotificationDeliveryPlanner.selectForHistory(
      feed: parsed,
      appVersion: appVersion,
      now: _now(),
    );
    _historyFailed = false;
  }
}
