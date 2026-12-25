import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../l10n/localization.dart';
import '../../services/notification_service.dart';
import '../../viewmodels/settings_viewmodel.dart';
import '../../services/telemetry/telemetry_service.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/appearance_preferences.dart';

class WelcomeView extends StatefulWidget {
  const WelcomeView({super.key});

  @override
  State<WelcomeView> createState() => _WelcomeViewState();
}

class _WelcomeViewState extends State<WelcomeView> {
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    TelemetryService.event('screen_viewed', {'screen': 'welcome'});
  }

  Future<void> _continue() async {
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final settingsVm = context.read<SettingsViewModel>();
      final notifications = context.read<NotificationService>();
      final requested = settingsVm.settings.notificationsEnabled;
      var effectiveNotifications = requested;
      if (effectiveNotifications) {
        effectiveNotifications = await notifications.requestPermission();
      }
      await notifications.configure(
        enabled: effectiveNotifications,
        language: settingsVm.settings.language,
        resetBaseline: true,
      );
      final savedNotifications = await settingsVm.completeNotificationsSetup(
        enabled: effectiveNotifications,
      );
      if (savedNotifications) {
        TelemetryService.event('notifications_preference_changed', {
          'source': 'welcome',
          'enabled': effectiveNotifications,
          if (requested) 'permission_granted': effectiveNotifications,
        });
      }
      final savedWelcome = savedNotifications
          ? await settingsVm.completeWelcome()
          : false;
      if (!savedWelcome && effectiveNotifications) {
        try {
          await notifications.configure(
            enabled: false,
            language: settingsVm.settings.language,
            resetBaseline: false,
          );
        } catch (_) {}
      }
      if (mounted) setState(() => _failed = !savedWelcome);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'notifications.welcome_setup');
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 64).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _content(
                      Column(
                        children: [
                          const Center(child: AppLogo(size: 100)),
                          const SizedBox(height: 24),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              l.welcomeTitle,
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              l.welcomeDescription,
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 14, height: 1.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    AbsorbPointer(
                      absorbing: _saving,
                      child: Column(
                        children: [
                          const AppearancePreferences(),
                          const SizedBox(height: 8),
                          _preferenceToggle(
                            context,
                            key: const Key('welcome-notifications-toggle'),
                            title: l.notifications,
                            value: context
                                .watch<SettingsViewModel>()
                                .settings
                                .notificationsEnabled,
                            onChanged: (value) => context
                                .read<SettingsViewModel>()
                                .setNotificationsEnabled(value),
                          ),
                          const SizedBox(height: 12),
                          _preferenceToggle(
                            context,
                            key: const Key('welcome-updates-toggle'),
                            title: l.automaticUpdateChecks,
                            value: context
                                .watch<SettingsViewModel>()
                                .settings
                                .automaticUpdateChecks,
                            onChanged: (value) => context
                                .read<SettingsViewModel>()
                                .setAutomaticUpdateChecks(value),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    _content(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            l.apiLanguageNotice,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 24),
                          if (_failed) ...[
                            Text(
                              l.preferencesSaveFailed,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          ElevatedButton(
                            key: const Key('complete-welcome'),
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                            ),
                            onPressed: _saving ? null : _continue,
                            child: Text(l.continueAction),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _preferenceToggle(
    BuildContext context, {
    required Key key,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final decoration = Theme.of(context).inputDecorationTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: decoration.fillColor,
        shape: decoration.enabledBorder,
        clipBehavior: Clip.antiAlias,
        child: ListTileTheme(
          data: ListTileTheme.of(context).copyWith(
            titleTextStyle: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontSize: 18),
          ),
          child: SwitchListTile(
            key: key,
            title: Text(title),
            value: value,
            onChanged: onChanged,
          ),
        ),
      ),
    );
  }

  Widget _content(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: child,
      ),
    ),
  );
}
