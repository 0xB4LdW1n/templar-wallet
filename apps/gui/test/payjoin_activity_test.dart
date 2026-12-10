// A payjoin under way, outside its dialog: a row leading Activity's
// "Pending" with the session's state in plain words and Continue (to the
// payjoin where it stands), and the waiting dot beside Send in the sidebar
// — on a phone, on the Dashboard tab that holds Send. Both go once the
// session settles, and the row never doubles a transaction in the list.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/shared/widgets/payjoin_mark.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/shell.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/history/history_screen.dart';
import 'package:templar_wallet/features/history/models/transaction.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/features/send/payjoin_settle.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';
import 'package:templar_wallet/shared/widgets/mobile_tab_bar.dart';

/// The receiver broadcast the payment as signed while the session is still
/// open: the wallet's history has it.
class _SeenBridge extends MockWalletBridge {
  String? originalTxid;

  @override
  Future<List<Transaction>> listActivity(
    String walletId, {
    String? chain,
    String? asset,
  }) async {
    final txs = await super.listActivity(walletId, chain: chain, asset: asset);
    final id = originalTxid;
    if (id == null) return txs;
    return [
      Transaction(
        txid: id,
        direction: TxDirection.outgoing,
        chain: TxChain.bitcoin,
        amount: '-0.00040450 BTC',
        ticker: 'BTC',
        timestamp: DateTime(2026, 12, 10, 12),
        confirmations: 0,
      ),
      ...txs,
    ];
  }
}

class _FailedBtcSync extends MockWalletBridge {
  @override
  Future<Map<String, String>> syncWallet(String walletId) async {
    await Future.delayed(const Duration(seconds: 2));
    return {'btc': 'error: unreachable', 'liquid': 'ok'};
  }
}

late AppState _app;

