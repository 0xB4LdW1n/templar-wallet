// The Dashboard's hero as a moment (design.md, "The balance and its chart"):
// the figure counts to the balance a sync brought, one quiet line says what
// changed since the last visit, and the chart can be scrubbed — the figure is
// then the balance at the sample's date.

import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/dashboard/dashboard_screen.dart';
import 'package:templar_wallet/features/dashboard/models/balance_history.dart';
import 'package:templar_wallet/features/dashboard/models/dashboard_data.dart';
import 'package:templar_wallet/features/history/models/transaction.dart';
import 'package:templar_wallet/features/wallet_info/models/wallet_info.dart';
import 'package:templar_wallet/services/balance_visit_store.dart';
import 'package:templar_wallet/services/fee_bump_store.dart';
import 'package:templar_wallet/services/price_service.dart';
import 'package:templar_wallet/shared/widgets/value_chart.dart';
import 'package:templar_wallet/theme/app_layout.dart';
import 'package:templar_wallet/theme/app_spacing.dart' show AppSpacing;

const _wallet = 'w1';
final _btcKey = BalanceVisitStore.key('bitcoin', 'bitcoin-testnet4');
final _lbtcKey = BalanceVisitStore.key('liquid', 'liquid-testnet');

AssetBalance _asset(String ticker, int sats) => AssetBalance(
  assetId: ticker,
  ticker: ticker,
  name: ticker,
  amount: sats,
  displayAmount: '${(sats / 1e8).toStringAsFixed(8)} $ticker',
  utxoCount: 1,
);

DashboardData _data({int btc = 3000000, int lbtc = 1000000}) => DashboardData(
  walletId: _wallet,
  walletName: 'Vault',
  totalBalanceDisplay: '',
  syncState: 'synced',
  assets: [_asset('BTC', btc), _asset('LBTC', lbtc)],
  recentActivity: const [],
);

Transaction _tx(
  String id,
  TxChain chain, {
  TxDirection direction = TxDirection.incoming,
}) => Transaction(
  txid: id * 64,
  direction: direction,
  chain: chain,
  amount: '+0.00100000 BTC',
  ticker: chain == TxChain.liquid ? 'LBTC' : 'BTC',
  timestamp: DateTime(2026, 12, 1),
  confirmations: 3,
);

/// What the engine answers in these tests: a summary, its whole activity,
/// and — when given — a balance history for the chart.
class _Bridge extends MockWalletBridge {
  _Bridge(this.data, {this.activity = const [], this.history});

  DashboardData data;
  List<Transaction> activity;
  BalanceHistory? history;

  @override
  Future<DashboardData> getWalletSummary(String walletId) async => data;

  @override
  Future<List<Transaction>> listActivity(
    String walletId, {
    String? chain,
    String? asset,
  }) async => activity;

  @override
  Future<BalanceHistory> getBalanceHistory(String walletId) async =>
      history ?? (throw StateError('no history in this test'));

  @override
  Future<WalletInfo> getWalletInfo(String walletId) =>
      Future.error(StateError('no wallet info in this test'));
}

Future<AppState> _open(
  WidgetTester t,
  _Bridge bridge, {
  Size size = const Size(1400, 2000),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final state = AppState();
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => DashboardScreen(bridge: bridge),
      ),
    ],
  );
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp.router(
        theme: ThemeData(brightness: Brightness.dark),
        routerConfig: router,
      ),
    ),
  );
  await t.pumpAndSettle();
  return state;
}

/// The last visit as the store keeps it: what each chain held, and — when
/// given — the txids the engine listed on each.
void _lastVisit(Map<String, int> held, [Map<String, List<String>>? txids]) {
  SharedPreferences.setMockInitialValues({
    'balance_visit_v1_$_wallet': jsonEncode(held),
    if (txids != null) 'balance_visit_txids_v1_$_wallet': jsonEncode(txids),
  });
}

Finder _rich(String text) => find.textContaining(text, findRichText: true);

/// The hero's figure: the number alone, its unit in a Text of its own.
Finder _figure(String number) => find.text(number);

