import 'fixtures/search_catalogs.dart';
import 'package:hadithsearcher/widgets/app_dropdown.dart';
import 'package:hadithsearcher/widgets/api_details_sheet.dart';
import 'package:hadithsearcher/widgets/hadith_reading_sheet.dart';
import 'package:hadithsearcher/services/api_service.dart';
import 'package:hadithsearcher/widgets/hadith_card_layout.dart';
import 'package:hadithsearcher/widgets/app_loading_indicator.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:hadithsearcher/models/settings.dart';
import 'package:hadithsearcher/models/search_option.dart';
import 'package:hadithsearcher/viewmodels/search_viewmodel.dart';
import 'package:hadithsearcher/viewmodels/settings_viewmodel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hadithsearcher/app.dart';
import 'package:hadithsearcher/views/search/search_view.dart';
import 'package:hadithsearcher/services/telemetry/telemetry_service.dart';
import 'telemetry/fake_backend.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> mount(
    WidgetTester tester, {
    double width = 320,
    bool includeNarrators = true,
    NavigationMode navigationMode = NavigationMode.traditional,
  }) async {
    await seedCatalogCache(includeNarrators: includeNarrators);
    tester.view.physicalSize = Size(width, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('welcomeCompleted', true);
    await prefs.setBool('notificationsSetupCompleted', true);
    final telemetry = TelemetryService(
      preferences: await SharedPreferences.getInstance(),
      backend: FakeBackend(),
    );
    await telemetry.save(diagnostics: false, analytics: false);
    addTearDown(telemetry.dispose);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(
          tester.view,
        ).copyWith(navigationMode: navigationMode),
        child: HadithSearcherApp(
          initialThemeMode: ThemeMode.light,
          telemetry: telemetry,
        ),
      ),
    );
    await finishCatalogPreload(
      tester,
      tester
          .element(find.byType(MaterialApp))
          .read<SearchViewModel>()
          .preloadCatalogs(),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'search text survives tab switches but starts blank after reopening',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'searchQuery': 'old saved query',
        'recentSearches': ['old saved query'],
      });
      await mount(tester, width: 800);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(find.text('عمليات البحث الأخيرة'), findsNothing);
      expect(find.text('old saved query'), findsNothing);
      expect(
        (await SharedPreferences.getInstance()).containsKey('recentSearches'),
        isFalse,
      );
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'session query');
      await tester.tap(find.text('الإعدادات').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('البحث').last);
      await tester.pumpAndSettle();
      expect(find.text('session query'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
      await mount(tester, width: 800);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(
        (await SharedPreferences.getInstance()).containsKey('searchQuery'),
        isFalse,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('search focus requires a tap every time it is regained', (
    tester,
  ) async {
    await mount(tester, width: 800);
    final field = find.byType(TextField).first;
    final focus = tester
        .widget<EditableText>(find.byType(EditableText).first)
        .focusNode;
    expect(focus.hasFocus, isFalse);
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    for (var i = 0; i < 12; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focus.hasFocus, isFalse);
    }
    await tester.tap(field);
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(field, 'query');
    final dialog = showDialog<void>(
      context: tester.element(field),
      builder: (_) => const AlertDialog(content: Text('Focus test')),
    );
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await dialog;
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    await tester.tap(field);
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    focus.unfocus();
    await tester.pump();
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isFalse);
    await tester.tap(field);
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  for (final navigation in NavigationMode.values) {
    for (final sources in [false, true]) {
      for (final dismissal in ['close', 'barrier', 'back']) {
        testWidgets(
          '${sources ? 'sources' : 'explanation'} cancellation by $dismissal does not restore search focus in ${navigation.name} navigation',
          (tester) async {
            await mount(tester, width: 800, navigationMode: navigation);
            final field = find.byType(TextField).first;
            final focus = tester.widget<TextField>(field).focusNode!;
            await tester.tap(field);
            await tester.pump();
            expect(focus.hasFocus, isTrue);
            final pending = Completer<ApiResult<String>>();
            final context = tester.element(field);
            final dialog = sources
                ? showApiDetailsSheet<String>(
                    context,
                    title: 'أصول الحديث',
                    load: () => pending.future,
                    format: (value) => value,
                  )
                : showExplanationSheet(
                    context,
                    load: () async => ApiResult.success('نص الشرح'),
                  );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            expect(find.byType(BottomSheet), findsOneWidget);
            if (dismissal == 'close') {
              await tester.tap(find.byTooltip('إغلاق'));
            } else if (dismissal == 'barrier') {
              await tester.tapAt(const Offset(5, 5));
            } else {
              await tester.binding.handlePopRoute();
            }
            await dialog;
            pending.complete(ApiResult.success('Late source details'));
            await tester.pumpAndSettle();
            expect(find.byType(BottomSheet), findsNothing);
            expect(focus.hasFocus, isFalse);
            expect(tester.testTextInput.isVisible, isFalse);
            focus.requestFocus();
            await tester.pump();
            expect(focus.hasFocus, isFalse);
            await tester.tap(field);
            await tester.pump();
            expect(focus.hasFocus, isTrue);
            expect(tester.testTextInput.isVisible, isTrue);
            await tester.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'switch backgrounds stay inside the scrolling panel in ${mode.name} mode',
      (tester) async {
        await mount(tester);
        await tester
            .element(find.byType(SearchView))
            .read<SettingsViewModel>()
            .setTheme(
              mode == ThemeMode.dark
                  ? ThemePreference.dark
                  : ThemePreference.light,
            );
        await tester.pumpAndSettle();
        expect(
          Theme.of(tester.element(find.byType(SearchView))).brightness,
          mode == ThemeMode.dark ? Brightness.dark : Brightness.light,
        );
        final field = find.byType(TextField).first;
        final fieldRect = tester.getRect(field);
        final capture = find
            .ancestor(
              of: find.byType(SearchView),
              matching: find.byType(RepaintBoundary),
            )
            .first;
        Future<List<int>> fieldPixel() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(capture);
          final origin = tester.getTopLeft(capture);
          return (await tester.runAsync(() async {
            final picture = await boundary.toImage();
            final bytes = await picture.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            final x = (fieldRect.left + 24 - origin.dx).round();
            final y = (fieldRect.center.dy - origin.dy).round();
            final offset = (y * picture.width + x) * 4;
            final pixel = bytes!.buffer.asUint8List().sublist(
              offset,
              offset + 4,
            );
            picture.dispose();
            return pixel;
          }))!;
        }

        final original = await fieldPixel();
        await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
        await tester.pumpAndSettle();
        final row = find.widgetWithText(SwitchListTile, 'تذكّر عوامل التصفية');
        final scroll = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(SingleChildScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        scroll.position.jumpTo(tester.getCenter(row).dy - fieldRect.center.dy);
        await tester.pumpAndSettle();
        expect(tester.getRect(row).overlaps(fieldRect), isTrue);
        expect(await fieldPixel(), original);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('remember filters uses a switch and saves its value', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, 'تذكّر عوامل التصفية');
    expect(
      tester.getTopLeft(toggle).dy,
      lessThan(tester.getTopLeft(find.byType(AppDropdown<bool>)).dy),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(find.byType(CheckboxListTile), findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(find.byKey(const Key('filter-customized-indicator')), findsNothing);
    expect(
      (await SharedPreferences.getInstance()).getBool('advancedSaveCheckbox'),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('specialist dropdown applies and persists both choices', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    final dropdown = find.byType(AppDropdown<bool>);
    expect(tester.widget<AppDropdown<bool>>(dropdown).value, isFalse);
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('مفعّل'));
    await tester.pumpAndSettle();
    expect(tester.widget<AppDropdown<bool>>(dropdown).value, isTrue);
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getBool('searchSpecialist'),
      isTrue,
    );
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('غير مفعّل').last);
    await tester.pumpAndSettle();
    expect(tester.widget<AppDropdown<bool>>(dropdown).value, isFalse);
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getBool('searchSpecialist'),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('filter icons align and specialist follows the narrator field', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    final icons = find.descendant(
      of: find.byType(InputDecorator),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Icon &&
            [
              Icons.expand_more_rounded,
              Icons.search_rounded,
            ].contains(widget.icon),
      ),
    );
    expect(icons, findsNWidgets(7));
    final positions = icons
        .evaluate()
        .map((element) => tester.getCenter(find.byWidget(element.widget)).dx)
        .toList();
    for (final position in positions) {
      expect(position, closeTo(positions.first, .01));
    }
    final narrator = find.ancestor(
      of: find.text('الراوي'),
      matching: find.byType(InputDecorator),
    );
    expect(
      tester.getTopLeft(find.byType(AppDropdown<bool>)).dy,
      greaterThan(tester.getBottomLeft(narrator).dy),
    );
    expect(
      find.text('يشمل اختلاف أحكام المحدثين وتفاصيل الأسانيد'),
      findsNothing,
    );
    expect(
      tester
          .widgetList<TextField>(find.byType(TextField))
          .last
          .decoration!
          .hintText,
      'مثال: السفر',
    );
    await tester.pumpWidget(const SizedBox());
  });

  for (final mode in ['light', 'dark']) {
    testWidgets(
      'search scrolling and app bar appearance persist in $mode mode',
      (tester) async {
        await http.runWithClient(
          () async {
            await mount(tester, width: 800);
            await tester
                .element(find.byType(TextField))
                .read<SettingsViewModel>()
                .setTheme(
                  mode == 'dark' ? ThemePreference.dark : ThemePreference.light,
                );
            await tester.pumpAndSettle();
            await tester.tap(find.byType(TextField));
            await tester.enterText(find.byType(TextField), 'first query');
            await tester.tap(find.widgetWithText(ElevatedButton, 'بحث'));
            await tester.pumpAndSettle();
            final list = find.descendant(
              of: find.byType(SearchView),
              matching: find.byType(ListView),
            );
            final firstController = tester.widget<ListView>(list).controller!;
            firstController.jumpTo(1400);
            await tester.pumpAndSettle();
            final savedOffset = firstController.offset;
            final appBarMaterial = find
                .descendant(
                  of: find.byType(AppBar),
                  matching: find.byType(Material),
                )
                .first;
            expect(tester.widget<Material>(appBarMaterial).elevation, 0);
            expect(
              tester.widget<Material>(appBarMaterial).color,
              mode == 'light' ? Colors.white : Colors.black,
            );
            await tester.tap(find.text('الإعدادات').last);
            await tester.pumpAndSettle();
            await tester.tap(find.text('البحث').last);
            await tester.pumpAndSettle();
            expect(
              tester.widget<ListView>(list).controller!.offset,
              closeTo(savedOffset, 1),
            );
            await tester.tap(find.byType(TextField));
            await tester.enterText(find.byType(TextField), 'second query');
            await tester.tap(find.widgetWithText(ElevatedButton, 'بحث'));
            await tester.pumpAndSettle();
            expect(tester.widget<ListView>(list).controller!.offset, 0);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
          },
          () => MockClient(
            (request) async => request.url.path.startsWith('/v1/data/')
                ? http.Response('[]', 200)
                : http.Response(
                    jsonEncode({
                      'metadata': {'hasNextPage': false},
                      'data': List.generate(
                        30,
                        (index) => {
                          'hadithId': 'item$index',
                          'hadith': 'Hadith text for result $index',
                          'rawi': 'narrator',
                          'mohdith': 'scholar',
                          'book': 'source',
                          'numberOrPage': '$index',
                          'grade': 'grading',
                        },
                      ),
                    }),
                    200,
                  ),
          ),
        );
      },
    );
  }

  testWidgets('narrator picker reuses startup catalog', (tester) async {
    final requests = <Uri>[];
    await http.runWithClient(
      () async {
        await mount(tester, includeNarrators: false);
        expect(requests.map((url) => url.path), ['/v1/data/rawi']);
        await tester.tap(find.byType(TextField));
        await tester.enterText(find.byType(TextField), 'query');
        final searchFocus = tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode;
        await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
        await tester.pumpAndSettle();
        expect(requests.map((url) => url.path), ['/v1/data/rawi']);
        await tester.ensureVisible(find.text('جميع الرواة'));
        await tester.tap(find.text('جميع الرواة'));
        await tester.pump();
        await tester.runAsync(() async {
          for (var i = 0; i < 200; i++) {
            await tester.pump();
            if (find.byType(AppLoadingIndicator).evaluate().isEmpty) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        });
        await tester.pumpAndSettle();
        expect(requests.map((url) => url.path), ['/v1/data/rawi']);
        await tester.tap(find.text('راوٍ آخر'));
        await tester.pumpAndSettle();
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();
        expect(searchFocus.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
        await tester.pumpAndSettle();
        expect(requests.last.queryParameters['rawi[]'], '8918');
        await tester.tap(find.byTooltip('إظهار عوامل التصفية النشطة'));
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(Chip, 'الراوي: عمر بن الخطاب'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      () => MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          jsonEncode(
            request.url.path == '/v1/data/rawi'
                ? {
                    'data': [
                      {'key': '8918', 'value': 'عمر بن الخطاب'},
                      {'key': '42', 'value': 'راوٍ آخر'},
                    ],
                  }
                : {
                    'metadata': {'hasNextPage': false},
                    'data': [],
                  },
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
  });

  for (final sheet in [false, true]) {
    testWidgets(
      'outside touch dismisses ${sheet ? 'filter sheet' : 'main'} search keyboard',
      (tester) async {
        await mount(tester, width: 800);
        if (sheet) {
          await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('جميع الرواة'));
          await tester.tap(find.text('جميع الرواة'));
          await tester.pump();
          await tester.runAsync(() async {
            for (var i = 0; i < 200; i++) {
              await tester.pump();
              if (find.byType(AppLoadingIndicator).evaluate().isEmpty) break;
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
          });
          await tester.pumpAndSettle();
        }
        final field = sheet
            ? find.descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(TextField),
              )
            : find.byType(TextField);
        await tester.tap(field);
        await tester.enterText(field, 'query');
        await tester.pumpAndSettle();
        final editable = tester.widget<EditableText>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        expect(editable.focusNode.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        await tester.tapAt(
          Offset(2, tester.getCenter(field).dy),
          kind: ui.PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle();
        expect(editable.focusNode.hasFocus, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(editable.controller.text, 'query');
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('touching outside excluded words dismisses focus and keyboard', (
    tester,
  ) async {
    await mount(tester, width: 800);
    await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
    await tester.pumpAndSettle();
    final field = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == 'مثال: السفر',
    );
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.tap(field);
    await tester.enterText(field, 'السفر');
    await tester.pumpAndSettle();
    final editable = tester.widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tapAt(
      Offset(2, tester.getCenter(field).dy),
      kind: ui.PointerDeviceKind.touch,
    );
    await tester.pumpAndSettle();

    expect(editable.focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(editable.controller.text, 'السفر');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('advanced controls fit a narrow phone', (tester) async {
    await mount(tester);
    await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.byWidgetPredicate((widget) => widget is AppDropdown),
      findsNWidgets(3),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('active filter row starts collapsed and can be toggled without clearing filters', (
    tester,
  ) async {
    await mount(tester);
    expect(find.byType(Badge), findsNothing);
    final vm = tester.element(find.byType(SearchView)).read<SearchViewModel>();
    vm.setSelectedOptions(SearchFilter.grade, [grades[1]]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final toggleFinder = find.byKey(const ValueKey('active-filters-toggle'));
    final fadeIn = tester.widget<FadeTransition>(
      find
          .ancestor(of: toggleFinder, matching: find.byType(FadeTransition))
          .first,
    );
    expect(fadeIn.opacity.value, inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    final activeFilters = List<String>.of(vm.activeFilters);
    final transition = find.byKey(const ValueKey('active-filters-transition'));
    expect(tester.getSize(transition).height, 0);
    expect(find.byType(Chip), findsNothing);
    expect(find.text('مسح'), findsNothing);
    final actions = tester.widget<AppBar>(find.byType(AppBar)).actions!;
    expect(actions.first, isA<AnimatedSwitcher>());
    expect(
      tester.widget<IconButton>(toggleFinder).tooltip,
      'إظهار عوامل التصفية النشطة',
    );
    expect(actions.last, isA<TextButton>());
    expect(find.byTooltip('البحث المتقدم'), findsNothing);
    final filtersButton = tester.getRect(
      find.widgetWithText(TextButton, 'التصفية'),
    );
    final filtersLabel = tester.getRect(find.text('التصفية'));
    expect(filtersButton.left, greaterThanOrEqualTo(10));
    expect(filtersLabel.left, greaterThanOrEqualTo(filtersButton.left + 10));
    expect(filtersLabel.right, lessThanOrEqualTo(filtersButton.right - 10));
    expect(
      find.descendant(
        of: find.byType(Badge),
        matching: find.text('${activeFilters.length}'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('إظهار عوامل التصفية النشطة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(transition).height, inExclusiveRange(0, 58));
    await tester.pumpAndSettle();
    expect(tester.getSize(transition).height, 58);
    expect(find.byType(Chip), findsWidgets);
    expect(vm.activeFilters, activeFilters);
    await tester.tap(find.byTooltip('إخفاء عوامل التصفية النشطة'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(transition).height, inExclusiveRange(0, 58));
    await tester.pumpAndSettle();
    expect(tester.getSize(transition).height, 0);
    expect(find.byType(Chip), findsNothing);
    expect(find.text('مسح'), findsNothing);
    expect(vm.activeFilters, activeFilters);
    await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((widget) => widget is AppDropdown),
      findsNWidgets(3),
    );
    await tester.tap(find.widgetWithText(TextButton, 'التصفية'));
    await tester.pumpAndSettle();
    expect(find.byType(Chip), findsNothing);
    await tester.tap(find.byTooltip('إظهار عوامل التصفية النشطة'));
    await tester.pumpAndSettle();
    expect(find.byType(Chip), findsWidgets);
    await tester.tap(find.text('مسح'));
    await tester.pumpAndSettle();
    expect(vm.activeFilters, isEmpty);
    expect(find.byType(Badge), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'filter row has equal gaps above and below, including while results scroll',
    (tester) async {
      await http.runWithClient(
        () async {
          await mount(tester);
          final vm = tester
              .element(find.byType(SearchView))
              .read<SearchViewModel>();
          vm.setSelectedOptions(SearchFilter.grade, [grades[1]]);
          await vm.setShowActiveFilters(true);
          await vm.search('الصلاة');
          await tester.pumpAndSettle();
          final row = find.byKey(const ValueKey('active-filters-row'));
          final field = find.byType(TextField).first;
          final results = find.byWidgetPredicate(
            (widget) =>
                widget is ListView && widget.scrollDirection == Axis.vertical,
          );
          final firstCard = find.byType(HadithCardLayout).first;
          final surface = find
              .descendant(of: firstCard, matching: find.byType(DecoratedBox))
              .first;
          final above =
              tester.getTopLeft(row).dy - tester.getBottomLeft(field).dy;
          final below =
              tester.getTopLeft(results).dy - tester.getBottomLeft(row).dy;
          expect(above, 10);
          expect(below, above);
          expect(tester.getTopLeft(surface).dy, tester.getTopLeft(results).dy);
          final cardInset =
              tester.getTopLeft(surface).dy - tester.getTopLeft(results).dy;
          await tester.tap(find.byTooltip('إخفاء عوامل التصفية النشطة'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            tester.getTopLeft(surface).dy - tester.getTopLeft(results).dy,
            cardInset,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('إظهار عوامل التصفية النشطة'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            tester.getTopLeft(surface).dy - tester.getTopLeft(results).dy,
            cardInset,
          );
          await tester.pumpAndSettle();
          await tester.drag(results, const Offset(0, -400));
          await tester.pumpAndSettle();
          expect(
            tester.getTopLeft(results).dy - tester.getBottomLeft(row).dy,
            above,
          );
          expect(tester.takeException(), isNull);
        },
        () => MockClient(
          (_) async => http.Response(
            jsonEncode({
              'metadata': {'hasNextPage': false},
              'data': List.generate(
                20,
                (index) => {
                  'hadithId': 'spacing-$index',
                  'hadith': List.filled(30, 'نص الحديث').join(' '),
                  'grade': 'صحيح',
                  'rawi': 'راو',
                  'mohdith': 'محدث',
                  'book': 'كتاب',
                  'bookId': '1',
                  'mohdithId': '1',
                },
              ),
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );
    },
  );

  testWidgets('the search field remains editable during a request', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    final notice = find.text('يدعم البحث حاليًا اللغة العربية فقط.');
    await http.runWithClient(
      () async {
        await mount(tester, width: 400);
        await tester.tap(find.byType(TextField));
        await tester.enterText(find.byType(TextField), 'الصلاة prayer');
        expect(tester.testTextInput.isVisible, isTrue);
        await tester.tap(find.widgetWithText(ElevatedButton, 'بحث'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.testTextInput.isVisible, isFalse);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(notice, findsNothing);
        expect(find.byType(TextField), findsOneWidget);
        await tester.tap(find.byType(TextField));
        const arabicQuery = 'الصَّلَاة ١٢ 34؟ 🙂';
        await tester.enterText(find.byType(TextField), arabicQuery);
        expect(find.text(arabicQuery), findsOneWidget);
        response.complete(
          http.Response(
            '{"metadata":{"length":0,"hasNextPage":false},"data":[]}',
            200,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('لا توجد نتائج'), findsOneWidget);
        expect(notice, findsOneWidget);
        expect(find.text('جرب استخدام كلمات أو إعدادات أخرى'), findsNothing);

        await tester.tap(find.widgetWithText(ElevatedButton, 'بحث'));
        await tester.pumpAndSettle();
        expect(find.text('لا توجد نتائج'), findsOneWidget);
        expect(notice, findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      () => MockClient(
        (request) => request.url.path.startsWith('/v1/data/')
            ? Future.value(http.Response('[]', 200))
            : response.future,
      ),
    );
  });

  testWidgets(
    'a connection error shows its title and retry without help text',
    (tester) async {
      await http.runWithClient(
        () async {
          await mount(tester, width: 400);
          await tester.tap(find.byType(TextField));
          await tester.enterText(find.byType(TextField), 'prayer');
          await tester.tap(find.widgetWithText(ElevatedButton, 'بحث'));
          await tester.pumpAndSettle();

          expect(find.text('خطأ بالإتصال بالإنترنت'), findsOneWidget);
          expect(
            find.widgetWithText(ElevatedButton, 'أعد المحاولة'),
            findsOneWidget,
          );
          expect(
            find.text('تأكد من إتصالك بالإنترنت وأعد المحاولة'),
            findsNothing,
          );
          expect(
            find.text('يدعم البحث حاليًا اللغة العربية فقط.'),
            findsNothing,
          );
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          if (request.url.path.startsWith('/v1/data/')) {
            return http.Response('[]', 200);
          }
          throw http.ClientException('Offline', request.url);
        }),
      );
    },
  );

  testWidgets(
    'search history appears on focus, filters while typing, submits, removes, and clears',
    (tester) async {
      final queries = <String>[];
      await http.runWithClient(
        () async {
          SharedPreferences.setMockInitialValues({
            'searchHistory': [
              'إنما الأعمال بالنيات',
              'الصَّلَاةُ نُورٌ',
              'بر الوالدين',
            ],
          });
          await mount(tester, width: 400);

          final panel = find.byKey(const ValueKey('search-history-panel'));
          final field = find.byType(TextField);

          // Hidden until the user focuses the search bar.
          expect(panel, findsNothing);

          await tester.tap(field);
          await tester.pumpAndSettle();
          expect(panel, findsOneWidget);
          expect(find.text('عمليات البحث الأخيرة'), findsOneWidget);
          expect(find.text('إنما الأعمال بالنيات'), findsOneWidget);
          expect(find.text('الصَّلَاةُ نُورٌ'), findsOneWidget);
          expect(find.text('بر الوالدين'), findsOneWidget);

          // Typing filters history with Arabic normalization.
          await tester.enterText(field, 'الصلاه');
          await tester.pumpAndSettle();
          expect(find.text('الصَّلَاةُ نُورٌ'), findsOneWidget);
          expect(find.text('إنما الأعمال بالنيات'), findsNothing);
          expect(find.text('بر الوالدين'), findsNothing);

          // Clear button clears text and shows full history again while keeping focus.
          await tester.tap(find.byTooltip('مسح البحث'));
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(field).controller!.text, isEmpty);
          expect(find.text('بر الوالدين'), findsOneWidget);

          // Removing a single item keeps the history panel open and focused.
          await tester.tap(find.byTooltip('إزالة من السجل').last);
          await tester.pumpAndSettle();
          expect(panel, findsOneWidget);
          expect(find.text('بر الوالدين'), findsNothing);
          expect(find.text('الصَّلَاةُ نُورٌ'), findsOneWidget);

          // Tapping an entry fills the field, hides the panel, and runs the search.
          await tester.tap(find.text('الصَّلَاةُ نُورٌ'));
          await tester.pumpAndSettle();
          expect(panel, findsNothing);
          expect(queries, ['الصَّلَاةُ نُورٌ']);
          expect(
            tester.widget<TextField>(field).controller!.text,
            'الصَّلَاةُ نُورٌ',
          );

          // Re-focusing with the submitted query still shows all history entries.
          await tester.tap(field);
          await tester.pumpAndSettle();
          expect(panel, findsOneWidget);
          expect(find.text('إنما الأعمال بالنيات'), findsOneWidget);

          // Tapping outside dismisses focus and hides the panel.
          await tester.tapAt(
            Offset(2, tester.getCenter(field).dy),
            kind: ui.PointerDeviceKind.touch,
          );
          await tester.pumpAndSettle();
          expect(panel, findsNothing);

          // Re-focus and clear all history.
          await tester.tap(field);
          await tester.pumpAndSettle();
          expect(panel, findsOneWidget);
          await tester.tap(find.widgetWithText(TextButton, 'مسح'));
          await tester.pumpAndSettle();
          expect(panel, findsNothing);

          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          if (request.url.path.startsWith('/v1/data/')) {
            return http.Response('[]', 200);
          }
          queries.add(request.url.queryParameters['value'] ?? '');
          return http.Response(
            jsonEncode({
              'metadata': {'hasNextPage': false},
              'data': [
                {
                  'hadithId': 'h1',
                  'hadith': 'نص الحديث',
                  'rawi': 'راو',
                  'mohdith': 'محدث',
                  'book': 'كتاب',
                  'numberOrPage': '1',
                  'grade': 'صحيح',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
    },
  );

  testWidgets(
    'settings toggle controls search history visibility and omits privacy divider',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'searchHistory': ['إنما الأعمال بالنيات'],
      });
      await mount(tester, width: 400);

      // Go to Settings tab.
      await tester.tap(find.text('الإعدادات').last);
      await tester.pumpAndSettle();

      final toggle = find.byKey(const Key('settings-search-history-toggle'));
      final privacyTile = find.text('الخصوصية والقياس الاختياري');
      await tester.scrollUntilVisible(privacyTile, 200);
      await tester.pumpAndSettle();

      expect(find.text('عام'), findsOneWidget);
      expect(find.text('الإشعارات والتحديثات'), findsNothing);
      expect(toggle, findsOneWidget);
      expect(
        tester.getTopLeft(toggle).dy,
        lessThan(
          tester
              .getTopLeft(find.byKey(const Key('settings-notifications-toggle')))
              .dy,
        ),
      );
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      expect(privacyTile, findsOneWidget);
      expect(find.byType(Divider), findsNothing);

      // Turn off showing search history.
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(
        (await SharedPreferences.getInstance()).getBool('showSearchHistory'),
        isFalse,
      );

      // Return to Search tab and focus the field: history panel stays hidden.
      await tester.tap(find.text('البحث').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-history-panel')), findsNothing);

      // Turn it back on and verify history shows again.
      await tester.tap(find.text('الإعدادات').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(toggle, 200);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

      await tester.tap(find.text('البحث').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-history-panel')), findsOneWidget);
      expect(find.text('إنما الأعمال بالنيات'), findsOneWidget);

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
