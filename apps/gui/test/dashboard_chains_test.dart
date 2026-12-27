// The Dashboard's one card for the chains: the ring that splits the balance
// between Bitcoin and Liquid and the ledger they share — the selection the
// two answer together, and the four facts the card keeps alive (a payment on
// its way, what changed since the last visit, funds landing while the page
// is open, a chain that holds nothing yet).

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/routes.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/dashboard/dashboard_screen.dart';
import 'package:templar_wallet/features/dashboard/models/balance_history.dart';
import 'package:templar_wallet/features/dashboard/models/dashboard_data.dart';
import 'package:templar_wallet/features/wallet_info/models/wallet_info.dart';
import 'package:templar_wallet/services/balance_visit_store.dart';
import 'package:templar_wallet/services/price_service.dart';
import 'package:templar_wallet/shared/widgets/share_donut.dart';
import 'package:templar_wallet/theme/app_layout.dart';

const _wallet = 'w1';
const _lbtcId =
    '144c654344aa716d6f3abcc1ca90e5641e4e2a7f633bc09fe3baf64585819a49';

AssetBalance _btc(int sats, {int coins = 3}) => AssetBalance(
  assetId: 'BTC',
  ticker: 'BTC',
  name: 'Bitcoin',
  amount: sats,
  displayAmount: '${(sats / 1e8).toStringAsFixed(8)} BTC',
  status: 'synced',
  utxoCount: coins,
  isNative: true,
);

AssetBalance _lbtc(int sats, {int coins = 2}) => AssetBalance(
  assetId: _lbtcId,
  ticker: 'LBTC',
  name: 'Liquid Bitcoin',
  amount: sats,
  displayAmount: '${(sats / 1e8).toStringAsFixed(8)} LBTC',
  status: 'synced',
  utxoCount: coins,
  isNative: false,
);

const _token = AssetBalance(
  assetId: 'aa11bb22cc33dd44ee55ff6677889900aa11bb22cc33dd44ee55ff6677889900',
  ticker: 'TEST',
  name: 'Testnet Asset',
  amount: 14000,
  displayAmount: '0.00014000',
  status: 'synced',
  utxoCount: 1,
  isNative: false,
);

RecentActivityItem _tx(
  String txid,
  String chain, {
  int confirmations = 6,
  int hoursAgo = 1,
  String? note,
}) => RecentActivityItem(
  txid: txid * 8,
  direction: 'incoming',
  chain: chain,
  amount: chain == 'liquid' ? '+0.00100000 LBTC' : '+0.00100000 BTC',
  ticker: chain == 'liquid' ? 'LBTC' : 'BTC',
  timestamp: DateTime.now().subtract(Duration(hours: hoursAgo)),
  confirmations: confirmations,
  note: note,
);

DashboardData _data({
  AssetBalance? btc,
  AssetBalance? lbtc,
  bool token = true,
  List<RecentActivityItem>? activity,
}) => DashboardData(
  walletId: _wallet,
  walletName: 'Vault',
  totalBalanceDisplay: '',
  syncState: 'synced',
  assets: [?btc, ?lbtc, if (token && lbtc != null) _token],
  recentActivity:
      activity ??
      [
        _tx('b1c0ffee', 'bitcoin', note: 'Rent'),
        _tx('11901dab', 'liquid', hoursAgo: 2, note: 'Swap leg'),
      ],
);

/// The mock engine, answering the summary a test is about and nothing that
/// would keep a timer running after it.
class _Bridge extends MockWalletBridge {
  _Bridge(this.data);

  DashboardData data;
  int syncs = 0;
  bool withHistory = false;
  @override
  Future<Map<String, String>> syncWallet(String walletId) async {
    syncs++;
    return {'btc': 'ok', 'liquid': 'ok'};
  }

  @override
  Future<DashboardData> getWalletSummary(String walletId) async => data;

  @override
  Future<BalanceHistory> getBalanceHistory(String walletId) => withHistory
      ? Future.value(
          const BalanceHistory(
            points: [],
            btcSats: 3000000,
            lbtcSats: 1000000,
            hasBitcoin: true,
            hasLiquid: true,
          ),
        )
      : Future.error(StateError('no history in this test'));

