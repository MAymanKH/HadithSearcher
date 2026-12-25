import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/localization.dart';
import '../../services/notification_service.dart';
import '../../services/telemetry/telemetry_service.dart';
import '../../viewmodels/settings_viewmodel.dart';
import '../../widgets/app_logo.dart';

/// One-time notifications preference step shown to existing users after upgrade.
class NotificationSetupView extends StatefulWidget {
  const NotificationSetupView({super.key});

  @override
  State<NotificationSetupView> createState() => _NotificationSetupViewState();
}

class _NotificationSetupViewState extends State<NotificationSetupView> {
  bool _enabled = true;
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    TelemetryService.event('screen_viewed', {'screen': 'notifications_setup'});
    _enabled = context.read<SettingsViewModel>().settings.notificationsEnabled;
  }

  Future<void> _continue() async {
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final settingsVm = context.read<SettingsViewModel>();
      final notifications = context.read<NotificationService>();
      final requested = _enabled;
      var effectiveEnabled = requested;
      if (effectiveEnabled) {
        effectiveEnabled = await notifications.requestPermission();
      }
      await notifications.configure(
        enabled: effectiveEnabled,
        language: settingsVm.settings.language,
        resetBaseline: true,
      );
      final saved = await settingsVm.completeNotificationsSetup(
        enabled: effectiveEnabled,
      );
      if (saved) {
        TelemetryService.event('notifications_preference_changed', {
          'source': 'setup',
          'enabled': effectiveEnabled,
          if (requested) 'permission_granted': effectiveEnabled,
        });
      } else if (effectiveEnabled) {
        try {
          await notifications.configure(
            enabled: false,
            language: settingsVm.settings.language,
            resetBaseline: false,
          );
        } catch (_) {}
      }
      if (mounted) setState(() => _failed = !saved);
    } catch (error, stack) {
      TelemetryService.report(error, stack, 'notifications.setup');
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final decoration = Theme.of(context).inputDecorationTheme;

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 48).clamp(
                  0,
                  double.infinity,
                ),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Center(child: AppLogo(size: 100)),
                      const SizedBox(height: 24),
                      Text(
                        l.notificationsSetupTitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        l.notificationsSetupDescription,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 14, height: 1.5),
                      ),
                      const SizedBox(height: 24),
                      Material(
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
                            key: const Key('setup-notifications-toggle'),
                            title: Text(l.notifications),
                            value: _enabled,
                            onChanged: _saving
                                ? null
                                : (value) => setState(() => _enabled = value),
                          ),
                        ),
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
                        key: const Key('complete-notifications-setup'),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                        ),
                        onPressed: _saving ? null : _continue,
                        child: Text(l.continueAction),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
