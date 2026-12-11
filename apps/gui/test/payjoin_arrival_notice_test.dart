// The notice a payment on a payjoin link gets wherever the user is: inside
// the app, once per session, gone by itself after a few seconds, "View" to
// its row in Activity — and its figure under the privacy mask like every
// holding.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/shell.dart';
import 'package:templar_wallet/bridge/bridge_provider.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/receive/payjoin_arrival_notice.dart';
import 'package:templar_wallet/features/receive/payjoin_receiver.dart';
import 'package:templar_wallet/features/receive/receive_screen.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/services/price_service.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';
import 'package:templar_wallet/shared/widgets/payjoin_mark.dart';
import 'package:templar_wallet/shared/widgets/privacy.dart';

/// The shell's engine: the one the app (and so this test) runs on. It
/// keeps the sessions of the tests before (the newest comes first).
final MockWalletBridge _bridge = walletBridge as MockWalletBridge;

Future<void> _wait(WidgetTester t, int ms) async {
  await t.pump();
  for (var left = ms; left > 0; left -= 100) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Finder _rich(String text) => find.textContaining(text, findRichText: true);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PriceService.instance.debugSetPrice(0);
    PayjoinReceiver.debugReset();
    _bridge
      ..payjoinReceivePayerAfterRounds = 1
      ..payjoinReceivePayerFinishes = false;
  });

  /// The app on Receive inside its shell, a link made and its window
  /// hidden while the payer signs again; then the user goes elsewhere.
  Future<(AppState, GoRouter)> hiddenLink(WidgetTester t) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final app = AppState()
      ..setActiveWallet('wallet-1', name: 'Test', type: 'Standard');
    await app.setAutoSync(false);
    await app.setPayjoinReceiveEnabled(true);
    Widget shell(String path, Widget child) =>
        AppShell(currentPath: path, child: child);
    final router = GoRouter(
      initialLocation: '/receive',
      routes: [
        GoRoute(
          path: '/receive',
          builder: (_, _) => shell('/receive', const ReceiveScreen()),
        ),
        GoRoute(
          path: '/settings',
          builder: (_, _) => shell('/settings', const Text('Elsewhere')),
        ),
        GoRoute(
          path: '/history',
          builder: (_, state) => shell(
            '/history',
            Text('Activity ${state.uri.queryParameters['tx']}'),
          ),
        ),
      ],
    );
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await _wait(t, 1200);
    await t.tap(find.widgetWithText(SecondaryButton, 'Use Payjoin'));
    await _wait(t, 300);
    await t.enterText(find.byType(TextField).last, 'app password');
    await t.tap(find.widgetWithText(PrimaryButton, 'Make link').last);
    // Made, paid, answered.
    await _wait(t, 3500);
    expect(
      PayjoinReceiver.instance.sessionsOf('wallet-1').first.state,
      PayjoinReceiveState.proposalSent,
    );
    await t.tap(find.widgetWithText(GhostButton, 'Hide'));
    await _wait(t, 400);
    router.go('/settings');
    await _wait(t, 300);
    expect(find.text('Elsewhere'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    return (app, router);
  }

  /// The payer signs again; the next check finds the payjoin.
  Future<void> payerSigns(WidgetTester t) async {
    _bridge.payjoinReceivePayerFinishes = true;
    await _wait(t, PayjoinReceiver.syncGap.inMilliseconds + 3000);
    expect(
      PayjoinReceiver.instance.sessionsOf('wallet-1').first.state,
      PayjoinReceiveState.completed,
    );
  }

  Future<void> windDown(WidgetTester t) async {
    PayjoinReceiver.debugReset();
    await t.pump(const Duration(seconds: 8));
  }

  testWidgets('a payjoin received with its window hidden is told once, on '
      'whatever page is open; View opens its row in Activity', (t) async {
    final (_, router) = await hiddenLink(t);
    await payerSigns(t);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(_rich('Received with Payjoin'), findsOneWidget);
    final s = PayjoinReceiver.instance.sessionsOf('wallet-1').first;
    expect(
      _rich(
        '+${PriceService.formatUnit(s.proposal!.receiveSats, sat: false).split(' ').first}',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.byType(PayjoinMark),
      ),
      findsOneWidget,
    );

    // Once: more checks bring nothing new.
    await _wait(t, 2000);
    expect(find.byType(SnackBar), findsOneWidget);

    await t.tap(find.text('View'));
    await _wait(t, 600);
    expect(
      router.routerDelegate.currentConfiguration.uri.toString(),
      '/history?tx=${s.txid}',
    );
    expect(find.text('Activity ${s.txid}'), findsOneWidget);
    await windDown(t);
  });

  testWidgets('it goes by itself after a few seconds, and its figure hides '
      'under the privacy mask', (t) async {
    final (app, _) = await hiddenLink(t);
    await app.setBalancesHidden(true);
    await payerSigns(t);
    expect(_rich('Received with Payjoin'), findsOneWidget);
    expect(_rich(kMaskedAmount), findsOneWidget);
    expect(_rich('+0.'), findsNothing);
    await _wait(t, kPayjoinArrivalNoticeFor.inMilliseconds + 1500);
    expect(find.byType(SnackBar), findsNothing);
    await windDown(t);
  });

  testWidgets('a payment received the normal way says so, a dot for the '
      'mark', (t) async {
    final session = PayjoinReceiveSession.fromJson({
      'id': 'r1',
      'state': 'paid_original',
      'address': 'tb1qme',
      'uri': 'bitcoin:tb1qme',
      'created_at': 1765368000,
      'endpoint': '',
      'received_sats': 40000,
      'txid': 'aa',
    });
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: AppState(),
        child: MaterialApp(
          home: Scaffold(
            body: PayjoinArrivalNotice(
              arrival: PayjoinArrival(walletId: 'wallet-1', session: session),
            ),
          ),
        ),
      ),
    );
    expect(_rich('Received as a normal payment · +0.00040000'), findsOneWidget);
    expect(find.byType(PayjoinMark), findsNothing);
  });
}
