import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadithsearcher/core/theme/app_theme.dart';
import 'package:hadithsearcher/l10n/localization.dart';
import 'package:hadithsearcher/models/settings.dart';
import 'package:hadithsearcher/services/telemetry/telemetry_service.dart';
import 'package:hadithsearcher/services/update_service.dart';
import 'package:hadithsearcher/views/about/about_view.dart';
import 'package:hadithsearcher/views/privacy/telemetry_consent_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'telemetry/fake_backend.dart';

void main() {
  for (final palette in [
    ColorSchemePreference.classic,
    ColorSchemePreference.sepia,
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'AboutView hyperlinks have no underline and use link color in ${palette.name}-${brightness.name}',
        (tester) async {
          final updates = UpdateService();
          addTearDown(updates.dispose);
          final theme = AppTheme.build(palette, brightness);
          final expectedLinkColor = theme.extension<AppLinkTheme>()!.color;

          await tester.pumpWidget(
            ChangeNotifierProvider.value(
              value: updates,
              child: MaterialApp(
                theme: theme,
                locale: const Locale('en'),
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: const AboutView(),
              ),
            ),
          );

          final richTexts = tester.widgetList<RichText>(find.byType(RichText));
          final linkSpans = <TextSpan>[];
          for (final richText in richTexts) {
            richText.text.visitChildren((span) {
              if (span is TextSpan &&
                  (span.text == 'dorar.net' ||
                      span.text == 'Dorar Hadith API')) {
                linkSpans.add(span);
              }
              return true;
            });
          }

          expect(linkSpans, hasLength(2));
          for (final span in linkSpans) {
            expect(span.style?.decoration, isNot(TextDecoration.underline));
            expect(span.style?.color, expectedLinkColor);
            expect(span.style?.color, isNot(theme.colorScheme.onSurface));
          }

          final privacyText = tester.widget<Text>(find.text('Privacy policy'));
          expect(
            privacyText.style?.decoration,
            isNot(TextDecoration.underline),
          );
          expect(privacyText.style?.color, expectedLinkColor);
          expect(privacyText.style?.color, isNot(theme.colorScheme.onSurface));

          if (palette == ColorSchemePreference.classic) {
            expect(expectedLinkColor, isNot(theme.colorScheme.primary));
          } else {
            expect(expectedLinkColor, theme.colorScheme.primary);
          }
        },
      );
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'TelemetryConsentView privacy link uses link color in classic-${brightness.name}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final service = TelemetryService(
          preferences: await SharedPreferences.getInstance(),
          backend: FakeBackend(),
        );
        TelemetryService.instance = service;
        addTearDown(() {
          TelemetryService.instance = null;
          service.dispose();
        });

        final theme = AppTheme.build(ColorSchemePreference.classic, brightness);
        final expectedLinkColor = theme.extension<AppLinkTheme>()!.color;

        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: service,
            child: MaterialApp(
              theme: theme,
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const TelemetryConsentView(firstLaunch: true),
            ),
          ),
        );

        final button = tester.widget<TextButton>(
          find.widgetWithText(TextButton, 'Privacy policy'),
        );
        final foreground = button.style?.foregroundColor?.resolve({});
        expect(foreground, expectedLinkColor);
        expect(foreground, isNot(theme.colorScheme.onSurface));
      },
    );
  }
}
