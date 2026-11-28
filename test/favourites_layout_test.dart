import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadithsearcher/l10n/localization.dart';
import 'package:hadithsearcher/services/database_service.dart';
import 'package:hadithsearcher/viewmodels/favourites_viewmodel.dart';
import 'package:hadithsearcher/viewmodels/settings_viewmodel.dart';
import 'package:hadithsearcher/views/favourites/favourites_view.dart';
import 'package:provider/provider.dart';

class _Favourites extends FavouritesViewModel {
  bool loading = true;
  @override
  final List<FavouriteHadith> favourites;

  _Favourites({this.favourites = const []});

  @override
  bool get isLoading => loading;
  @override
  bool get isEmpty => favourites.isEmpty && !loading;
  @override
  Future<void> loadFavourites() async {}

  void finishLoading() {
    loading = false;
    notifyListeners();
  }

  void startLoading() {
    loading = true;
    notifyListeners();
  }
}

void main() {
  testWidgets('favourites remain scrollable when a reload finishes mid-fade', (
    tester,
  ) async {
    final vm = _Favourites(
      favourites: List.generate(
        30,
        (i) => FavouriteHadith(
          id: i,
          hadithId: 'item-$i',
          hadithText: 'Saved hadith $i',
          hadithInfo: 'Source',
        ),
      ),
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<FavouritesViewModel>.value(value: vm),
          ChangeNotifierProvider(create: (_) => SettingsViewModel()),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: FavouritesView(),
        ),
      ),
    );
    vm.finishLoading();
    await tester.pumpAndSettle();
    vm.startLoading();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    vm.finishLoading();
    await tester.pump();

    final lists = find.byType(ListView);
    expect(lists, findsNWidgets(2));
    final controller = tester.widget<ListView>(lists.last).controller!;
    final current = controller.positions.last;
    await tester.drag(lists.last, const Offset(0, -1100));
    await tester.drag(lists.last, const Offset(0, 160));
    expect(tester.takeException(), isNull);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(lists, findsNWidgets(2));
    expect(find.byType(FloatingActionButton), findsOneWidget);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(controller.position, same(current));
    expect(current.pixels, 0);
  });

  testWidgets('empty favourites stay centered throughout the loading fade', (
    tester,
  ) async {
    final vm = _Favourites();
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<FavouritesViewModel>.value(
        value: vm,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: FavouritesView(),
        ),
      ),
    );
    await tester.pump();
    vm.finishLoading();
    await tester.pump();
    final initial = tester.getCenter(
      find.byIcon(Icons.bookmark_border_rounded),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(
      tester.getCenter(find.byIcon(Icons.bookmark_border_rounded)),
      initial,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.byIcon(Icons.bookmark_border_rounded)),
      initial,
    );
    expect(initial.dy, greaterThan(200));
    expect(tester.takeException(), isNull);
  });
}