/// Every eight-decimal figure on screen without a unit: the hero's number.
List<double> _heroNumbers() => [
  for (final w in find.byType(Text).evaluate().map((e) => e.widget as Text))
    if (w.data case final d? when RegExp(r'^\d\.\d{8}$').hasMatch(d))
      double.parse(d),
];

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // No price: the figure is the coin's own, the same on every run.
    PriceService.instance.debugSetPrice(0);
  });

  group('the figure counts', () {
    testWidgets('to a balance a sync brought: every frame a whole figure on '
        'the way, the last one exact', (t) async {
      final bridge = _Bridge(_data());
      final state = await _open(t, bridge);
      expect(_figure('0.04000000'), findsOneWidget);

      bridge.data = _data(btc: 3500000);
      state.bumpSync();

      final seen = <double>{};
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 16));
        seen.addAll(_heroNumbers());
      }
      final between = seen.where((v) => v > 0.04 && v < 0.045);
      expect(between, isNotEmpty, reason: 'no frame between the two values');

      await t.pumpAndSettle();
      expect(_figure('0.04500000'), findsOneWidget);
      expect(_figure('0.04000000'), findsNothing);
    });

    testWidgets('not on a plain rebuild', (t) async {
      final bridge = _Bridge(_data());
      final state = await _open(t, bridge);

      // The same balances again: nothing moved, nothing counts.
      state.bumpSync();
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(_heroNumbers(), [0.04]);
      }
    });

    testWidgets('not under the privacy eye', (t) async {
      final bridge = _Bridge(_data());
      final state = await _open(t, bridge);
      state.toggleBalancesHidden();
      await t.pumpAndSettle();
      expect(_heroNumbers(), isEmpty);

      bridge.data = _data(btc: 3500000);
      state.bumpSync();
      await t.pump(const Duration(milliseconds: 16));
      await t.pump(const Duration(milliseconds: 16));
      // The eye opens mid-way: the figure is already the engine's own.
      state.toggleBalancesHidden();
      await t.pump();
      expect(_figure('0.04500000'), findsOneWidget);
      expect(_heroNumbers(), [0.045]);
    });

    testWidgets('not under reduced motion', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final bridge = _Bridge(_data());
      final state = await _open(t, bridge);

      bridge.data = _data(btc: 3500000);
      state.bumpSync();
      await t.pump();
      await t.pump();
      expect(_heroNumbers(), [0.045]);
    });
  });

  group('since you last opened', () {
    testWidgets('the difference and the payments the engine lists that it '
        'did not then', (t) async {
      _lastVisit(
        {_btcKey: 2500000, _lbtcKey: 1000000},
        {
          _btcKey: ['a' * 64],
          _lbtcKey: [],
        },
      );
      await t.runAsync(
        () => FeeBumpStore.instance.add(
          FeeBumpRecord(
            walletId: _wallet,
            originalTxid: 'a' * 64,
            replacementTxid: 'e' * 64,
            method: 'cpfp',
            targetFeeRate: 4,
            newFeeSats: 400,
            newFeeRate: 4,
            createdAt: DateTime(2026, 12, 1),
          ),
        ),
      );
      await _open(
        t,
        _Bridge(
          _data(),
          activity: [
            _tx('a', TxChain.bitcoin),
            _tx('b', TxChain.bitcoin),
            // Listed once per asset it moved: one payment.
            _tx('c', TxChain.liquid, direction: TxDirection.outgoing),
            _tx('c', TxChain.liquid, direction: TxDirection.outgoing),
            // To the wallet itself: not a payment.
            _tx('d', TxChain.bitcoin, direction: TxDirection.self),
            // The child that sped up a payment already known.
            _tx('e', TxChain.bitcoin, direction: TxDirection.outgoing),
          ],
        ),
      );

      expect(
        _rich('Since you last opened: +0.00500000 BTC, 2 payments'),
        findsOneWidget,
      );
      // Said once: the rows do not repeat Bitcoin's part.
      expect(_rich('since your last visit'), findsNothing);

      // This visit is the next "last": its txids are kept, chain by chain.
      final kept = await t.runAsync(
        () => BalanceVisitStore.instance.loadTxids(_wallet),
      );
      expect(kept![_lbtcKey], {'c' * 64});
    });

    testWidgets('without payments it says the difference alone', (t) async {
      _lastVisit(
        {_btcKey: 2500000, _lbtcKey: 1000000},
        {
          _btcKey: ['a' * 64],
          _lbtcKey: [],
        },
      );
      await _open(t, _Bridge(_data(), activity: [_tx('a', TxChain.bitcoin)]));
      expect(_rich('Since you last opened: +0.00500000 BTC'), findsOneWidget);
      expect(_rich('payment'), findsNothing);
    });

    testWidgets('no count where the last visit kept no txids', (t) async {
      _lastVisit({_btcKey: 2500000, _lbtcKey: 1000000});
      await _open(t, _Bridge(_data(), activity: [_tx('b', TxChain.bitcoin)]));
      expect(_rich('Since you last opened: +0.00500000 BTC'), findsOneWidget);
      expect(_rich('payment'), findsNothing);
    });

    testWidgets('absent when nothing changed', (t) async {
      _lastVisit(
        {_btcKey: 3000000, _lbtcKey: 1000000},
        {
          _btcKey: ['a' * 64],
          _lbtcKey: [],
        },
      );
      await _open(t, _Bridge(_data(), activity: [_tx('a', TxChain.bitcoin)]));
      expect(_rich('Since you last opened'), findsNothing);
    });

    testWidgets('absent on a first visit', (t) async {
      await _open(t, _Bridge(_data(), activity: [_tx('a', TxChain.bitcoin)]));
      expect(_rich('Since you last opened'), findsNothing);
    });

    testWidgets('absent under the privacy eye', (t) async {
      _lastVisit({_btcKey: 2500000, _lbtcKey: 1000000});
      final state = await _open(t, _Bridge(_data()));
      expect(_rich('Since you last opened'), findsOneWidget);
      state.toggleBalancesHidden();
      await t.pumpAndSettle();
      expect(_rich('Since you last opened'), findsNothing);
    });
  });

  group('scrubbing the chart', () {
    final now = DateTime.now();
    final tenDays = now.subtract(const Duration(days: 10));
    final twoDays = now.subtract(const Duration(days: 2));
    BalanceHistory history() => BalanceHistory(
      points: [
        BalanceHistoryPoint(
          time: now.subtract(const Duration(days: 40)),
          btcSats: 1000000,
          lbtcSats: 0,
        ),
        BalanceHistoryPoint(time: tenDays, btcSats: 2000000, lbtcSats: 1000000),
        BalanceHistoryPoint(time: twoDays, btcSats: 3000000, lbtcSats: 1000000),
      ],
      btcSats: 3000000,
      lbtcSats: 1000000,
      hasBitcoin: true,
      hasLiquid: true,
    );

    testWidgets(
      'resizing keeps the balance, actions and both chart filters visible',
      (t) async {
        PriceService.instance.debugSetPrice(68210, currency: 'EUR');
        _lastVisit({_btcKey: 2500000, _lbtcKey: 1000000});
        // DashboardScreen occupies the space to the right of the sidebar.
        const narrow = Size(800 - AppSpacing.sidebarWidth, 600);
        await _open(t, _Bridge(_data(), history: history()), size: narrow);
        expect(t.takeException(), isNull);
        final send = find.text('Send').first;
        final receive = find.text('Receive').first;
        final chain = find.text('Bitcoin').first;
        final range = find.text('30D');
        final balance = find.text('Total balance');
        expect(
          t.getTopLeft(send).dy,
          greaterThan(t.getBottomLeft(_rich('Since you last opened')).dy),
        );
        expect(t.getTopLeft(range).dy, greaterThan(t.getBottomLeft(chain).dy));
        expect(t.getCenter(send).dy, t.getCenter(receive).dy);
        final chart = t.state(find.byType(ValueChart));
        for (final width in [740.0, 630.0, 754.0, 760.0, 1016.0, 536.0]) {
          t.view.physicalSize = Size(width, 600);
          await t.pumpAndSettle();
          expect(t.takeException(), isNull, reason: 'dashboard width $width');
          expect(t.state(find.byType(ValueChart)), same(chart));
          for (final control in [
            send,
            receive,
            chain,
            range,
            find.text('1Y'),
          ]) {
            expect(control.hitTestable(), findsOneWidget);
          }
          if (width >= 760) {
            expect(
              t.getTopLeft(send).dx,
              greaterThan(t.getTopRight(balance).dx),
            );
          }
        }
        await t.tap(chain);
        await t.pumpAndSettle();
        expect(find.text('Bitcoin balance'), findsOneWidget);
        await t.tap(find.text('7D'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      },
    );

    dynamic painter(WidgetTester t) => t
        .widgetList<CustomPaint>(
          find.descendant(
            of: find.byType(ValueChart),
            matching: find.byType(CustomPaint),
          ),
        )
        .last
        .painter;

    testWidgets('the pointer shows a sample\'s value and date in the '
        'figure\'s place, and leaving gives "now" back', (t) async {
      await _open(t, _Bridge(_data(), history: history()));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      // The left edge of the 30-day window: the balance carried into it.
      final chart = t.getRect(find.byType(ValueChart));
      await mouse.moveTo(Offset(chart.left + 2, chart.center.dy));
      await t.pump();
      expect(_heroNumbers(), [0.01]);
      expect(find.textContaining(RegExp(r'^On \d')), findsOneWidget);
      // The hairline is on the line at once; only its coming fades.
      expect(painter(t).cursor, 0);

      await mouse.moveTo(const Offset(2, 2));
      await t.pumpAndSettle();
      expect(_heroNumbers(), [0.04]);
      expect(find.textContaining(RegExp(r'^On \d')), findsNothing);
      expect(painter(t).cursor, isNull);
    });

    testWidgets('the arrow keys step through the samples, from now back', (
      t,
    ) async {
      await _open(t, _Bridge(_data(), history: history()));
      final inside = find.descendant(
        of: find.byType(ValueChart),
        matching: find.byType(CustomPaint),
      );
      Focus.of(t.element(inside.first)).requestFocus();
      await t.pump();

      // Now → two days ago (the same balance) → ten days ago.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      expect(find.text(scrubStamp(twoDays)), findsOneWidget);
      expect(_heroNumbers(), [0.04]);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      expect(find.text(scrubStamp(tenDays)), findsOneWidget);
      expect(_heroNumbers(), [0.03]);

      // Forward again, then onto "now": the figure is the balance now.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(find.text(scrubStamp(twoDays)), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^On \d')), findsNothing);
      expect(_heroNumbers(), [0.04]);

      // Escape gives "now" back from anywhere.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      expect(_heroNumbers(), [0.03]);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(_heroNumbers(), [0.04]);
    });

    testWidgets('a phone scrubs with press and drag, and lifting the finger '
        'gives "now" back; a vertical drag still scrolls the page', (t) async {
      AppLayout.debugMobileOverride = true;
      addTearDown(() => AppLayout.debugMobileOverride = null);
      t.view.physicalSize = const Size(390, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final state = AppState();
      final bridge = _Bridge(_data(), history: history());
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp.router(
            theme: ThemeData(brightness: Brightness.dark),
            routerConfig: GoRouter(
              routes: [
                GoRoute(
                  path: '/',
                  builder: (_, _) => DashboardScreen(bridge: bridge),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final chart = t.getRect(find.byType(ValueChart));

      final finger = await t.startGesture(
        Offset(chart.left + chart.width * 0.6, chart.center.dy),
      );
      await finger.moveBy(const Offset(-40, 0));
      await finger.moveBy(const Offset(-200, 0));
      await t.pump();
      expect(_heroNumbers().single, lessThan(0.04));
      expect(find.textContaining(RegExp(r'^On \d')), findsOneWidget);
      await finger.up();
      await t.pumpAndSettle();
      expect(_heroNumbers(), [0.04]);

      // Up and down on the chart is the page's scroll, not a scrub.
      final list = find.byType(Scrollable).first;
      final before = t.state<ScrollableState>(list).position.pixels;
      await t.dragFrom(chart.center, const Offset(0, -200));
      await t.pumpAndSettle();
      expect(
        t.state<ScrollableState>(list).position.pixels,
        greaterThan(before),
      );
      expect(_heroNumbers(), [0.04]);
    });

    testWidgets('under reduced motion the hairline comes and goes at once', (
      t,
    ) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _open(t, _Bridge(_data(), history: history()));
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      final chart = t.getRect(find.byType(ValueChart));
      await mouse.moveTo(Offset(chart.left + 2, chart.center.dy));
      await t.pump();
      expect(painter(t).cursorOpacity, 1.0);
      await mouse.moveTo(const Offset(2, 2));
      await t.pump();
      await t.pump();
      expect(painter(t).cursor, isNull);
      expect(_heroNumbers(), [0.04]);
    });
  });
}
