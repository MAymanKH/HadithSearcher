import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hadithsearcher/core/theme/app_theme.dart';
import 'package:hadithsearcher/models/hadith.dart';
import 'package:hadithsearcher/l10n/localization.dart';
import 'package:hadithsearcher/models/hadith_citation.dart';
import 'package:hadithsearcher/services/database_service.dart';
import 'package:hadithsearcher/services/telemetry/telemetry_service.dart';
import 'package:hadithsearcher/viewmodels/favourites_viewmodel.dart';
import 'package:hadithsearcher/viewmodels/settings_viewmodel.dart';
import 'package:hadithsearcher/views/favourites/favourites_view.dart';
import 'package:hadithsearcher/views/main_shell.dart';
import 'package:hadithsearcher/widgets/hadith_card.dart';
import 'package:hadithsearcher/widgets/hadith_card_layout.dart';

import 'telemetry/fake_backend.dart';

const hadith = Hadith(
  id: 'card',
  text: 'Hadith text',
  rawi: 'Narrator',
  mohdith: 'Scholar',
  book: 'Source',
  numberOrPage: '1/2',
  grade: 'Exact source grading\nincluding additional details',
  hasAlternateHadithSahih: true,
);

class SavedFavourites extends FavouritesViewModel {
  final List<FavouriteHadith> saved;
  SavedFavourites(this.saved);

  @override
  List<FavouriteHadith> get favourites => saved;
  @override
  bool get isLoading => false;
  @override
  bool get isEmpty => saved.isEmpty;
  @override
  Future<void> loadFavourites() async {}
}

