import 'dart:convert';

/// Supported notification actions.
enum NotificationActionType {
  search,
  update,
  url,
  none;

  static NotificationActionType fromString(String? value) {
    switch (value?.trim().toLowerCase()) {
      case 'search':
        return NotificationActionType.search;
      case 'update':
        return NotificationActionType.update;
      case 'url':
        return NotificationActionType.url;
      default:
        return NotificationActionType.none;
    }
  }
}

/// Android notification channel routing for dynamic categories.
enum NotificationChannelType {
  hadiths('hadiths'),
  updates('updates'),
  others('others');

  final String id;
  const NotificationChannelType(this.id);

  static NotificationChannelType fromCategory(String category) {
    switch (category.trim().toLowerCase()) {
      case 'hadith':
        return NotificationChannelType.hadiths;
      case 'update':
        return NotificationChannelType.updates;
      default:
        return NotificationChannelType.others;
    }
  }
}

/// A single entry from the remote static JSON notification feed.
class RemoteNotification {
  final int id;
  final String category;
  final String title;
  final String body;
  final DateTime publishedAt;
  final DateTime? expiresAt;
  final NotificationActionType action;
  final Uri? url;
  final String? minVersion;
  final String? maxVersion;

  const RemoteNotification({
    required this.id,
    required this.category,
    required this.title,
    required this.body,
    required this.publishedAt,
    this.expiresAt,
    this.action = NotificationActionType.none,
    this.url,
    this.minVersion,
    this.maxVersion,
  });

  NotificationChannelType get channel =>
      NotificationChannelType.fromCategory(category);

  bool isPublished(DateTime now) => !publishedAt.isAfter(now);

  bool isExpired(DateTime now) =>
      expiresAt != null && !now.isBefore(expiresAt!);

  bool isApplicableToVersion(String appVersion) {
    if (minVersion != null && compareSemanticVersions(appVersion, minVersion!) < 0) {
      return false;
    }
    if (maxVersion != null && compareSemanticVersions(appVersion, maxVersion!) > 0) {
      return false;
    }
    return true;
  }

  bool isApplicable(String appVersion, DateTime now) =>
      isPublished(now) && isApplicableToVersion(appVersion);

  static RemoteNotification? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final category = raw['category'];
    final title = raw['title'];
    final body = raw['body'];
    final publishedRaw = raw['published_at'];

    if (id is! int || id <= 0) return null;
    if (category is! String || category.trim().isEmpty) return null;
    if (title is! String || title.trim().isEmpty) return null;
    if (body is! String || body.trim().isEmpty) return null;
    if (publishedRaw is! String || publishedRaw.trim().isEmpty) return null;

    final publishedAt = DateTime.tryParse(publishedRaw.trim());
    if (publishedAt == null) return null;

    DateTime? expiresAt;
    final expiresRaw = raw['expires_at'];
    if (expiresRaw != null) {
      if (expiresRaw is! String || expiresRaw.trim().isEmpty) {
        return null;
      }
      expiresAt = DateTime.tryParse(expiresRaw.trim());
      if (expiresAt == null) return null;
    }

    final actionRaw = raw['action'];
    if (actionRaw != null && actionRaw is! String) return null;
    var action = NotificationActionType.fromString(actionRaw as String?);
    Uri? parsedUrl;
    final urlRaw = raw['url'];
    if (urlRaw is String && urlRaw.trim().isNotEmpty) {
      final candidate = Uri.tryParse(urlRaw.trim());
      if (candidate != null &&
          (candidate.scheme == 'https' || candidate.scheme == 'http') &&
          candidate.host.isNotEmpty) {
        parsedUrl = candidate;
      }
    }
    if (action == NotificationActionType.url && parsedUrl == null) {
      action = NotificationActionType.none;
    }

    final minVersion = _optionalString(raw['min_version']);
    final maxVersion = _optionalString(raw['max_version']);

    return RemoteNotification(
      id: id,
      category: category.trim(),
      title: title.trim(),
      body: body.trim(),
      publishedAt: publishedAt,
      expiresAt: expiresAt,
      action: action,
      url: parsedUrl,
      minVersion: minVersion,
      maxVersion: maxVersion,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'category': category,
    'title': title,
    'body': body,
    'published_at': publishedAt.toUtc().toIso8601String(),
    if (expiresAt != null) 'expires_at': expiresAt!.toUtc().toIso8601String(),
    'action': action.name,
    if (url != null) 'url': url.toString(),
    if (minVersion != null) 'min_version': minVersion,
    if (maxVersion != null) 'max_version': maxVersion,
  };