Future<void> _pumpActivity(WidgetTester t, MockWalletBridge bridge) async {
  t.view.physicalSize = const Size(1280, 3000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final router = GoRouter(
    initialLocation: '/history',
    routes: [
      GoRoute(
        path: '/history',
        builder: (_, _) => HistoryScreen(bridge: bridge),
      ),
      GoRoute(
        path: '/send',
        builder: (_, s) =>
            Text('Send page · ${s.uri.queryParameters['payjoin']}'),
      ),
    ],
  );
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: _app,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Finder get _payjoinRow => find.textContaining('Payjoin to ');

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _app = AppState()
      ..setActiveWallet('wallet-1', name: 'Test', type: 'Standard');
  });

  group('Activity', () {
    testWidgets('a session waiting for the second signature leads Pending, '
        'says so, and Continue opens it', (t) async {
      final bridge = MockWalletBridge();
      final id = bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.proposalReady,
      );
      await _pumpActivity(t, bridge);

      expect(_payjoinRow, findsOneWidget);
      expect(find.text('Payjoin to tb1qpayj…0000'), findsOneWidget);
      expect(
        find.textContaining(
          'Waiting for your second signature',
          findRichText: true,
        ),
        findsOneWidget,
      );
      // First under "Pending": above every other pending row.
      final pendingRows = find.textContaining('Pending', findRichText: true);
      final top = t.getTopLeft(_payjoinRow).dy;
      expect(top, greaterThan(t.getTopLeft(find.text('Pending').first).dy));
      for (final e in pendingRows.evaluate().skip(1)) {
        expect(top, lessThan(t.getTopLeft(find.byWidget(e.widget)).dy));
      }
      expect(_app.payjoinUnderWay, isTrue);

      await t.tap(find.widgetWithText(SecondaryButton, 'Continue'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Send page · $id'), findsOneWidget);
    });

    testWidgets('a link that expired before the hand-over: "Not sent yet"', (
      t,
    ) async {
      final bridge = MockWalletBridge();
      bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.expired,
        originalExposed: false,
      );
      await _pumpActivity(t, bridge);
      expect(
        find.textContaining(
          'Not sent yet · the link expired',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('its coins spent by another transaction: "Not sent", the '
        'one ending after the hand-over where that is the truth', (t) async {
      final bridge = MockWalletBridge();
      bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.failed,
        reasonCode: kPayjoinSpentElsewhere,
      );
      await _pumpActivity(t, bridge);
      expect(
        find.textContaining(
          'Not sent · its coins were spent by another transaction',
          findRichText: true,
        ),
        findsOneWidget,
      );
    });

    testWidgets('the payment as signed, broadcast by the receiver, folds '
        'into the row: listed once', (t) async {
      final bridge = _SeenBridge();
      bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
      );
      final original = (await t.runAsync(
        () => bridge.payjoinList('wallet-1'),
      ))!.single.originalTxid;
      bridge.originalTxid = original;
      await _pumpActivity(t, bridge);
      expect(_payjoinRow, findsOneWidget);
      expect(
        find.textContaining(original.substring(0, 6), findRichText: true),
        findsNothing,
      );
    });

    testWidgets('settled: no payjoin row, the transaction is a row of its '
        'own, and the dot is gone', (t) async {
      final bridge = MockWalletBridge();
      bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.completed,
      );
      _app.setPayjoinsUnderWay('wallet-1', ['stale']);
      await _pumpActivity(t, bridge);
      expect(_payjoinRow, findsNothing);
      expect(
        // The Payjoin mark is a placeholder in the line's text.
        find.textContaining('Pending · \uFFFCPayjoin', findRichText: true),
        findsOneWidget,
      );
      expect(find.byType(PayjoinMark), findsOneWidget);
      expect(_app.payjoinUnderWay, isFalse);
    });
  });

  group('Kept', () {
    testWidgets('a payment the user stopped and kept says it waits for the '
        'user\'s decision, and keeps Continue', (t) async {
      final bridge = MockWalletBridge();
      bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
        cancelPending: true,
      );
      await _pumpActivity(t, bridge);
      expect(_payjoinRow, findsOneWidget);
      expect(
        find.textContaining(
          'Not sent yet · you stopped it, it waits for your decision',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(SecondaryButton, 'Continue'), findsOneWidget);
    });
  });

  group('Cancelled', () {
    testWidgets('no open row; the cancellation is a row of its own, said '
        'so, and its detail names the payment it voided', (t) async {
      final bridge = MockWalletBridge();
      bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.cancelled,
      );
      _app.setPayjoinsUnderWay('wallet-1', ['stale']);
      await _pumpActivity(t, bridge);
      expect(_payjoinRow, findsNothing);
      expect(_app.payjoinUnderWay, isFalse);
      final row = find.textContaining(
        'Pending · Payjoin cancelled',
        findRichText: true,
      );
      expect(row, findsOneWidget);
      await t.tap(row);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Payjoin payment cancelled'), findsOneWidget);
      expect(find.text('The payment as you signed it'), findsOneWidget);
    });
  });

  group('After a sync', () {
    Future<void> sync(WidgetTester t, MockWalletBridge bridge) async {
      final done = syncActiveWallet(_app, bridge);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await done;
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    int steps(MockWalletBridge bridge, String id) => bridge.payjoinCalls
        .where((c) => c.$1 == 'payjoin_step' && c.$2['id'] == id)
        .length;

    testWidgets('the receiver broadcast the payment as signed: the session '
        'settles, its Pending row and the dot go, an ordinary row says how '
        'it went out', (t) async {
      final bridge = MockWalletBridge();
      final id = bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.proposalReady,
      );
      await _pumpActivity(t, bridge);
      expect(_payjoinRow, findsOneWidget);
      expect(_app.payjoinUnderWay, isTrue);

      bridge.payjoinOriginalSeen = true;
      await sync(t, bridge);
      expect(steps(bridge, id), 1);
      expect(_payjoinRow, findsNothing);
      expect(_app.payjoinUnderWay, isFalse);

      final txid = (await t.runAsync(
        () => bridge.payjoinList('wallet-1'),
      ))!.single.txid!;
      final row = find.textContaining(
        '${txid.substring(0, 6)}…${txid.substring(txid.length - 6)}',
        findRichText: true,
      );
      expect(row, findsOneWidget);
      await t.tap(row);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Sent without payjoin'), findsOneWidget);
      expect(
        find.text('The receiver sent the payment as you signed it'),
        findsOneWidget,
      );
    });

    testWidgets('a session waiting for the receiver is never stepped from '
        'here: that would start a round outside the dialog', (t) async {
      final bridge = MockWalletBridge();
      final id = bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
      );
      await _pumpActivity(t, bridge);
      bridge.payjoinOriginalSeen = true;
      await sync(t, bridge);
      expect(steps(bridge, id), 0);
      expect(_payjoinRow, findsOneWidget);
      expect(_app.payjoinUnderWay, isTrue);
    });

    testWidgets('a session its dialog drives is left to the dialog', (t) async {
      final bridge = MockWalletBridge();
      final id = bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.proposalReady,
      );
      PayjoinSettle.drive(id);
      addTearDown(() => PayjoinSettle.release(id));
      await _pumpActivity(t, bridge);
      await sync(t, bridge);
      expect(steps(bridge, id), 0);
      expect(_app.payjoinUnderWay, isTrue);
    });

    testWidgets('a sync whose Bitcoin chain failed steps nothing', (t) async {
      final bridge = _FailedBtcSync();
      final id = bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.proposalReady,
      );
      await _pumpActivity(t, bridge);
      await sync(t, bridge);
      expect(steps(bridge, id), 0);
      expect(_payjoinRow, findsOneWidget);
    });
  });

  group('The waiting dot', () {
    Future<void> pumpShell(WidgetTester t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: _app,
          child: const MaterialApp(
            home: AppShell(currentPath: '/dashboard', child: SizedBox()),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('beside Send in the sidebar while a payjoin is under way', (
      t,
    ) async {
      await _app.setAutoSync(false);
      await pumpShell(t);
      expect(find.bySemanticsLabel('Send'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Send · A payjoin is under way'),
        findsNothing,
      );

      _app.setPayjoinsUnderWay('wallet-1', ['pj-1']);
      await t.pump();
      expect(
        find.bySemanticsLabel('Send · A payjoin is under way'),
        findsOneWidget,
      );

      _app.setPayjoinsUnderWay('wallet-1', const []);
      await t.pump();
      expect(find.bySemanticsLabel('Send'), findsOneWidget);
      // Another wallet's sessions never light this one.
      _app.setPayjoinsUnderWay('wallet-2', ['pj-9']);
      await t.pump();
      expect(_app.payjoinUnderWay, isFalse);
    });

    testWidgets('on a phone, on the Dashboard tab that holds Send', (t) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: MobileTabBar(
              items: mobileNavItems(liquid: false, payjoinUnderWay: true),
              currentRoute: '/history',
              onSelect: (_) {},
            ),
          ),
        ),
      );
      expect(
        find.bySemanticsLabel('Dashboard · A payjoin is under way'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Activity'), findsOneWidget);
    });
  });
}
