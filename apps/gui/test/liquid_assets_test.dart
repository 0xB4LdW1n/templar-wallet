// The Liquid page's pieces: the split ring (ShareDonut); the asset detail,
// which opens as the app's dialog — not a bottom sheet — on desktop; and
// "Issued assets", which carries the three asset operations over the list
// of what this wallet issued, each asset kept apart from its reissuance
// token.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/features/dashboard/models/dashboard_data.dart';
import 'package:templar_wallet/app/routes.dart';
import 'package:templar_wallet/features/liquid/asset_detail_dialog.dart';
import 'package:templar_wallet/features/liquid/liquid_issued.dart';
import 'package:templar_wallet/features/liquid/liquid_screen.dart';
import 'package:templar_wallet/services/issued_asset_store.dart';
import 'package:templar_wallet/shared/widgets/share_donut.dart';
import 'package:templar_wallet/theme/app_scheme.dart';

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(brightness: Brightness.dark),
  home: Scaffold(body: Center(child: child)),
);

const _lbtc = ShareSlice(
  id: 'lbtc',
  label: 'Liquid Bitcoin',
  amount: '0.00500000 LBTC',
  color: Colors.teal,
  value: 750000,
);
const _gold = ShareSlice(
  id: 'gold',
  label: 'Gold note',
  amount: '2 GOLD',
  color: Colors.amber,
  value: 250000,
);
const _token = UnpricedShare(id: 'token', label: 'Test token', amount: '7 TKN');

/// The ring's painter, read through its fields: how many unpriced marks the
/// orbit carries and which one is selected.
dynamic _ring(WidgetTester t) => t
    .widget<CustomPaint>(
      find.byWidgetPredicate(
        (w) => w is CustomPaint && '${w.painter.runtimeType}' == '_RingPainter',
      ),
    )
    .painter;