  static String? _optionalString(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Parses either `{"notifications": [...]}` or a bare JSON array `[...]`.
  /// Skips malformed items and deduplicates by ID (keeping the first valid entry).
  static List<RemoteNotification> parseFeed(String rawJson) {
    final decoded = jsonDecode(rawJson);
    final List<Object?> items;
    if (decoded is List) {
      items = decoded;
    } else if (decoded is Map && decoded['notifications'] is List) {
      items = decoded['notifications'] as List<Object?>;
    } else {
      throw const FormatException('Expected a JSON array or {"notifications": [...]}');
    }
    final seenIds = <int>{};
    final result = <RemoteNotification>[];
    for (final item in items) {
      final parsed = RemoteNotification.tryParse(item);
      if (parsed != null && seenIds.add(parsed.id)) {
        result.add(parsed);
      }
    }
    return result;
  }

  /// Sorts entries newest first (`published_at` descending, then `id` descending).
  static List<RemoteNotification> sortNewestFirst(
    Iterable<RemoteNotification> items,
  ) {
    final sorted = items.toList();
    sorted.sort((a, b) {
      final byDate = b.publishedAt.compareTo(a.publishedAt);
      if (byDate != 0) return byDate;
      return b.id.compareTo(a.id);
    });
    return sorted;
  }
}

/// Pending action triggered when the user taps a system notification or its action button.
class NotificationTapAction {
  final int? id;
  final NotificationActionType action;
  final String body;
  final Uri? url;

  const NotificationTapAction({
    this.id,
    required this.action,
    this.body = '',
    this.url,
  });

  static NotificationTapAction? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final actionRaw = raw['action'];
    final bodyRaw = raw['body'];
    final urlRaw = raw['url'];
    final action = NotificationActionType.fromString(
      actionRaw is String ? actionRaw : null,
    );
    final body = (bodyRaw is String ? bodyRaw : '').trim();
    Uri? url;
    if (urlRaw is String && urlRaw.trim().isNotEmpty) {
      final candidate = Uri.tryParse(urlRaw.trim());
      if (candidate != null &&
          (candidate.scheme == 'https' || candidate.scheme == 'http') &&
          candidate.host.isNotEmpty) {
        url = candidate;
      }
    }
    final id = raw['id'] is int ? raw['id'] as int : null;
    if (action == NotificationActionType.search && body.isEmpty) return null;
    if (action == NotificationActionType.url && url == null) return null;
    return NotificationTapAction(id: id, action: action, body: body, url: url);
  }
}

/// Pure helper implementing the delivery selection rules.
class NotificationDeliveryPlanner {
  /// Returns notifications eligible for system delivery, sorted oldest first
  /// so they appear in chronological order when posted.
  static List<RemoteNotification> selectForDelivery({
    required Iterable<RemoteNotification> feed,
    required String appVersion,
    required DateTime now,
    required DateTime baseline,
    required Set<int> deliveredIds,
  }) {
    final eligible = feed.where((item) {
      if (deliveredIds.contains(item.id)) return false;
      if (!item.isApplicable(appVersion, now)) return false;
      if (item.isExpired(now)) return false;
      if (!item.publishedAt.isAfter(baseline)) return false;
      return true;
    }).toList();
    eligible.sort((a, b) {
      final byDate = a.publishedAt.compareTo(b.publishedAt);
      if (byDate != 0) return byDate;
      return a.id.compareTo(b.id);
    });
    return eligible;
  }

  /// Returns all published, applicable entries for Notification History,
  /// including expired ones and entries predating installation, sorted newest first.
  static List<RemoteNotification> selectForHistory({
    required Iterable<RemoteNotification> feed,
    required String appVersion,
    required DateTime now,
  }) {
    final applicable = feed.where((item) => item.isApplicable(appVersion, now));
    return RemoteNotification.sortNewestFirst(applicable);
  }
}

/// Compares dotted numeric semantic versions (e.g. `3.0.8` vs `3.1.0`).
/// Ignores any `+build` or `-prerelease` suffix when comparing release versions.
int compareSemanticVersions(String a, String b) {
  List<int> parts(String v) {
    final clean = v.split('+').first.split('-').first.trim();
    return clean
        .split('.')
        .map((segment) => int.tryParse(segment) ?? 0)
        .toList();
  }

  final left = parts(a);
  final right = parts(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l.compareTo(r);
  }
  return 0;
}
