import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/localization.dart';
import '../models/remote_notification.dart';
import '../services/notification_service.dart';
import '../services/telemetry/telemetry_service.dart';
import '../services/shared_text_service.dart';
import '../viewmodels/settings_viewmodel.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/update_prompt.dart';
import 'about/about_view.dart';
import 'favourites/favourites_view.dart';
import 'notifications/notification_history_view.dart';
import 'search/search_view.dart';
import 'settings/settings_view.dart';

/// Main shell widget with bottom navigation bar.
class MainShell extends StatefulWidget {
  final int initialIndex;

  const MainShell({super.key, this.initialIndex = 0});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late int _currentIndex;

  SharedText? _sharedText;
  int _shareRevision = 0;
  NotificationService? _notificationService;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _trackScreen(_currentIndex);
    final settingsVm = context.read<SettingsViewModel?>();
    if (settingsVm != null) {
      TelemetryService.event(
        'settings_snapshot',
        settingsVm.settings.toTelemetryProperties(),
      );
    }
    SharedTextService.instance.addListener(_acceptSharedText);
    _notificationService = context.read<NotificationService?>();
    _notificationService?.addListener(_acceptNotificationAction);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _acceptSharedText();
      _acceptNotificationAction();
    });
  }

  void _acceptSharedText() {
    if (!mounted) return;
    final text = SharedTextService.instance.takePendingText();
    if (text == null) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _sharedText = text;
      _shareRevision = SharedTextService.instance.revision;
      _currentIndex = 0;
    });
    _trackScreen(0);
  }

  void _acceptNotificationAction() {
    if (!mounted) return;
    final service = _notificationService;
    if (service == null) return;
    final action = service.takePendingAction();
    if (action == null) return;
    TelemetryService.event('notification_opened', {
      'action': action.action.name,
      if (action.id != null) 'notification_id': action.id!,
    });
    switch (action.action) {
      case NotificationActionType.search:
        SharedTextService.instance.submitSearch(action.body, autoSearch: true);
      case NotificationActionType.update:
        unawaited(checkForUpdates(context));
      case NotificationActionType.url:
        final url = action.url;
        if (url != null) {
          unawaited(_openNotificationUrl(service, url));
        }
      case NotificationActionType.none:
        Navigator.of(context).popUntil((route) => route.isFirst);
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const NotificationHistoryView()),
        );
    }
  }

  Future<void> _openNotificationUrl(
    NotificationService service,
    Uri url,
  ) async {
    try {
      if (await service.openUrl(url)) return;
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
  }

  @override
  void dispose() {
    SharedTextService.instance.removeListener(_acceptSharedText);
    _notificationService?.removeListener(_acceptNotificationAction);
    super.dispose();
  }

  void _trackScreen(int index) {
    TelemetryService.event('screen_viewed', {
      'screen': ['search', 'favourites', 'settings', 'about'][index],
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      SearchView(sharedText: _sharedText, shareRevision: _shareRevision),
      const FavouritesView(),
      const SettingsView(),
      const AboutView(),
    ];

    return Scaffold(
      body: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        switchInCurve: Curves.easeInOut,
        switchOutCurve: Curves.easeInOut,
        transitionBuilder: (child, animation) {
          return FadeTransition(opacity: animation, child: child);
        },
        child: KeyedSubtree(
          key: ValueKey<int>(_currentIndex),
          child: pages[_currentIndex],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) {
          if (index == _currentIndex) return;
          _trackScreen(index);
          setState(() {
            _currentIndex = index;
          });
        },
        destinations: [
          NavigationDestination(
            tooltip: '',
            icon: const Icon(Icons.search_outlined),
            selectedIcon: const Icon(Icons.search_rounded),
            label: context.l10n.search,
          ),
          NavigationDestination(
            tooltip: '',
            icon: const Icon(Icons.bookmark_outline_rounded),
            selectedIcon: const Icon(Icons.bookmark_rounded),
            label: context.l10n.favourites,
          ),
          NavigationDestination(
            tooltip: '',
            icon: const Icon(Icons.settings_outlined),
            selectedIcon: const Icon(Icons.settings_rounded),
            label: context.l10n.settings,
          ),
          NavigationDestination(
            tooltip: '',
            icon: const Icon(Icons.info_outline_rounded),
            selectedIcon: const Icon(Icons.info_rounded),
            label: context.l10n.about,
          ),
        ],
      ),
    );
  }
}
