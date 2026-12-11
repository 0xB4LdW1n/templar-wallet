// The Dashboard's hero as a moment (design.md, "The balance and its chart"):
// the figure counts to the balance a sync brought, and one quiet line says
// what changed since the last visit.

import 'dart:convert';

import 'package:flutter/material.dart';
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

const _wallet = 'w1';
final _btcKey = BalanceVisitStore.key('bitcoin', 'bitcoin-testnet');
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

/// What the engine answers in these tests: a summary and its whole
/// activity.
class _Bridge extends MockWalletBridge {
  _Bridge(this.data, {this.activity = const []});

  DashboardData data;
  List<Transaction> activity;

  @override
  Future<DashboardData> getWalletSummary(String walletId) async => data;

  @override
  Future<List<Transaction>> listActivity(
    String walletId, {
    String? chain,
    String? asset,
  }) async => activity;

  @override
  Future<BalanceHistory> getBalanceHistory(String walletId) =>
      Future.error(StateError('no history in this test'));

  @override
  Future<WalletInfo> getWalletInfo(String walletId) =>
      Future.error(StateError('no wallet info in this test'));
}

Future<AppState> _open(WidgetTester t, _Bridge bridge) async {
  t.view.physicalSize = const Size(1400, 2000);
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
}