void main() {
  setUpAll(() async {
    final font = FontLoader('Cairo')
      ..addFont(rootBundle.load('assets/fonts/Cairo-Variable.ttf'));
    await font.load();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final width in [320.0, 450.0]) {
    testWidgets(
      'card icons align with Arabic grade and reference at width $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final settings = SettingsViewModel();
        addTearDown(settings.dispose);
        await settings.setFontSize(20);
        await settings.setFontFamily('Cairo');
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: settings,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: HadithCardLayout(
                      text: 'نص الحديث',
                      grading: 'صحيح',
                      attribution: 'الألباني، السلسلة الصحيحة (6/488)',
                      isFavourite: false,
                      onSourceInfo: () {},
                      onExplanation: null,
                      onSimilar: null,
                      onShare: () {},
                      onFavourite: () {},
                      onAlternate: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final reference = tester.getRect(
          find.text('الألباني، السلسلة الصحيحة (6/488)'),
        );
        final icon = tester.getRect(find.byIcon(Icons.error_outline_rounded));
        expect(icon.center.dy, closeTo(reference.center.dy, 1));
        final alternate = find.byTooltip('البديل الصحيح');
        final grade = tester.getRect(find.text('صحيح'));
        expect(
          tester.getRect(alternate).center.dy,
          closeTo(grade.center.dy, 1),
        );
        expect(tester.getRect(alternate).right, lessThan(grade.left));
        expect(
          tester.getSize(alternate).shortestSide,
          greaterThanOrEqualTo(48),
        );
        expect(
          tester
              .getSize(
                find.widgetWithIcon(IconButton, Icons.error_outline_rounded),
              )
              .shortestSide,
          greaterThanOrEqualTo(48),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final language in ['ar', 'en']) {
    testWidgets('shared text matches visible basic card content in $language', (
      tester,
    ) async {
      final settings = SettingsViewModel();
      addTearDown(settings.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: settings,
          child: MaterialApp(
            locale: Locale(language),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: HadithCard(
                  hadith: hadith,
                  isFavourite: false,
                  onFavouriteToggle: () async {},
                ),
              ),
            ),
          ),
        ),
      );
      final context = tester.element(find.byType(HadithCard));
      final visible = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .take(3)
          .map((text) => text.data ?? text.textSpan!.toPlainText())
          .toList();
      expect(
        hadith.citation.cardText(hadith.text, context.l10n),
        '${visible[0]}\n\n${visible[1]}\n${visible[2]}',
      );
    });
  }

  test('saved citations preserve every field, including multiline grading', () {
    final restored = HadithCitation.tryParse(hadith.formattedInfo)!;
    expect(restored.formattedInfo, hadith.formattedInfo);
    expect(restored.grading, 'حكم Scholar: ${hadith.grade}');
    expect(restored.attribution, contains(hadith.rawi));
    expect(restored.attribution, contains(hadith.book));
    expect(restored.attribution, contains(hadith.numberOrPage));
    expect(HadithCitation.tryParse('legacy citation'), isNull);
    const sharedText =
        'Hadith text\n\n'
        'حكم Scholar: Exact source grading\nincluding additional details\n'
        'الراوي: Narrator\nالمصدر: Source\nالصفحة أو الرقم: 1/2';
    expect(hadith.shareText, sharedText);
    final saved = FavouriteHadith.fromDatabase({
      'id': 1,
      ...hadith.toDatabase(),
    });
    expect(saved.shareText, sharedText);
    const legacy = FavouriteHadith(
      id: 2,
      hadithId: 'legacy',
      hadithText: 'Legacy text',
      hadithInfo: 'Legacy citation\nUnstructured extra details',
    );
    expect(
      legacy.shareText,
      'Legacy text\n\nLegacy citation\nUnstructured extra details',
    );
  });

  for (final mode in ['light', 'dark']) {
    testWidgets(
      'card actions and large text fit a narrow phone in $mode mode',
      (tester) async {
        tester.view.physicalSize = const Size(320, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final settings = SettingsViewModel();
        addTearDown(settings.dispose);
        await settings.setFontSize(50);
        await settings.setPadding(30);
        final pressed = <String>[];
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: settings,
            child: MaterialApp(
              theme: mode == 'dark' ? AppTheme.darkTheme : AppTheme.lightTheme,
              builder: (context, child) => Directionality(
                textDirection: TextDirection.rtl,
                child: MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(2)),
                  child: child!,
                ),
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: HadithCardLayout(
                    text: hadith.text,
                    narrator: hadith.rawi,
                    grading: 'خلاصة حكم المحدث: ${hadith.grade}',
                    attribution: 'Scholar، Source (1/2)',
                    isFavourite: true,
                    onExplanation: () => pressed.add('explanation'),
                    onSimilar: () => pressed.add('similar'),
                    onShare: () => pressed.add('share'),
                    onFavourite: () => pressed.add('favourite'),
                    onAlternate: () => pressed.add('alternate'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final textWidgets = tester.widgetList<SelectableText>(
          find.byType(SelectableText),
        );
        expect(
          textWidgets.map((text) => text.style!.fontSize),
          everyElement(50),
        );
        expect(
          textWidgets.map((text) => text.data ?? text.textSpan!.toPlainText()),
          [
            'عن "Narrator": ${hadith.text}',
            'خلاصة حكم المحدث: ${hadith.grade}',
            'Scholar، Source (1/2)',
          ],
        );
        final body = textWidgets.first;
        final prefix = body.textSpan!.children!.first as TextSpan;
        expect(prefix.text, 'عن "Narrator": ');
        expect(prefix.style!.color, isNot(body.style!.color));
        expect(
          prefix.style!.color!.computeLuminance(),
          mode == 'dark'
              ? lessThan(body.style!.color!.computeLuminance())
              : greaterThan(body.style!.color!.computeLuminance()),
        );
        expect(
          find.descendant(
            of: find.byType(HadithCardLayout),
            matching: find.byType(Tooltip),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widgetList<TextButton>(find.byType(TextButton))
              .map(
                (button) => (button.child! as Column).children
                    .whereType<Text>()
                    .single
                    .data,
              ),
          ['الشرح', 'مشابهة', 'محفوظ', 'مشاركة'],
        );
        for (final label in [
          'البديل الصحيح',
          'الشرح',
          'مشابهة',
          'مشاركة',
          'محفوظ',
        ]) {
          final action = label == 'البديل الصحيح'
              ? find.byTooltip(label)
              : find.widgetWithText(TextButton, label);
          await tester.ensureVisible(action);
          await tester.pumpAndSettle();
          await tester.tap(action);
          await tester.pumpAndSettle();
        }
        expect(pressed, [
          'alternate',
          'explanation',
          'similar',
          'share',
          'favourite',
        ]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'saved cards retain complete legacy citations and match results',
    (tester) async {
      final settings = SettingsViewModel();
      addTearDown(settings.dispose);
      final favourites = SavedFavourites([
        FavouriteHadith(
          id: 1,
          hadithId: hadith.id,
          hadithText: hadith.text,
          hadithInfo: hadith.formattedInfo,
          hasAlternate: true,
        ),
        const FavouriteHadith(
          id: 2,
          hadithId: 'legacy',
          hadithText: 'Legacy text',
          hadithInfo: 'Legacy citation\nUnstructured extra details',
        ),
      ]);
      addTearDown(favourites.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider<FavouritesViewModel>.value(
              value: favourites,
            ),
          ],
          child: MaterialApp(home: const FavouritesView()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('خلاصة حكم المحدث: ${hadith.grade}'), findsOneWidget);
      expect(find.text('Scholar، Source (1/2)'), findsOneWidget);
      expect(
        find.text('Legacy citation\nUnstructured extra details'),
        findsOneWidget,
      );
      expect(find.byTooltip('البديل الصحيح'), findsOneWidget);
      final saved = tester.widget<HadithCardLayout>(
        find.byType(HadithCardLayout).first,
      );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: settings,
          child: MaterialApp(
            home: Scaffold(
              body: HadithCard(
                hadith: hadith,
                isFavourite: false,
                onFavouriteToggle: () async {},
              ),
            ),
          ),
        ),
      );
      final result = tester.widget<HadithCardLayout>(
        find.byType(HadithCardLayout),
      );
      expect(result.text, saved.text);
      expect(result.narrator, saved.narrator);
      expect(saved.onSourceInfo, isNotNull);
      expect(result.onSourceInfo, isNotNull);
      expect(result.grading, saved.grading);
      expect(result.attribution, saved.attribution);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'saved hadiths restore their scroll position after tab switches',
    (tester) async {
      final settings = SettingsViewModel();
      final favourites = SavedFavourites([
        for (var index = 0; index < 30; index++)
          FavouriteHadith(
            id: index,
            hadithId: 'saved-$index',
            hadithText: 'Saved hadith $index',
            hadithInfo: hadith.formattedInfo,
          ),
      ]);
      final telemetry = TelemetryService(
        preferences: await SharedPreferences.getInstance(),
        backend: FakeBackend(),
      );
      addTearDown(settings.dispose);
      addTearDown(favourites.dispose);
      addTearDown(telemetry.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider<FavouritesViewModel>.value(
              value: favourites,
            ),
            ChangeNotifierProvider.value(value: telemetry),
          ],
          child: const MaterialApp(home: MainShell(initialIndex: 1)),
        ),
      );
      await tester.pumpAndSettle();

      final list = find.descendant(
        of: find.byType(FavouritesView),
        matching: find.byType(ListView),
      );
      double offset() => tester.widget<ListView>(list).controller!.offset;

      // Use an actual scroll so PageStorage saves the offset when it settles.
      await tester.drag(list, const Offset(0, -640));
      await tester.pumpAndSettle();
      final before = offset();
      expect(before, greaterThan(500));

      await tester.tap(find.byType(NavigationDestination).at(2));
      await tester.pumpAndSettle();
      expect(list, findsNothing);
      await tester.tap(find.byType(NavigationDestination).at(1));
      await tester.pumpAndSettle();
      expect(offset(), before);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