/// Where unpriced mark [i] of [n] sits on a ring of [size] in [box]: on the
/// orbit, evenly spaced, clockwise from twelve o'clock.
Offset _markAt(Rect box, double size, int i, int n) {
  final a = (i + 0.5) * 2 * math.pi / n;
  final r = size / 2 - 3;
  return box.center + Offset(math.sin(a) * r, -math.cos(a) * r);
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('ShareDonut', () {
    Widget donut() => _host(
      const SizedBox(
        width: 360,
        child: ShareDonut(
          slices: [_lbtc, _gold],
          totalLabel: 'Valued',
          totalValue: '€500.00',
          footnote: '1 asset without a price',
          legendBeside: false,
        ),
      ),
    );

    testWidgets('states the whole with nothing selected', (t) async {
      await t.pumpWidget(donut());
      await t.pumpAndSettle();
      expect(find.text('Valued'), findsOneWidget);
      expect(find.text('€500.00'), findsOneWidget);
      // Shares come from the values handed in, one line per part: the
      // amounts stay out of the legend.
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('0.00500000 LBTC'), findsNothing);
      // What has no price has no slice and no row: one line counts it.
      expect(find.text('1 asset without a price'), findsOneWidget);
    });

    testWidgets('a shared selection is driven from outside the ring, and '
        'the ring can go without its legend', (t) async {
      final selection = ShareSelection();
      addTearDown(selection.dispose);
      await t.pumpWidget(
        _host(
          SizedBox(
            width: 360,
            child: ShareDonut(
              slices: const [_lbtc, _gold],
              totalLabel: 'Valued',
              totalValue: '€500.00',
              showLegend: false,
              selection: selection,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      // No legend: no part is named until one is selected.
      expect(find.text('Gold note'), findsNothing);
      expect(find.text('Valued'), findsOneWidget);

      // A caller's own row pins the part: the middle follows.
      selection.toggle('gold');
      await t.pumpAndSettle();
      expect(find.text('Gold note'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('2 GOLD'), findsOneWidget);

      // The pointer on another part wins over the pin while it is there.
      selection.hover('lbtc');
      await t.pumpAndSettle();
      expect(find.text('Liquid Bitcoin'), findsOneWidget);
      selection.unhover('lbtc');
      await t.pumpAndSettle();
      expect(find.text('Gold note'), findsOneWidget);
    });

    testWidgets('a tapped legend row takes the middle; a second tap clears '
        'it', (t) async {
      await t.pumpWidget(donut());
      await t.pumpAndSettle();

      await t.tap(find.text('Gold note'));
      await t.pumpAndSettle();
      // The middle now names the part, its share and its amount.
      expect(find.text('Valued'), findsNothing);
      expect(find.text('Gold note'), findsNWidgets(2));
      expect(find.text('25%'), findsNWidgets(2));
      expect(find.text('2 GOLD'), findsOneWidget);

      await t.tap(find.text('Gold note').last);
      await t.pumpAndSettle();
      expect(find.text('Valued'), findsOneWidget);
      expect(find.text('2 GOLD'), findsNothing);
    });
  });

  group('unpriced marks', () {
    Widget donut({List<UnpricedShare> unpriced = const [_token]}) => _host(
      SizedBox(
        width: 360,
        child: ShareDonut(
          slices: const [_lbtc, _gold],
          unpriced: unpriced,
          totalLabel: 'Valued',
          totalValue: '€500.00',
          footnote: unpriced.isEmpty ? null : '1 asset without a price',
          legendBeside: false,
          size: 176,
        ),
      ),
    );

    testWidgets('an asset with no price is a dashed mark that claims no '
        'share; pointing at it names it and says why', (t) async {
      await t.pumpWidget(donut());
      await t.pumpAndSettle();
      // The shares are those of the priced parts alone.
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(_ring(t).marks, 1);
      expect(_ring(t).selectedMark, isNull);

      final box = t.getRect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint && '${w.painter.runtimeType}' == '_RingPainter',
        ),
      );
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(_markAt(box, 176, 0, 1));
      await t.pumpAndSettle();
      expect(_ring(t).selectedMark, 0);
      expect(_ring(t).selectedIndex, isNull);
      expect(find.text('Test token'), findsOneWidget);
      expect(find.text('7 TKN'), findsOneWidget);
      expect(find.text('No price'), findsOneWidget);
      // No percentage anywhere for it: only the two priced ones remain.
      expect(find.textContaining('%'), findsNWidgets(2));

      await mouse.moveTo(Offset.zero);
      await t.pumpAndSettle();
      expect(_ring(t).selectedMark, isNull);
      expect(find.text('Valued'), findsOneWidget);
    });

    testWidgets('all priced: no mark and no orbit', (t) async {
      await t.pumpWidget(donut(unpriced: const []));
      await t.pumpAndSettle();
      expect(_ring(t).marks, 0);
      expect(find.text('No price'), findsNothing);
    });
  });

  group('the Liquid page: a row and its part of the ring', () {
    Future<void> open(WidgetTester t) async {
      t.view.physicalSize = const Size(1400, 2400);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      // A desktop with a mouse: rows show their hover (the test host
      // starts in touch mode).
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      SharedPreferences.setMockInitialValues({});
      final router = GoRouter(
        routes: [GoRoute(path: '/', builder: (_, _) => const LiquidScreen())],
      );
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: AppState(),
          child: MaterialApp.router(
            theme: ThemeData(brightness: Brightness.dark),
            routerConfig: router,
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    /// The row's own surface for the asset named [name].
    Color? surface(WidgetTester t, String name) {
      final row = find.ancestor(
        of: find.text(name).last,
        matching: find.byType(AnimatedContainer),
      );
      final box = t.widget<AnimatedContainer>(row.first);
      return (box.decoration as BoxDecoration?)?.color;
    }

    Color lit(WidgetTester t) =>
        AppScheme.of(t.element(find.byType(LiquidScreen))).selected;

    testWidgets('the split moves below the chart in a narrow desktop pane', (
      t,
    ) async {
      await open(t);
      final balance = find.text('Liquid balance');
      final split = find.text('Split');
      final range = find.text('7D');
      expect(t.getTopLeft(split).dx, greaterThan(t.getTopRight(range).dx));
      t.view.physicalSize = const Size(536, 1000);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(t.getTopLeft(range).dy, greaterThan(t.getBottomLeft(balance).dy));
      expect(t.getTopLeft(split).dy, greaterThan(t.getBottomLeft(range).dy));
      await t.tap(range);
      await t.pumpAndSettle();
      t.view.physicalSize = const Size(1400, 1000);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(t.getTopLeft(split).dx, greaterThan(t.getTopRight(range).dx));
    });

    testWidgets('the pointer on a row lights its mark; a tap on a mark lights '
        'its row; an unpriced asset is dashed', (t) async {
      await open(t);
      final ring = _ring(t);
      // The mock holds two assets with no price besides L-BTC (a Tether
      // and this wallet's issued token, with its reissuance token).
      expect(ring.marks, greaterThanOrEqualTo(2));

      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.text('Tether USD (Liquid)').last));
      await t.pumpAndSettle();
      expect(_ring(t).selectedMark, isNotNull);
      expect(find.text('No price'), findsOneWidget);
      expect(surface(t, 'Tether USD (Liquid)'), lit(t));

      await mouse.moveTo(Offset.zero);
      await t.pumpAndSettle();
      expect(_ring(t).selectedMark, isNull);
      expect(surface(t, 'Tether USD (Liquid)'), isNot(lit(t)));

      // The other way: a tap on the ring's first mark pins it; the row of
      // the asset the middle names is lit, and no other.
      final paint = find.byWidgetPredicate(
        (w) => w is CustomPaint && '${w.painter.runtimeType}' == '_RingPainter',
      );
      final box = t.getRect(paint);
      await t.tapAt(_markAt(box, box.width, 0, _ring(t).marks as int));
      await t.pumpAndSettle();
      expect(_ring(t).selectedMark, 0);
      final named = find.descendant(
        of: find.ancestor(of: paint, matching: find.byType(Stack)).first,
        matching: find.byType(Text),
      );
      final label = t.widget<Text>(named.first).data!;
      expect(surface(t, label), lit(t));
      expect(surface(t, 'Liquid Bitcoin'), isNot(lit(t)));
    });

    testWidgets('L-BTC\'s row lights its slice, and under reduced motion '
        'the ring answers at once', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(t);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(find.text('Liquid Bitcoin').last));
      await t.pump();
      expect(_ring(t).selectedIndex, 0);
      expect(_ring(t).selectedMark, isNull);
      expect(find.text('100%'), findsWidgets);
      expect(surface(t, 'Liquid Bitcoin'), lit(t));
    });
  });

  testWidgets('the asset detail opens as a dialog on desktop', (t) async {
    SharedPreferences.setMockInitialValues({});
    final appState = AppState();
    const asset = AssetBalance(
      assetId:
          '7f3b2c41d5e6a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2d3e4f5a6b7c8d9e0f1a2b3',
      ticker: 'TMPL',
      name: 'Templar test note',
      amount: 2500000000000,
      displayAmount: '25,000.00000000 TMPL',
      utxoCount: 2,
    );
    const token = AssetBalance(
      assetId: 'token',
      ticker: 'token',
      name: 'token',
      amount: 100000000,
      displayAmount: '1.00000000 RT',
      utxoCount: 1,
    );
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: appState,
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showAssetDetailDialog(
                    context,
                    asset: asset,
                    reissuanceToken: token,
                    issued: const IssuedAssetEntry(
                      assetId: 'x',
                      name: 'Templar test note',
                      ticker: 'TMPL',
                      tokenId: 'token',
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Templar test note'), findsOneWidget);
    expect(find.text('Asset ID'), findsOneWidget);
    // An issued asset with its token held offers both controls.
    expect(find.text('Reissue'), findsOneWidget);
    expect(find.text('Burn'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);

    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });
  group('Issued assets', () {
    const assetId = 'asset';
    const tokenId = 'token';
    const held = AssetBalance(
      assetId: assetId,
      ticker: 'TMPL',
      name: 'Templar test note',
      amount: 2500000000000,
      displayAmount: '25,000.00000000 TMPL',
      utxoCount: 2,
    );
    const heldToken = AssetBalance(
      assetId: tokenId,
      ticker: 'RT',
      name: 'token',
      amount: 100000000,
      displayAmount: '1.00000000 RT',
      utxoCount: 1,
    );
    const entry = IssuedAssetEntry(
      assetId: assetId,
      name: 'Templar test note',
      ticker: 'TMPL',
      tokenId: tokenId,
      registered: true,
    );

    /// The card on a page of its own, with the three operation routes
    /// behind it so a tap has somewhere to land.
    Future<List<IssuedAssetEntry>> pump(
      WidgetTester t, {
      required List<IssuedAssetEntry> issued,
      required List<AssetBalance> holdings,
      String walletType = 'Software',
    }) async {
      SharedPreferences.setMockInitialValues({});
      t.view.physicalSize = const Size(1200, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final opened = <IssuedAssetEntry>[];
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: SingleChildScrollView(
                child: IssuedAssetsCard(
                  issued: issued,
                  holdings: holdings,
                  onOpen: (e, _, _) => opened.add(e),
                ),
              ),
            ),
          ),
          for (final route in const [
            AppRoutes.issueAsset,
            AppRoutes.reissueAsset,
            AppRoutes.burnAsset,
          ])
            GoRoute(
              path: route,
              builder: (_, _) => Scaffold(body: Text('at $route')),
            ),
        ],
      );
      addTearDown(router.dispose);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>(
          create: (_) =>
              AppState()..setActiveWallet('w1', name: 'W', type: walletType),
          child: MaterialApp.router(
            theme: ThemeData(brightness: Brightness.dark),
            routerConfig: router,
          ),
        ),
      );
      await t.pumpAndSettle();
      return opened;
    }

    testWidgets('the three operations sit over the list, each a way in', (
      t,
    ) async {
      await pump(t, issued: const [entry], holdings: const [held, heldToken]);
      expect(find.text('Issue'), findsOneWidget);
      expect(find.text('Reissue'), findsOneWidget);
      expect(find.text('Burn'), findsOneWidget);
      // Above the first issued asset.
      expect(
        t.getTopLeft(find.text('Burn')).dy,
        lessThan(t.getTopLeft(find.text('Templar test note')).dy),
      );

      await t.tap(find.text('Reissue'));
      await t.pumpAndSettle();
      expect(find.text('at ${AppRoutes.reissueAsset}'), findsOneWidget);
    });

    testWidgets('an asset and its reissuance token are two lines, each with '
        'its own balance', (t) async {
      final opened = await pump(
        t,
        issued: const [entry],
        holdings: const [held, heldToken],
      );
      // The asset: its name and what is held of it.
      expect(find.text('Templar test note'), findsOneWidget);
      expect(find.text('25,000.00000000'), findsOneWidget);
      // Its token, under it: what holding it allows, and how much is held.
      expect(find.text('Reissuance token'), findsOneWidget);
      expect(
        find.text('Held here · lets this wallet mint more TMPL'),
        findsOneWidget,
      );
      expect(find.text('1.00000000'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('Reissuance token')).dy,
        greaterThan(t.getTopLeft(find.text('Templar test note')).dy),
      );
      // Registered: nothing to say about the registry.
      expect(find.text('Register'), findsNothing);

      // The pair is one target: it opens the asset's detail.
      await t.tap(find.text('Reissuance token'));
      expect(opened.single.assetId, assetId);
    });

    testWidgets('the token line says why a reissue is not possible here', (
      t,
    ) async {
      // The token exists but another wallet holds it.
      await pump(t, issued: const [entry], holdings: const [held]);
      expect(
        find.text('Not in this wallet · reissue from the wallet that holds it'),
        findsOneWidget,
      );

      // Issued with no token at all: the supply is fixed.
      await pump(
        t,
        issued: const [
          IssuedAssetEntry(
            assetId: assetId,
            name: 'Templar test note',
            ticker: 'TMPL',
            registered: true,
          ),
        ],
        holdings: const [held],
      );
      expect(
        find.text('None was issued · the supply is fixed'),
        findsOneWidget,
      );
    });

    testWidgets('an asset not yet in the registry says so, with the way to '
        'register it', (t) async {
      await pump(
        t,
        issued: const [
          IssuedAssetEntry(
            assetId: assetId,
            name: 'Templar test note',
            ticker: 'TMPL',
            tokenId: tokenId,
            domain: 'templarwallet.dev',
          ),
        ],
        holdings: const [held, heldToken],
      );
      expect(find.text('Not in the asset registry yet'), findsOneWidget);
      expect(find.text('Register'), findsOneWidget);
    });

    testWidgets('a watch-only wallet is told why the three are off', (t) async {
      await pump(
        t,
        issued: const [],
        holdings: const [],
        walletType: 'Watch-only',
      );
      expect(find.textContaining('Watch-only'), findsOneWidget);
      expect(
        find.text('No assets issued from this wallet yet'),
        findsOneWidget,
      );
      // Off: a tap goes nowhere.
      await t.tap(find.text('Issue'));
      await t.pumpAndSettle();
      expect(find.text('at ${AppRoutes.issueAsset}'), findsNothing);
    });
  });
}