  @override
  Future<WalletInfo> getWalletInfo(String walletId) =>
      Future.error(StateError('no wallet info in this test'));
}

Widget _app(_Bridge bridge, AppState state) {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => DashboardScreen(bridge: bridge),
      ),
      GoRoute(
        path: AppRoutes.receive,
        builder: (_, s) => Scaffold(body: Text('receive:${s.uri.query}')),
      ),
    ],
  );
  return ChangeNotifierProvider<AppState>.value(
    value: state,
    child: MaterialApp.router(
      theme: ThemeData(brightness: Brightness.dark),
      routerConfig: router,
    ),
  );
}

void _desktopWindow(WidgetTester t) {
  t.view.physicalSize = const Size(1400, 2000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

Future<AppState> _open(WidgetTester t, _Bridge bridge) async {
  final state = AppState();
  await t.pumpWidget(_app(bridge, state));
  await t.pumpAndSettle();
  return state;
}

Finder _rich(String text) => find.textContaining(text, findRichText: true);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // No price: every figure is the coin's own, the same on every run.
    PriceService.instance.debugSetPrice(0);
  });

  testWidgets('balance and ring select each other', (t) async {
    _desktopWindow(t);
    await _open(
      t,
      _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000)))
        ..withHistory = true,
    );
    await t.tap(find.text('Bitcoin').first);
    await t.pumpAndSettle();
    expect(find.text('Latest on Bitcoin'), findsOneWidget);
    await t.tap(find.text('Liquid').last);
    await t.pumpAndSettle();
    expect(find.text('Liquid balance'), findsOneWidget);
    await t.tap(find.text('All').first);
    await t.pumpAndSettle();
    expect(find.text('Latest'), findsOneWidget);
  });

  testWidgets('Android pull refreshes the active wallet once', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    _desktopWindow(t);
    final bridge = _Bridge(_data(btc: _btc(3000000)));
    final state = await _open(t, bridge);
    state.setActiveWallet(_wallet);
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView).first, const Offset(0, 800));
    await t.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
    expect(bridge.syncs, 1);
  });

  testWidgets('one card: the ring splits the chains, the ledger lists them', (
    t,
  ) async {
    _desktopWindow(t);
    await _open(t, _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000))));

    // The ring and its legend: a share per chain, the token counted apart.
    expect(find.text('Split'), findsOneWidget);
    expect(find.byType(ShareDonut), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('Valued'), findsOneWidget);
    expect(find.text('1 asset without a price'), findsOneWidget);

    // The ledger: each chain with what it holds, Liquid's token under it,
    // then the latest of both chains in one list.
    expect(find.text('0.03000000 BTC'), findsOneWidget);
    expect(find.text('0.01000000 LBTC'), findsOneWidget);
    expect(_rich('3 coins'), findsOneWidget);
    expect(find.text('Testnet Asset'), findsOneWidget);
    expect(find.text('Latest'), findsOneWidget);
    expect(find.text('Rent'), findsOneWidget);
    expect(find.text('Swap leg'), findsOneWidget);
  });

  testWidgets('a tap on a chain pins it: the ring names it and the activity '
      'narrows; a second tap gives both back', (t) async {
    _desktopWindow(t);
    await _open(t, _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000))));

    // The last "Liquid" on the page is the ledger's row (the hero's chain
    // switch and the ring's legend come before it).
    await t.tap(find.text('Liquid').last);
    await t.pumpAndSettle();
    expect(find.text('Latest on Liquid'), findsOneWidget);
    expect(find.text('Swap leg'), findsOneWidget);
    expect(find.text('Rent'), findsNothing);
    // The middle of the ring is the chain now, not the whole.
    expect(find.text('Valued'), findsNothing);
    expect(find.text('25%'), findsNWidgets(2));

    await t.tap(find.text('Liquid').last);
    await t.pumpAndSettle();
    expect(find.text('Latest'), findsOneWidget);
    expect(find.text('Rent'), findsOneWidget);
    expect(find.text('Valued'), findsOneWidget);
  });

  testWidgets('the pointer on a chain previews it: the ring names it, '
      'nothing is narrowed', (t) async {
    _desktopWindow(t);
    // Under `flutter test` the platform is a phone's, where no row shows a
    // hover; the preview is a desktop pointer's.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await _open(t, _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000))));

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text('Liquid').last));
    await t.pumpAndSettle();
    // The middle of the ring is Liquid; both chains' activity is still there.
    expect(find.text('Valued'), findsNothing);
    expect(find.text('25%'), findsNWidgets(2));
    expect(find.text('Latest'), findsOneWidget);
    expect(find.text('Rent'), findsOneWidget);

    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(find.text('Valued'), findsOneWidget);

    await mouse.removePointer();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the ring and the ledger share the pin: a legend row narrows '
      'the activity too', (t) async {
    _desktopWindow(t);
    await _open(t, _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000))));

    // "Bitcoin": the hero's switch, then the legend, then the ledger's row.
    await t.tap(find.text('Bitcoin').at(1));
    await t.pumpAndSettle();
    expect(find.text('Latest on Bitcoin'), findsOneWidget);
    expect(find.text('Rent'), findsOneWidget);
    expect(find.text('Swap leg'), findsNothing);
  });

  testWidgets('a payment on its way is named on its chain, and leads the '
      'latest', (t) async {
    _desktopWindow(t);
    await _open(
      t,
      _Bridge(
        _data(
          btc: _btc(3000000),
          lbtc: _lbtc(1000000),
          activity: [
            _tx('b1c0ffee', 'bitcoin', note: 'Rent'),
            // Undated until its block: it must still come first.
            RecentActivityItem(
              txid: '9e9d1a9' * 9,
              direction: 'incoming',
              chain: 'liquid',
              amount: '+0.00100000 LBTC',
              ticker: 'LBTC',
              timestamp: DateTime.fromMillisecondsSinceEpoch(0),
              confirmations: 0,
              note: 'On its way',
            ),
          ],
        ),
      ),
    );

    expect(_rich('1 pending'), findsOneWidget);
    expect(_rich('Incoming · +0.00100000'), findsOneWidget);
    final pending = t.getTopLeft(find.text('On its way'));
    final settled = t.getTopLeft(find.text('Rent'));
    expect(pending.dy, lessThan(settled.dy));
  });

  testWidgets('a balance that changed since the last visit says by how much '
      'once, over the figure, and this visit becomes the next "last"', (
    t,
  ) async {
    _desktopWindow(t);
    SharedPreferences.setMockInitialValues({
      'balance_visit_v1_$_wallet': jsonEncode({
        BalanceVisitStore.key('bitcoin', 'bitcoin-testnet4'): 2900000,
        BalanceVisitStore.key('liquid', 'liquid-testnet'): 1000000,
      }),
    });
    await _open(t, _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000))));

    // Bitcoin grew by 100,000 sats; Liquid did not move. The whole changed
    // by Bitcoin's part alone, so the hero says it and the row does not
    // repeat it.
    expect(_rich('Since you last opened: +0.00100000 BTC'), findsOneWidget);
    expect(_rich('since your last visit'), findsNothing);

    final kept = await BalanceVisitStore.instance.load(_wallet);
    expect(kept[BalanceVisitStore.key('bitcoin', 'bitcoin-testnet4')], 3000000);
  });

  testWidgets('with both chains moved, each row says its part of the whole', (
    t,
  ) async {
    _desktopWindow(t);
    SharedPreferences.setMockInitialValues({
      'balance_visit_v1_$_wallet': jsonEncode({
        BalanceVisitStore.key('bitcoin', 'bitcoin-testnet4'): 2900000,
        BalanceVisitStore.key('liquid', 'liquid-testnet'): 1200000,
      }),
    });
    await _open(t, _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000))));

    // The whole: +100,000 − 200,000 sats.
    expect(_rich('Since you last opened: −0.00100000 BTC'), findsOneWidget);
    expect(_rich('+0.00100000 BTC since your last visit'), findsOneWidget);
    expect(_rich('−0.00200000 LBTC since your last visit'), findsOneWidget);
  });

  testWidgets('a wallet seen for the first time compares with nothing', (
    t,
  ) async {
    _desktopWindow(t);
    await _open(t, _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000))));
    expect(_rich('since your last visit'), findsNothing);
  });

  testWidgets('funds that land while the page is open count up to the new '
      'balance', (t) async {
    _desktopWindow(t);
    SharedPreferences.setMockInitialValues({
      'balance_visit_v1_$_wallet': jsonEncode({
        BalanceVisitStore.key('bitcoin', 'bitcoin-testnet4'): 3000000,
      }),
    });
    final bridge = _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000)));
    final state = await _open(t, bridge);
    // Nothing moved since the last visit: nothing to say yet.
    expect(_rich('since your last visit'), findsNothing);
    expect(find.text('0.03000000 BTC'), findsOneWidget);

    bridge.data = _data(btc: _btc(3500000), lbtc: _lbtc(1000000));
    state.bumpSync();

    // On the way there the figure is neither the old balance nor the new.
    var counting = false;
    for (var i = 0; i < 40 && !counting; i++) {
      await t.pump(const Duration(milliseconds: 16));
      counting =
          find.text('0.03000000 BTC').evaluate().isEmpty &&
          find.text('0.03500000 BTC').evaluate().isEmpty;
    }
    expect(counting, isTrue);

    await t.pumpAndSettle();
    expect(find.text('0.03500000 BTC'), findsOneWidget);
    // The line is against the last visit, which held the first figure. That
    // visit did not see Liquid, so the whole cannot be stated: the row says
    // its part, and the figure says nothing.
    expect(_rich('+0.00500000 BTC since your last visit'), findsOneWidget);
    expect(_rich('Since you last opened'), findsNothing);
  });

  testWidgets('a chain that holds nothing offers Receive, on that chain', (
    t,
  ) async {
    _desktopWindow(t);
    await _open(
      t,
      _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(0, coins: 0))),
    );

    expect(find.text('Nothing on Liquid yet'), findsOneWidget);
    // No row of zeros, and no slice: Bitcoin is the whole ring.
    expect(find.text('0.00000000 LBTC'), findsNothing);
    expect(find.text('100%'), findsOneWidget);

    // The hero's own Receive comes first; the row's is the last.
    await t.tap(find.text('Receive').last);
    await t.pumpAndSettle();
    expect(find.text('receive:chain=liquid'), findsOneWidget);
  });

  testWidgets('one chain has nothing to be split from: no ring', (t) async {
    _desktopWindow(t);
    await _open(t, _Bridge(_data(btc: _btc(3000000))));

    expect(find.byType(ShareDonut), findsNothing);
    expect(find.text('Split'), findsNothing);
    expect(find.text('0.03000000 BTC'), findsOneWidget);
    expect(find.text('Latest'), findsOneWidget);
  });

  testWidgets('a phone keeps its two lists under the ring alone', (t) async {
    AppLayout.debugMobileOverride = true;
    addTearDown(() => AppLayout.debugMobileOverride = null);
    t.view.physicalSize = const Size(390, 1800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({
      'balance_visit_v1_$_wallet': jsonEncode({
        BalanceVisitStore.key('bitcoin', 'bitcoin-testnet4'): 2900000,
      }),
    });
    await _open(t, _Bridge(_data(btc: _btc(3000000), lbtc: _lbtc(1000000))));

    expect(find.byType(ShareDonut), findsOneWidget);
    // No legend of its own: the asset rows right below are it.
    expect(find.text('75%'), findsNothing);
    expect(find.text('Assets'), findsOneWidget);
    expect(find.text('Liquid Bitcoin'), findsOneWidget);
    expect(find.text('Recent activity'), findsOneWidget);
    expect(find.text('Rent'), findsOneWidget);
    // Beside the amount the line has no room: it wraps, it is not cut.
    expect(_rich('+0.00100000 BTC since your last visit'), findsOneWidget);
  });
}
