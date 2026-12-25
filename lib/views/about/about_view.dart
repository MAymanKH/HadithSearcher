import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/localization.dart';
import '../../widgets/app_bar_back_button.dart';
import '../../core/constants/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../services/update_service.dart';
import '../../services/telemetry/telemetry_service.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/app_snack_bar.dart';
import '../../widgets/update_prompt.dart';

class AboutView extends StatefulWidget {
  const AboutView({super.key});

  @override
  State<AboutView> createState() => _AboutViewState();
}

class _AboutViewState extends State<AboutView> {
  late final TapGestureRecognizer _dorarRecognizer;
  late final TapGestureRecognizer _apiRecognizer;

  @override
  void initState() {
    super.initState();
    _dorarRecognizer = TapGestureRecognizer()
      ..onTap = () => _launchUrl(context, Uri.parse('https://dorar.net/'));
    _apiRecognizer = TapGestureRecognizer()
      ..onTap = () => _launchUrl(
        context,
        Uri.parse('https://github.com/MAymanKH/dorar-hadith-api'),
      );
  }

  @override
  void dispose() {
    _dorarRecognizer.dispose();
    _apiRecognizer.dispose();
    super.dispose();
  }

  Future<void> _launchUrl(BuildContext context, Uri url) async {
    final details = <String, Object>{
      'scheme': url.scheme,
      if (url.host.isNotEmpty) 'host': url.host,
    };
    Object failure = StateError('No link handler');
    var failureStack = StackTrace.current;
    final modes = [
      LaunchMode.externalApplication,
      if (url.scheme == 'https') LaunchMode.inAppWebView,
    ];
    for (final mode in modes) {
      try {
        if (await launchUrl(url, mode: mode)) return;
        details[mode.name] = 'no_handler';
      } on PlatformException catch (error, stack) {
        failure = error;
        failureStack = stack;
        details[mode.name] = error.code;
      }
      if (!context.mounted) return;
    }
    TelemetryService.report(
      failure,
      failureStack,
      'about.open_link',
      details: details,
    );
    showAppSnackBar(
      context,
      SnackBar(content: Text(context.l10n.unexpectedError)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: appBarBackButton(context),
        title: Text(
          context.l10n.about,
          style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
        ),
      ),
      body: SingleChildScrollView(
        child: Center(
          child: Column(
            children: [
              const SizedBox(height: 16),
              const AppLogo(size: 128),
              const SizedBox(height: 20),
              _buildInfoCard(context, context.l10n.aboutDescription),
              _buildApiInfoCard(context),
              const SizedBox(height: 15),
              _buildActionButtons(context),
              const SizedBox(height: 30),
              _buildDeveloperSection(context),
              const SizedBox(height: 30),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoCard(BuildContext context, String text) {
    return Container(
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(30),
      ),
      child: Text(text, style: const TextStyle(fontSize: 18)),
    );
  }

  Widget _buildApiInfoCard(BuildContext context) {
    final linkColor = AppTheme.linkColor(context);
    return Container(
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(30),
      ),
      child: RichText(
        textAlign: TextAlign.center,
        text: TextSpan(
          style: Theme.of(context).textTheme.bodyMedium!.copyWith(
            fontSize: 18,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          children: [
            TextSpan(text: context.l10n.sourceCredit),
            TextSpan(
              text: 'dorar.net',
              style: TextStyle(color: linkColor),
              recognizer: _dorarRecognizer,
            ),
            TextSpan(text: context.l10n.usingApi),
            TextSpan(
              text: 'Dorar Hadith API',
              style: TextStyle(color: linkColor),
              recognizer: _apiRecognizer,
            ),
            const TextSpan(text: '.'),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons(BuildContext context) {
    final updateService = context.watch<UpdateService>();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 24,
        runSpacing: 16,
        children: [
          _ActionIconButton(
            icon: Icons.share_rounded,
            label: context.l10n.share,
            onTap: () async {
              try {
                await SharePlus.instance.share(ShareParams(text: appShareUrl));
              } catch (error, stack) {
                TelemetryService.report(error, stack, 'about.share');
              }
            },
          ),
          _ActionIconButton(
            icon: Icons.code_rounded,
            label: context.l10n.code,
            onTap: () => _launchUrl(
              context,
              Uri.parse('https://github.com/MAymanKH/HadithSearcher'),
            ),
          ),
          _ActionIconButton(
            icon: Icons.attach_money_rounded,
            label: context.l10n.support,
            onTap: () =>
                _launchUrl(context, Uri.parse('https://ko-fi.com/MAymanKH')),
          ),
          _ActionIconButton(
            icon: Icons.system_update_rounded,
            label: context.l10n.update,
            onTap: updateService.isChecking
                ? null
                : () => checkForUpdates(context),
          ),
        ],
      ),
    );
  }

  Widget _buildDeveloperSection(BuildContext context) {
    return Column(
      children: [
        Text(
          context.l10n.contactDeveloper,
          style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 15),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _ActionIconButton(
              icon: Icons.language_rounded,
              label: context.l10n.website,
              onTap: () =>
                  _launchUrl(context, Uri.parse('https://mohamedayman.net')),
            ),
            const SizedBox(width: 40),
            _ActionIconButton(
              icon: Icons.email_rounded,
              label: context.l10n.email,
              onTap: () => _launchUrl(
                context,
                Uri.parse('mailto:mohamed.ayman.khodeir@gmail.com'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        TextButton(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (context) {
                final theme = Theme.of(context);
                final backgroundColor =
                    theme.appBarTheme.backgroundColor ??
                    theme.colorScheme.surface;
                return Theme(
                  data: theme.copyWith(
                    cardColor: backgroundColor,
                    scaffoldBackgroundColor: backgroundColor,
                  ),
                  child: const TooltipVisibility(
                    visible: false,
                    child: LicensePage(applicationName: 'Hadith Searcher'),
                  ),
                );
              },
            ),
          ),
          child: Text(context.l10n.licenses),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: AppTheme.linkColor(context),
          ),
          onPressed: () => _launchUrl(context, Uri.parse(privacyPolicyUrl)),
          child: Text(
            context.l10n.privacyPolicy,
            style: TextStyle(color: AppTheme.linkColor(context), fontSize: 16),
          ),
        ),
      ],
    );
  }
}

class _ActionIconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _ActionIconButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(30),
          ),
          child: IconButton(
            onPressed: onTap,
            icon: Icon(icon, semanticLabel: label),
            iconSize: 33,
          ),
        ),
        const SizedBox(height: 5),
        Text(label),
      ],
    );
  }
}
