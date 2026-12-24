import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hadithsearcher/app.dart';
import 'package:hadithsearcher/services/shared_text_service.dart';
import 'package:hadithsearcher/services/telemetry/telemetry_service.dart';
import 'package:hadithsearcher/viewmodels/search_viewmodel.dart';

import 'fixtures/search_catalogs.dart';
import 'telemetry/fake_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a warm share arriving during initialization takes precedence',
    () async {
      final initial = Completer<String>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SharedTextService.channel,
        (_) => initial.future,
      );
      addTearDown(
        () =>
            messenger.setMockMethodCallHandler(SharedTextService.channel, null),
      );
      final initialization = SharedTextService.instance.initialize();
      final delivered = Completer<void>();
      TestWidgetsFlutterBinding.instance.channelBuffers.push(
        SharedTextService.channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('sharedText', {
            'text': 'newer selection',
            'autoSearch': true,
          }),
        ),
        (_) => delivered.complete(),
      );
      await delivered.future;
      initial.complete('older initial share');
      await initialization;
      expect(SharedTextService.instance.takePendingText(), (
        text: 'newer selection',
        autoSearch: true,
      ));
    },
  );

  testWidgets(
    'cold shares wait for welcome and consent; warm shares open editable search once',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SharedTextService.channel,
        (call) async => ' initial shared text ',
      );
      addTearDown(
        () =>
            messenger.setMockMethodCallHandler(SharedTextService.channel, null),
      );
      await SharedTextService.instance.initialize();
      final telemetry = TelemetryService(
        preferences: await SharedPreferences.getInstance(),
        backend: FakeBackend(),
      );
      addTearDown(telemetry.dispose);
      await tester.pumpWidget(
        HadithSearcherApp(
          initialThemeMode: ThemeMode.light,
          telemetry: telemetry,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byKey(const Key('complete-welcome')), findsOneWidget);
      expect(find.text('initial shared text'), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('complete-welcome')));
      await tester.tap(find.byKey(const Key('complete-welcome')));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byKey(const Key('analytics-consent')), findsOneWidget);
      await telemetry.save(diagnostics: false, analytics: false);
      await tester.pumpAndSettle();
      expect(find.text('initial shared text'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.text('الإعدادات').last);
      await tester.pumpAndSettle();
      final accepted = Completer<void>();
      tester.binding.channelBuffers.push(
        SharedTextService.channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('sharedText', {
            'text': 'second shared text',
            'autoSearch': false,
          }),
        ),
        (_) => accepted.complete(),
      );
      await accepted.future;
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      expect(find.text('second shared text'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'edited phrase');
      await tester.tap(find.text('الإعدادات').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('البحث').last);
      await tester.pumpAndSettle();
      expect(find.text('edited phrase'), findsOneWidget);
      expect(SharedTextService.instance.takePendingText(), isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('cold and warm text selections submit once with saved filters', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'welcomeCompleted': true,
      'notificationsSetupCompleted': true,
      'searchWay.code': 'p',
      'searchWay': 'بحث مطابق',
      'searchGrade': 'أحاديث صحيحة',
      'searchExcludedWords': 'السفر',
    });
    await seedCatalogCache();
    const selection = {'text': ' إنما الأعمال بالنيات ', 'autoSearch': true};
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SharedTextService.channel,
      (_) async => selection,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SharedTextService.channel, null),
    );
    await SharedTextService.instance.initialize();
    final telemetry = TelemetryService(
      preferences: await SharedPreferences.getInstance(),
      backend: FakeBackend(),
    );
    addTearDown(telemetry.dispose);
    await telemetry.save(diagnostics: false, analytics: false);

    final searches = <Uri>[];
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          HadithSearcherApp(
            initialThemeMode: ThemeMode.light,
            telemetry: telemetry,
          ),
        );
        await tester.pumpAndSettle();
        expect(searches, hasLength(1));
        expect(find.text('إنما الأعمال بالنيات'), findsOneWidget);

        await tester.tap(find.text('الإعدادات').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('البحث').last);
        await tester.pumpAndSettle();
        expect(searches, hasLength(1));

        final vm = tester
            .element(find.byType(TextField))
            .read<SearchViewModel>();
        vm.toggleAdvancedSearch();
        vm.setExcludedWords('unsaved draft');
        await tester.pumpAndSettle();
        final accepted = Completer<void>();
        tester.binding.channelBuffers.push(
          SharedTextService.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('sharedText', selection),
          ),
          (_) => accepted.complete(),
        );
        await accepted.future;
        await tester.pumpAndSettle();
        expect(searches, hasLength(2));
        for (final search in searches) {
          expect(
            search.queryParameters,
            containsPair('value', 'إنما الأعمال بالنيات'),
          );
          expect(search.queryParameters, containsPair('st', 'p'));
          expect(search.queryParameters, containsPair('d[]', '1'));
          expect(search.queryParameters, containsPair('xclude', 'السفر'));
        }
        expect(vm.isAdvancedSearchOpen, isFalse);
        expect(tester.testTextInput.isVisible, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      () => MockClient((request) async {
        if (request.url.path == '/v1/site/hadith/search') {
          searches.add(request.url);
        }
        return http.Response(
          '{"data":[],"metadata":{"hasNextPage":false}}',
          200,
        );
      }),
    );
  });
}
