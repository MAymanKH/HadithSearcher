import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/localization.dart';
import '../../widgets/app_bar_back_button.dart';
import '../../widgets/app_dropdown.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/appearance_preferences.dart';
import '../../widgets/data_transfer_sheet.dart';
import '../../models/settings.dart';
import '../../viewmodels/search_viewmodel.dart';
import '../../viewmodels/settings_viewmodel.dart';
import '../../services/data_transfer_service.dart';
import '../../services/notification_service.dart';
import '../../services/telemetry/telemetry_service.dart';
import '../notifications/notification_history_view.dart';
import '../privacy/telemetry_consent_view.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  bool _transferring = false;
  bool _togglingNotifications = false;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<SettingsViewModel>();

    final l10n = context.l10n;
    final showPrivacy = context.watch<TelemetryService>().canChangeConsent;
    const sectionTitlePadding = EdgeInsets.fromLTRB(20, 4, 20, 12);
    const sectionTitleStyle = TextStyle(
      fontSize: 23,
      fontWeight: FontWeight.bold,
    );

    return Scaffold(
      appBar: AppBar(
        leading: appBarBackButton(context),
        title: Text(
          l10n.settings,
          style: const TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
        ),
      ),
      body: ListView(
        key: const PageStorageKey<String>('settings'),
        padding: const EdgeInsets.only(top: 15, bottom: 16),
        children: [
          Padding(
            padding: sectionTitlePadding,
            child: Text(l10n.appearanceSettings, style: sectionTitleStyle),
          ),
          const AppearancePreferences(),
          const SizedBox(height: 10),
          Padding(
            padding: sectionTitlePadding,
            child: Text(l10n.readingSettings, style: sectionTitleStyle),
          ),
          _buildFontFamilySection(context, vm),
          _buildFontWeightSection(context, vm),
          _buildFontSizeSection(context, vm),
          _buildPaddingSection(context, vm),
          const SizedBox(height: 10),
          Padding(
            padding: sectionTitlePadding,
            child: Text(l10n.generalSettings, style: sectionTitleStyle),
          ),
          _settingsTile(
            context,
            SwitchListTile(
              key: const Key('settings-search-history-toggle'),
              title: Text(l10n.showSearchHistory),
              value: vm.settings.showSearchHistory,
              onChanged: vm.setShowSearchHistory,
            ),
          ),
          const SizedBox(height: 12),
          _settingsTile(
            context,
            SwitchListTile(
              title: Text(l10n.automaticUpdateChecks),
              value: vm.settings.automaticUpdateChecks,
              onChanged: vm.setAutomaticUpdateChecks,
            ),
          ),
          const SizedBox(height: 12),
          _settingsTile(
            context,
            SwitchListTile(
              key: const Key('settings-notifications-toggle'),
              title: Text(l10n.notifications),
              value: vm.settings.notificationsEnabled,
              onChanged: _togglingNotifications
                  ? null
                  : (enabled) => _toggleNotifications(context, vm, enabled),
            ),
          ),
          const SizedBox(height: 12),
          _settingsTile(
            context,
            ListTile(
              key: const Key('settings-notification-history'),
              title: Text(l10n.notificationHistory),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const NotificationHistoryView(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _settingsTile(
            context,
            ListTile(
              key: const Key('settings-export-data'),
              title: Text(l10n.exportData),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _transferring ? null : () => _exportData(context),
            ),
          ),
          const SizedBox(height: 12),
          _settingsTile(
            context,
            ListTile(
              key: const Key('settings-import-data'),
              title: Text(l10n.importData),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _transferring ? null : () => _importData(context),
            ),
          ),
          if (showPrivacy) ...[
            const SizedBox(height: 12),
            _settingsTile(
              context,
              ListTile(
                title: Text(l10n.privacySettings),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const TelemetryConsentView(),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _exportData(BuildContext context) async {
    if (_transferring) return;
    final l10n = context.l10n;
    final selected = await showDataTransferSheet(
      context,
      title: l10n.exportData,
      actionLabel: l10n.exportAction,
      availableCategories: DataCategory.all,
    );
    if (selected == null || selected.isEmpty || !context.mounted) return;

    final transfer =
        context.read<DataTransferService?>() ?? DataTransferService();
    final settingsVm = context.read<SettingsViewModel>();
    final searchVm = context.read<SearchViewModel>();

    setState(() => _transferring = true);
    try {
      final saved = await transfer.exportToFile(
        categories: selected,
        settingsViewModel: settingsVm,
        searchViewModel: searchVm,
      );
      if (!context.mounted) return;
      if (saved) {
        showAppSnackBar(
          context,
          SnackBar(content: Text(context.l10n.dataExported)),
        );
      }
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'dataTransfer.export');
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        SnackBar(content: Text(context.l10n.dataExportFailed)),
      );
    } finally {
      if (mounted) setState(() => _transferring = false);
    }
  }

  Future<void> _importData(BuildContext context) async {
    if (_transferring) return;
    final transfer =
        context.read<DataTransferService?>() ?? DataTransferService();
    final settingsVm = context.read<SettingsViewModel>();
    final searchVm = context.read<SearchViewModel>();
    final notifications = context.read<NotificationService?>();

    setState(() => _transferring = true);
    DataBackup? backup;
    try {
      backup = await transfer.pickAndParseBackup();
    } on FormatException {
      if (mounted) setState(() => _transferring = false);
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        SnackBar(content: Text(context.l10n.invalidBackupFile)),
      );
      return;
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'dataTransfer.pick');
      if (mounted) setState(() => _transferring = false);
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        SnackBar(content: Text(context.l10n.dataImportFailed)),
      );
      return;
    }

    if (mounted) setState(() => _transferring = false);
    if (backup == null || !context.mounted) return;

    final l10n = context.l10n;
    final selected = await showDataTransferSheet(
      context,
      title: l10n.importData,
      actionLabel: l10n.importAction,
      availableCategories: backup.availableCategories,
    );
    if (selected == null || selected.isEmpty || !context.mounted) return;

    setState(() => _transferring = true);
    try {
      await transfer.applyBackup(
        backup: backup,
        categories: selected,
        settingsViewModel: settingsVm,
        searchViewModel: searchVm,
        notificationService: notifications,
      );
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        SnackBar(content: Text(context.l10n.dataImported)),
      );
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'dataTransfer.import');
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        SnackBar(content: Text(context.l10n.dataImportFailed)),
      );
    } finally {
      if (mounted) setState(() => _transferring = false);
    }
  }

  Future<void> _toggleNotifications(
    BuildContext context,
    SettingsViewModel vm,
    bool enabled,
  ) async {
    if (_togglingNotifications) return;
    setState(() => _togglingNotifications = true);
    try {
      final notifications = context.read<NotificationService?>();
      if (enabled) {
        final granted = notifications == null
            ? true
            : await notifications.requestPermission();
        if (!granted) {
          TelemetryService.event('notifications_permission_denied', {
            'source': 'settings',
          });
          if (!context.mounted) return;
          showAppSnackBar(
            context,
            SnackBar(
              content: Text(context.l10n.notificationsPermissionDenied),
              action: SnackBarAction(
                label: context.l10n.openSettings,
                onPressed: () => notifications.openNotificationSettings(),
              ),
            ),
          );
          return;
        }
      }
      final saved = await vm.setNotificationsEnabled(enabled);
      if (!saved) {
        if (context.mounted) {
          showAppSnackBar(
            context,
            SnackBar(content: Text(context.l10n.preferencesSaveFailed)),
          );
        }
        return;
      }
      try {
        await notifications?.configure(
          enabled: enabled,
          language: vm.settings.language,
          resetBaseline: enabled,
        );
      } catch (_) {
        await vm.setNotificationsEnabled(!enabled);
        if (context.mounted) {
          showAppSnackBar(
            context,
            SnackBar(content: Text(context.l10n.preferencesSaveFailed)),
          );
        }
        return;
      }
      TelemetryService.event('notifications_preference_changed', {
        'source': 'settings',
        'enabled': enabled,
        if (enabled) 'permission_granted': true,
      });
    } finally {
      if (mounted) setState(() => _togglingNotifications = false);
    }
  }

  Widget _settingsTile(BuildContext context, Widget child) {
    final decoration = Theme.of(context).inputDecorationTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: decoration.fillColor,
        shape: decoration.enabledBorder,
        clipBehavior: Clip.antiAlias,
        child: ListTileTheme(
          data: ListTileTheme.of(context).copyWith(
            titleTextStyle: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontSize: 18),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _buildFontFamilySection(BuildContext context, SettingsViewModel vm) {
    final isArabic = vm.locale.languageCode == 'ar';
    return AppDropdown<String>.settings(
      title: context.l10n.fontFamily,
      value: vm.fontFamily,
      defaultValue: AppSettings.defaults.fontFamily,
      onChanged: (value) {
        if (value != null) vm.setFontFamily(value);
      },
      items: SettingsViewModel.fontFamilies
          .map(
            (f) => DropdownMenuItem(
              value: f,
              child: Text(
                _localizedFontName(f, isArabic),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 18, fontFamily: f),
              ),
            ),
          )
          .toList(),
    );
  }

  String _localizedFontName(String family, bool isArabic) {
    if (!isArabic) return family;
    return switch (family) {
      'Roboto' => 'روبوتو',
      'Cairo' => 'القاهرة',
      'Tajawal' => 'تجوال',
      'Noto Naskh Arabic' => 'نوتو نسخ عربي',
      'Amiri' => 'أميري',
      'Lateef' => 'لطيف',
      'Gulzar' => 'غلزار',
      'Aref Ruqaa' => 'عارف رقعة',
      'Reem Kufi' => 'ريم كوفي',
      _ => family,
    };
  }

  Widget _buildFontWeightSection(BuildContext context, SettingsViewModel vm) {
    return AppDropdown<FontWeightPreference>.settings(
      title: context.l10n.fontWeight,
      value: vm.settings.fontWeight,
      defaultValue: AppSettings.defaults.fontWeight,
      onChanged: (value) {
        if (value != null) vm.setFontWeight(value);
      },
      items: FontWeightPreference.values
          .map(
            (w) => DropdownMenuItem(
              value: w,
              child: Text(
                w.label(context.l10n),
                style: const TextStyle(fontSize: 18),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _buildFontSizeSection(BuildContext context, SettingsViewModel vm) {
    return AppDropdown<int>.settings(
      title: context.l10n.fontSize,
      value: vm.settings.fontSize,
      defaultValue: AppSettings.defaults.fontSize,
      onChanged: (value) {
        if (value != null) vm.setFontSize(value);
      },
      items: SettingsViewModel.fontSizes
          .map(
            (s) => DropdownMenuItem(
              value: s,
              child: Text('$s', style: const TextStyle(fontSize: 18)),
            ),
          )
          .toList(),
    );
  }

  Widget _buildPaddingSection(BuildContext context, SettingsViewModel vm) {
    return AppDropdown<int>.settings(
      title: context.l10n.padding,
      value: vm.settings.padding,
      defaultValue: AppSettings.defaults.padding,
      onChanged: (value) {
        if (value != null) vm.setPadding(value);
      },
      items: SettingsViewModel.paddingValues
          .map(
            (p) => DropdownMenuItem(
              value: p,
              child: Text('$p', style: const TextStyle(fontSize: 18)),
            ),
          )
          .toList(),
    );
  }
}
