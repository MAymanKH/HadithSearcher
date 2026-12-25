import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../../l10n/localization.dart';
import '../../models/remote_notification.dart';
import '../../services/notification_service.dart';
import '../../services/shared_text_service.dart';
import '../../services/telemetry/telemetry_service.dart';
import '../../services/update_service.dart';
import '../../viewmodels/settings_viewmodel.dart';
import '../../widgets/app_bar_back_button.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/update_prompt.dart';

class NotificationHistoryView extends StatefulWidget {
  const NotificationHistoryView({super.key});

  @override
  State<NotificationHistoryView> createState() =>
      _NotificationHistoryViewState();
}

class _NotificationHistoryViewState extends State<NotificationHistoryView> {
  static final _arabicChars = RegExp(r'[\u0600-\u06FF]');

  @override
  void initState() {
    super.initState();
    TelemetryService.event('screen_viewed', {'screen': 'notification_history'});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<NotificationService>().loadHistory();
      }
    });
  }

  Future<void> _refresh() =>
      context.read<NotificationService>().loadHistory(forceRefresh: true);

  Future<void> _handleAction(RemoteNotification item) async {
    if (item.action != NotificationActionType.none) {
      TelemetryService.event('notification_history_action', {
        'action': item.action.name,
        'category': item.channel.id,
        'notification_id': item.id,
      });
    }
    switch (item.action) {
      case NotificationActionType.search:
        Navigator.of(context).popUntil((route) => route.isFirst);
        SharedTextService.instance.submitSearch(item.body, autoSearch: true);
      case NotificationActionType.update:
        await checkForUpdates(context);
      case NotificationActionType.url:
        final url = item.url;
        if (url == null) return;
        try {
          final opened = await context.read<NotificationService>().openUrl(url);
          if (opened || !mounted) return;
        } catch (error, stack) {
          TelemetryService.report(
            error,
            stack,
            'notifications.open_link',
            details: {'host': url.host},
          );
        }
        if (mounted) {
          showAppSnackBar(
            context,
            SnackBar(content: Text(context.l10n.linkOpenFailed)),
          );
        }
      case NotificationActionType.none:
        break;
    }
  }

  String _dateHeaderLabel(DateTime date, DateTime now, String localeName) {
    final today = DateTime.utc(now.year, now.month, now.day);
    final target = DateTime.utc(date.year, date.month, date.day);
    final diffDays = today.difference(target).inDays;
    if (diffDays == 0) return context.l10n.today;
    if (diffDays == 1) return context.l10n.yesterday;
    return DateFormat.yMMMd(localeName).format(
      DateTime(date.year, date.month, date.day),
    );
  }

  List<_DateGroup> _groupByDate(List<RemoteNotification> items) {
    final groups = <_DateGroup>[];
    for (final item in items) {
      final local = item.publishedAt.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      if (groups.isEmpty || groups.last.day != day) {
        groups.add(_DateGroup(day, [item]));
      } else {
        groups.last.items.add(item);
      }
    }
    return groups;
  }

  TextDirection _textDirectionFor(String text, BuildContext context) =>
      _arabicChars.hasMatch(text)
      ? TextDirection.rtl
      : Directionality.of(context);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final service = context.watch<NotificationService>();
    final settingsVm = context.watch<SettingsViewModel>();
    final isCheckingUpdates = context.watch<UpdateService?>()?.isChecking ?? false;
    final localeName = settingsVm.locale.languageCode;
    final items = service.history;

    return Scaffold(
      appBar: AppBar(
        leading: appBarBackButton(context),
        title: Text(
          l10n.notificationHistory,
          style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: _buildBody(
          context,
          service,
          items,
          localeName,
          isCheckingUpdates: isCheckingUpdates,
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    NotificationService service,
    List<RemoteNotification> items,
    String localeName, {
    required bool isCheckingUpdates,
  }) {
    if (service.isLoadingHistory && items.isEmpty) {
      return const Center(child: AppLoadingIndicator());
    }

    if (items.isEmpty) {
      final message = service.historyFailed
          ? context.l10n.notificationHistoryLoadFailed
          : context.l10n.emptyNotificationHistory;
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    if (service.historyFailed) ...[
                      const SizedBox(height: 16),
                      TextButton(
                        onPressed: _refresh,
                        child: Text(context.l10n.tryAgain),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final now = DateTime.now();
    final groups = _groupByDate(items);
    final colors = Theme.of(context).colorScheme;
    final timeFormat = DateFormat.jm(localeName);

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: groups.length,
      itemBuilder: (context, groupIndex) {
        final group = groups[groupIndex];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(4, groupIndex == 0 ? 4 : 16, 4, 8),
              child: Text(
                _dateHeaderLabel(group.day, now, localeName),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            for (final item in group.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _buildNotificationCard(
                  context,
                  item,
                  timeFormat,
                  isCheckingUpdates: isCheckingUpdates,
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildNotificationCard(
    BuildContext context,
    RemoteNotification item,
    DateFormat timeFormat, {
    required bool isCheckingUpdates,
  }) {
    final colors = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final localTime = timeFormat.format(item.publishedAt.toLocal());

    final actionLabel = item.action.label(l10n);
    final IconData? actionIcon = switch (item.action) {
      NotificationActionType.search => Icons.search_rounded,
      NotificationActionType.update => Icons.system_update_rounded,
      NotificationActionType.url => Icons.open_in_new_rounded,
      NotificationActionType.none => null,
    };

    return Material(
      color: colors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    item.title,
                    textDirection: _textDirectionFor(item.title, context),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  localTime,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              item.body,
              textDirection: _textDirectionFor(item.body, context),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                height: 1.5,
              ),
            ),
            if (actionLabel != null && actionIcon != null) ...[
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  onPressed:
                      item.action == NotificationActionType.update &&
                          isCheckingUpdates
                      ? null
                      : () => _handleAction(item),
                  icon: Icon(actionIcon, size: 18),
                  label: Text(actionLabel),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DateGroup {
  final DateTime day;
  final List<RemoteNotification> items;

  _DateGroup(this.day, this.items);
}
