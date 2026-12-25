import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/localization.dart';
import '../../widgets/app_bar_back_button.dart';
import '../../widgets/app_snack_bar.dart';
import '../../core/constants/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_logo.dart';
import '../../services/telemetry/telemetry_service.dart';

class TelemetryConsentView extends StatefulWidget {
  final bool firstLaunch;

  const TelemetryConsentView({super.key, this.firstLaunch = false});

  @override
  State<TelemetryConsentView> createState() => _TelemetryConsentViewState();
}

enum _UnsavedChangesAction { cancel, save, discard }

class _TelemetryConsentViewState extends State<TelemetryConsentView> {
  late bool _diagnostics;
  late bool _analytics;
  bool _showingUnsavedDialog = false;

  @override
  void initState() {
    super.initState();
    TelemetryService.event('screen_viewed', {'screen': 'privacy'});
    final consent = context.read<TelemetryService>().consent;
    final initialSelection = widget.firstLaunch && !consent.decided;
    _diagnostics = initialSelection || consent.diagnostics;
    _analytics = initialSelection || consent.analytics;
  }

  Future<void> _save(bool diagnostics, bool analytics) async {
    final saved = await context.read<TelemetryService>().save(
      diagnostics: diagnostics,
      analytics: analytics,
    );
    if (saved && mounted && !widget.firstLaunch) Navigator.pop(context);
  }

  Future<void> _openPrivacyPolicy() async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(privacyPolicyUrl),
        mode: LaunchMode.externalApplication,
      );
    } on PlatformException catch (error, stack) {
      TelemetryService.report(
        error,
        stack,
        'privacy.open_policy',
        details: {'platform_code': error.code},
      );
    }
    if (!opened && mounted) {
      showAppSnackBar(
        context,
        SnackBar(content: Text(context.l10n.privacyOpenFailed)),
      );
    }
  }

  bool _hasUnsavedChanges(TelemetryService telemetry) {
    if (widget.firstLaunch) return false;
    final consent = telemetry.consent;
    return _diagnostics != consent.diagnostics ||
        _analytics != consent.analytics;
  }

  Future<void> _confirmLeave() async {
    final telemetry = context.read<TelemetryService>();
    if (telemetry.saving || _showingUnsavedDialog) return;
    _showingUnsavedDialog = true;
    final action = await showDialog<_UnsavedChangesAction>(
      context: context,
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return AlertDialog(
          backgroundColor: colors.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: colors.outlineVariant),
          ),
          title: Text(context.l10n.unsavedChangesTitle),
          content: Text(context.l10n.unsavedChangesMessage),
          actions: [
            TextButton(
              key: const Key('unsaved-consent-cancel'),
              onPressed: () =>
                  Navigator.pop(context, _UnsavedChangesAction.cancel),
              child: Text(context.l10n.cancel),
            ),
            TextButton(
              key: const Key('unsaved-consent-discard'),
              style: TextButton.styleFrom(foregroundColor: colors.error),
              onPressed: () =>
                  Navigator.pop(context, _UnsavedChangesAction.discard),
              child: Text(context.l10n.discardChanges),
            ),
            FilledButton(
              key: const Key('unsaved-consent-save'),
              onPressed: () =>
                  Navigator.pop(context, _UnsavedChangesAction.save),
              child: Text(context.l10n.save),
            ),
          ],
        );
      },
    );
    _showingUnsavedDialog = false;
    if (!mounted) return;
    switch (action) {
      case _UnsavedChangesAction.save:
        await _save(_diagnostics, _analytics);
      case _UnsavedChangesAction.discard:
        Navigator.pop(context);
      case _UnsavedChangesAction.cancel || null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final telemetry = context.watch<TelemetryService>();
    final hasUnsavedChanges = _hasUnsavedChanges(telemetry);
    return PopScope(
      canPop: widget.firstLaunch || (!hasUnsavedChanges && !telemetry.saving),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _confirmLeave();
      },
      child: Scaffold(
        appBar: widget.firstLaunch
            ? null
            : AppBar(leading: appBarBackButton(context)),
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
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const AppLogo(),
                        const SizedBox(height: 20),
                        Text(
                          context.l10n.consentTitle,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          context.l10n.consentDescription,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 14, height: 1.5),
                        ),
                        const SizedBox(height: 24),
                        CheckboxListTile(
                          key: const Key('analytics-consent'),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(context.l10n.analyticsConsent),
                          value: _analytics,
                          onChanged: telemetry.saving
                              ? null
                              : (value) => setState(() => _analytics = value!),
                        ),
                        CheckboxListTile(
                          key: const Key('diagnostics-consent'),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(context.l10n.diagnosticsConsent),
                          value: _diagnostics,
                          onChanged: telemetry.saving
                              ? null
                              : (value) =>
                                    setState(() => _diagnostics = value!),
                        ),
                        if (telemetry.error != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              localizedError(telemetry.error!, context.l10n),
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          key: const Key('save-telemetry-consent'),
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: telemetry.saving
                              ? null
                              : () => _save(_diagnostics, _analytics),
                          child: Text(context.l10n.continueAction),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _openPrivacyPolicy,
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.linkColor(context),
                          ),
                          child: Text(context.l10n.privacyPolicy),
                        ),
                      ],
                    ),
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
