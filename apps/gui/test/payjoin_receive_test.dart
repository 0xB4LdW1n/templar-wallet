// Receiving with payjoin: the row of its own on the Bitcoin Receive screen.
// The password once when the link is made, then the app answers by itself —
// but never a request it finds after a restart, which waits for the
// password again. After the answer, five minutes for the payer to send it,
// then the payment comes in as a normal one. Software wallets only, the
// row says why elsewhere; the loop belongs to the app, not to the screen.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/shell.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/history/history_screen.dart';
import 'package:templar_wallet/features/receive/payjoin_receiver.dart';
import 'package:templar_wallet/features/receive/receive_screen.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/services/price_service.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';
import 'package:templar_wallet/shared/widgets/live_edge.dart';
import 'package:templar_wallet/shared/widgets/payjoin_mark.dart';
import 'package:templar_wallet/shared/widgets/mobile_tab_bar.dart';

late MockWalletBridge _bridge;
late AppState _app;

AppState _appFor(String type, {String id = 'wallet-1'}) =>
    AppState()..setActiveWallet(id, name: 'Test', type: type);

/// Pump [ms] of fake time in small steps (the loop and the mock run timers,
/// so nothing ever settles while a session is open).
Future<void> _wait(WidgetTester t, int ms) async {
  await t.pump();
  for (var left = ms; left > 0; left -= 100) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pumpReceive(WidgetTester t) async {
  t.view.physicalSize = const Size(1280, 2000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: _app,
      child: MaterialApp(home: ReceiveScreen(bridge: _bridge)),
    ),
  );
  // The address, the previous ones, then the sessions.
  await _wait(t, 1000);
}

/// Stop every loop and let the calls already in flight land, so no timer
/// outlives the test.
Future<void> _windDown(WidgetTester t) async {
  PayjoinReceiver.debugReset();
  await t.pump(const Duration(seconds: 5));
}

/// The string the QR encodes (the tile keys the code by its payload).
String _qr(WidgetTester t) =>
    // The newest code: while payjoin turns on or off, the old one fades out
    // under it.
    (t.widget<QrImageView>(find.byType(QrImageView).last).key
            as ValueKey<String>)
        .value;

Finder get _switch => find.descendant(
  of: find.ancestor(
    of: find.text('Receive with Payjoin'),
    matching: find.byType(Row),
  ),
  matching: find.byType(Switch),
);

bool _switchOn(WidgetTester t) => t.widget<Switch>(_switch).value;
bool _switchEnabled(WidgetTester t) =>
    t.widget<Switch>(_switch).onChanged != null;

Future<void> _passGate(WidgetTester t, String confirm) async {
  await _wait(t, 300);
  expect(find.text('Confirm with your app password'), findsOneWidget);
  await t.enterText(find.byType(TextField).last, 'app password');
  await t.tap(find.widgetWithText(PrimaryButton, confirm).last);
  await t.pump();
}

int _calls(String method) =>
    _bridge.payjoinCalls.where((c) => c.$1 == method).length;

Map<String, Object?> _lastCall(String method) =>
    _bridge.payjoinCalls.lastWhere((c) => c.$1 == method).$2;

Finder _rich(String text) => find.textContaining(text, findRichText: true);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PriceService.instance.debugSetPrice(0);
    PayjoinReceiver.debugReset();
    _bridge = MockWalletBridge();
    _app = _appFor('Standard');
  });

  group('The model', () {
    test('a session reads the engine keys; its link never prints', () {
      final s = PayjoinReceiveSession.fromJson({
        'id': 'r1',
        'state': 'proposal_sent',
        'address': 'tb1qme',
        'amount_sats': 40000,
        'label': 'Rent',
        'uri': 'bitcoin:tb1qme?amount=0.0004&pj=HTTPS://PAYJO.IN/SECRET',
        'created_at': 1765368000,
        'expires_at': 1765454400,
        'endpoint': 'https://payjo.in',
        'can_contribute': true,
        'original_txid': 'aa',
        'received_sats': null,
        'original': {
          'inputs': <Object>[],
          'outputs': <Object>[],
          'fee_sats': 300,
        },
        'proposal': {
          'inputs': <Object>[],
          'outputs': <Object>[],
          'fee_sats': 450,
          'contributed': {'outpoint': 'cc:0', 'amount_sats': 600000},
          'receive_sats': 39850,
          'fee_contribution_sats': 150,
        },
        'txid': null,
        'last_error': null,
        'reason': null,
        'reason_code': null,
      });
      expect(s.state, PayjoinReceiveState.proposalSent);
      expect(s.state.requestLive, isTrue);
      expect(s.amountSats, 40000);
      expect(s.proposal!.contributed!.amountSats, 600000);
      expect(s.proposal!.feeContributionSats, 150);
      expect(s.original!.feeSats, 300);
      expect('$s', isNot(contains('SECRET')));
      expect('$s', isNot(contains('pj=')));
    });

    test('a request found without the password asks for it', () {
      final s = PayjoinReceiveSession.fromJson({
        'id': 'r1',
        'state': 'request_ready',
        'address': 'tb1qme',
        'uri': 'bitcoin:tb1qme',
        'created_at': 1765368000,
        'endpoint': '',
      });
      expect(
        payjoinReceiveStateWords(s, authorised: false),
        'A payment arrived · confirm to answer',
      );
      expect(
        payjoinReceiveStateWords(s, authorised: true),
        'A payment arrived · answering',
      );
    });
  });

  group('Receive', () {
    testWidgets('while the link is made, the QR fades back and the accent '
        'runs round it; then the link\'s code, the mark in its centre', (
      t,
    ) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await _pumpReceive(t);
      LiveEdgeMode qrEdge() => t
          .widget<LiveEdge>(
            find.ancestor(
              of: find.byType(QrImageView).last,
              matching: find.byType(LiveEdge),
            ),
          )
          .mode;
      expect(qrEdge(), LiveEdgeMode.off);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Making the payjoin link…'), findsOneWidget);
      expect(qrEdge(), LiveEdgeMode.working);
      expect(find.byType(PayjoinMark), findsNothing);
      await _wait(t, 1000);
      expect(qrEdge(), LiveEdgeMode.off);
      expect(_qr(t), contains('pj='));
      expect(find.byType(PayjoinMark), findsOneWidget);
      await _windDown(t);
    });

    testWidgets('on: the password once, then the QR and Copy carry the '
        'payjoin link with the request\'s amount and note', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await _pumpReceive(t);
      final plain = _qr(t);
      expect(plain, startsWith('tb1q'));
      expect(find.text('Hides which coins are yours'), findsOneWidget);
      expect(_switchOn(t), isFalse);

      await t.tap(find.text('Request an amount'));
      await _wait(t, 300);
      await t.enterText(find.byType(TextField).first, '0.0004');
      await t.enterText(find.byType(TextField).last, 'Rent');
      await _wait(t, 100);

      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 600);

      expect(_calls('payjoin_receive_start'), 1);
      expect(_lastCall('payjoin_receive_start'), {
        'wallet_id': 'wallet-1',
        'amount_sats': 40000,
        'label': 'Rent',
      });
      expect(_qr(t), contains('pj='));
      expect(_qr(t), contains('amount=0.0004'));
      expect(find.text('Copy payment link'), findsOneWidget);
      expect(_rich('Waiting for the payer'), findsOneWidget);
      expect(_switchOn(t), isTrue);
      expect(_app.payjoinReceiveUnderWay, isTrue);
      await _windDown(t);
    });

    testWidgets('no password, no link', (t) async {
      await _pumpReceive(t);
      await t.tap(_switch);
      await _wait(t, 300);
      await t.tap(find.widgetWithText(GhostButton, 'Cancel').last);
      await _wait(t, 300);
      expect(_calls('payjoin_receive_start'), 0);
      expect(_switchOn(t), isFalse);
    });

    testWidgets('the payment arrives: the app answers by itself; Receive '
        'goes back to the address, the payment is Activity\'s', (t) async {
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      // Start, one poll, the answer, a sync and the settle.
      await _wait(t, 4500);

      expect(_calls('payjoin_receive_finish'), 1);
      // No dialog on the way: the password was given for this link.
      expect(find.text('Confirm with your app password'), findsNothing);
      expect(
        PayjoinReceiver.instance.sessionsOf('wallet-1').single.state,
        PayjoinReceiveState.completed,
      );
      // Not repeated under the QR: Activity flags it.
      expect(_rich('Received with payjoin'), findsNothing);
      expect(find.text('Your coin added'), findsNothing);
      // The link is spent: the QR is the address again, the switch off.
      expect(_qr(t), isNot(contains('pj=')));
      expect(_switchOn(t), isFalse);
      expect(_app.payjoinReceiveUnderWay, isFalse);
      await _windDown(t);
    });

    testWidgets('an answer that does not get through is sent again', (t) async {
      _bridge.payjoinReceiveFinishFailures = 1;
      _bridge.payjoinReceivePayerFinishes = false;
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 1500);
      expect(_calls('payjoin_receive_finish'), 1);
      expect(
        find.textContaining('The directory did not take the answer'),
        findsOneWidget,
      );
      await _wait(t, 2500);
      expect(_calls('payjoin_receive_finish'), 2);
      expect(_rich('Answered · waiting for the payer'), findsOneWidget);
      await _windDown(t);
    });

    testWidgets('after a restart a request waits for the password, and '
        'is answered only after it', (t) async {
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.requestReady,
      );
      await _pumpReceive(t);
      await _wait(t, 3000);

      expect(_calls('payjoin_receive_finish'), 0);
      expect(_rich('A payment arrived · confirm to answer'), findsOneWidget);
      // A payment is in it: the switch cannot drop it.
      expect(_switchOn(t), isTrue);
      expect(_switchEnabled(t), isFalse);

      await t.tap(find.widgetWithText(SecondaryButton, 'Answer with payjoin'));
      await _passGate(t, 'Answer');
      await _wait(t, 600);
      expect(_calls('payjoin_receive_finish'), 1);
      await _windDown(t);
    });

    testWidgets('a request found after a restart can be received as a '
        'normal payment', (t) async {
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.requestReady,
      );
      await _pumpReceive(t);
      await t.tap(
        find.widgetWithText(GhostButton, 'Receive as a normal payment'),
      );
      await _wait(t, 3000);
      expect(_calls('payjoin_receive_fallback'), 1);
      expect(_calls('payjoin_receive_finish'), 0);
      expect(_rich('Received as a normal payment'), findsNothing);
      final s = PayjoinReceiver.instance.sessionsOf('wallet-1').single;
      expect(s.state, PayjoinReceiveState.paidOriginal);
      expect(
        payjoinReceiveReason(s),
        'You chose to receive it as a normal payment',
      );
      await _windDown(t);
    });

    testWidgets('the payer has not signed again: nothing arrives by itself; '
        'receiving it now is asked first', (t) async {
      _bridge.payjoinReceivePayerFinishes = false;
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 4000);
      expect(
        _rich('Answered · waiting for the payer to send it'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Waiting for the payer to sign again; nothing arrives before they '
          'do. Receive it as a normal payment only if they stopped',
        ),
        findsOneWidget,
      );

      // No clock: an hour later it still waits.
      await t.pump(const Duration(minutes: 60));
      await _wait(t, 5000);
      expect(_calls('payjoin_receive_fallback'), 0);

      // The button asks first; "Keep waiting" does nothing.
      final now = find.widgetWithText(
        SecondaryButton,
        'Receive as a normal payment now',
      );
      await t.tap(now);
      await _wait(t, 400);
      expect(find.text('Receive it as a normal payment?'), findsOneWidget);
      await t.tap(find.widgetWithText(GhostButton, 'Keep waiting'));
      await _wait(t, 1000);
      expect(_calls('payjoin_receive_fallback'), 0);

      await t.tap(now);
      await _wait(t, 400);
      await t.tap(find.widgetWithText(SecondaryButton, 'Receive it now'));
      await _wait(t, 5000);
      expect(_calls('payjoin_receive_fallback'), 1);
      expect(
        PayjoinReceiver.instance.sessionsOf('wallet-1').single.state,
        PayjoinReceiveState.paidOriginal,
      );
      await _windDown(t);
    });

    testWidgets('off while waiting: the link is cancelled', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await _pumpReceive(t);
      final plain = _qr(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 600);
      expect(_qr(t), contains('pj='));

      await t.tap(_switch);
      await _wait(t, 1000);
      expect(_calls('payjoin_receive_forget'), 1);
      expect(_qr(t), plain);
      expect(_switchOn(t), isFalse);
      // A poll that was under way does not bring it back.
      await _wait(t, 2000);
      expect(_qr(t), plain);
      expect(_app.payjoinReceiveUnderWay, isFalse);
      await _windDown(t);
    });

    testWidgets('off in the middle of a poll: asked again until the poll '
        'returns, the link out of the QR at once', (t) async {
      _bridge
        ..payjoinReceivePayerAfterRounds = null
        ..payjoinReceiveRoundDelay = const Duration(seconds: 5);
      await _pumpReceive(t);
      final plain = _qr(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 600);
      expect(_qr(t), contains('pj='));

      // The first poll holds the session for 5 s: PAYJOIN_BUSY.
      await t.tap(_switch);
      await _wait(t, 300);
      expect(_qr(t), plain);
      expect(find.text('Cancelling the payjoin link…'), findsOneWidget);
      expect(_switchEnabled(t), isFalse);
      await _wait(t, 6000);
      expect(_calls('payjoin_receive_forget'), greaterThan(1));
      expect(find.text('Cancelling the payjoin link…'), findsNothing);
      expect(_switchOn(t), isFalse);
      expect(_switchEnabled(t), isTrue);
      expect(PayjoinReceiver.instance.sessionsOf('wallet-1'), isEmpty);
      await _windDown(t);
    });

    testWidgets('off just as the payment came: the link stays, and is '
        'answered', (t) async {
      _bridge.payjoinReceiveRoundDelay = const Duration(seconds: 2);
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 600);
      // The poll under way brings the payment; the forget is refused.
      await t.tap(_switch);
      await _wait(t, 5000);
      expect(_calls('payjoin_receive_finish'), 1);
      expect(find.textContaining('PAYJOIN'), findsNothing);
      await _windDown(t);
    });

    testWidgets('a finish whose checks fail: the payment comes in as a '
        'normal one, by itself', (t) async {
      _bridge
        ..payjoinReceiveFinishRefuses = true
        ..payjoinReceiveFallbackDelay = const Duration(seconds: 2);
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      // Start, a poll, the refused finish, the session read again.
      await _wait(t, 1600);
      expect(_calls('payjoin_receive_finish'), 1);
      expect(_rich('Receiving it as a normal payment…'), findsOneWidget);
      expect(
        find.text('The answer to the payer could not be built or sent'),
        findsOneWidget,
      );
      expect(_app.payjoinReceiveUnderWay, isTrue);

      await _wait(t, 5000);
      expect(_calls('payjoin_receive_fallback'), 1);
      expect(_calls('payjoin_receive_finish'), 1);
      // The first cause stays the reason (Activity's detail says it).
      final s = PayjoinReceiver.instance.sessionsOf('wallet-1').single;
      expect(s.state, PayjoinReceiveState.paidOriginal);
      expect(
        payjoinReceiveReason(s),
        'The answer to the payer could not be built or sent',
      );
      expect(_app.payjoinReceiveUnderWay, isFalse);
      await _windDown(t);
    });

    testWidgets('an earlier run\'s leftover holding a payment is received by '
        'itself at start, though never authorised', (t) async {
      final id = _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.expired,
        withPayment: true,
      );
      await PayjoinReceiver.instance.open(_bridge, _app, 'wallet-1');
      await _wait(t, 100);
      expect(PayjoinReceiver.instance.isAuthorised(id), isFalse);
      await _wait(t, 3000);
      expect(_calls('payjoin_receive_fallback'), 1);
      expect(_calls('payjoin_receive_finish'), 0);
      final s = PayjoinReceiver.instance.sessionsOf('wallet-1').single;
      expect(s.state, PayjoinReceiveState.paidOriginal);

      // Its reason is Activity's; Receive shows the address again.
      expect(
        payjoinReceiveReason(s),
        'The link expired before the answer went out',
      );
      await _pumpReceive(t);
      expect(_rich('Received as a normal payment'), findsNothing);
      expect(_switchOn(t), isFalse);
      await _windDown(t);
    });

    testWidgets('a broadcast that fails says so once and is not tried again', (
      t,
    ) async {
      _bridge.payjoinReceiveFallbackFails =
          'the payment is already spent by another transaction';
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.failed,
        reasonCode: 'proposal_failed',
        withPayment: true,
      );
      await _pumpReceive(t);
      await _wait(t, 1000);
      expect(_calls('payjoin_receive_fallback'), 1);
      expect(
        find.text('The payment is already spent by another transaction'),
        findsOneWidget,
      );
      expect(_app.payjoinReceiveUnderWay, isFalse);
      await _wait(t, 120000);
      expect(_calls('payjoin_receive_fallback'), 1);
      await _windDown(t);
    });

    testWidgets('a payment the payer\'s checks rejected is not broadcast', (
      t,
    ) async {
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.failed,
        reasonCode: 'original_rejected',
        withPayment: true,
      );
      await PayjoinReceiver.instance.open(_bridge, _app, 'wallet-1');
      await _wait(t, 1000);
      expect(_calls('payjoin_receive_fallback'), 0);
      expect(_app.payjoinReceiveUnderWay, isFalse);
      await _windDown(t);
    });

    testWidgets('a poll that does not get through says so and tries again', (
      t,
    ) async {
      _bridge
        ..payjoinReceivePayerAfterRounds = null
        ..payjoinReceivePollMisses = 1;
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 800);
      expect(find.text('No relay answered · trying again'), findsOneWidget);
      await _wait(t, 4000);
      expect(find.textContaining('trying again'), findsNothing);
      await _windDown(t);
    });

    testWidgets('no coin to add: on, with a calm line', (t) async {
      _bridge
        ..payjoinReceivePayerAfterRounds = null
        ..payjoinReceiveCanContribute = false;
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 600);
      expect(_switchOn(t), isTrue);
      expect(
        find.text(
          'No coin of yours can be added right now: the payment will '
          'arrive as a normal one',
        ),
        findsOneWidget,
      );
      await _windDown(t);
    });

    testWidgets('a hardware wallet: off, disabled, and why', (t) async {
      _app = _appFor('Hardware (73c5da0a)');
      await _pumpReceive(t);
      expect(_switchOn(t), isFalse);
      expect(_switchEnabled(t), isFalse);
      expect(
        find.text(
          'Not with this wallet yet: answering a payjoin needs a key on '
          'this device',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a multisig wallet: off and disabled', (t) async {
      _app = _appFor('Multisig 2-of-3', id: 'wallet-2');
      await _pumpReceive(t);
      expect(_switchEnabled(t), isFalse);
    });

    testWidgets('the engine refuses the wallet: the tag says why', (t) async {
      _bridge.payjoinReceiveUnsupported = true;
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 600);
      expect(
        find.text(
          'Not with this wallet yet: answering a payjoin needs a key on '
          'this device',
        ),
        findsOneWidget,
      );
      expect(_switchOn(t), isFalse);
    });

    testWidgets('Liquid Receive has no payjoin row', (t) async {
      _app = AppState()
        ..setActiveWallet(
          'wallet-1',
          name: 'Test',
          type: 'Standard',
          bitcoin: false,
          liquid: true,
        );
      await _pumpReceive(t);
      expect(find.text('Receive with Payjoin'), findsNothing);
    });
  });

  group('The loop', () {
    testWidgets('outlives the screen, and stops when the wallet is locked', (
      t,
    ) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 600);

      // Away from Receive: the polls go on.
      await t.pumpWidget(const SizedBox());
      final before = _calls('payjoin_receive_step');
      await _wait(t, 3000);
      expect(_calls('payjoin_receive_step'), greaterThan(before));

      _app.setActiveWallet(null);
      await _wait(t, 1000);
      final atLock = _calls('payjoin_receive_step');
      await _wait(t, 5000);
      expect(_calls('payjoin_receive_step'), atLock);
      expect(PayjoinReceiver.instance.sessionsOf('wallet-1'), isEmpty);
      await _windDown(t);
    });

    testWidgets('a session opened again after a lock is not answered by '
        'itself', (t) async {
      await _pumpReceive(t);
      _bridge.payjoinReceivePayerAfterRounds = null;
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 600);
      _app.setActiveWallet(null);
      await _wait(t, 1000);

      // The payer pays while the wallet is locked; it opens again.
      _bridge.payjoinReceivePayerAfterRounds = 0;
      _app.setActiveWallet('wallet-1', name: 'Test', type: 'Standard');
      await PayjoinReceiver.instance.open(_bridge, _app, 'wallet-1');
      await _wait(t, 3000);
      final s = PayjoinReceiver.instance.openOf('wallet-1').single;
      expect(s.state, PayjoinReceiveState.requestReady);
      expect(PayjoinReceiver.instance.isAuthorised(s.id), isFalse);
      expect(_calls('payjoin_receive_finish'), 0);
      await _windDown(t);
    });

    testWidgets('failed polls back off and say so, then recover', (t) async {
      _bridge
        ..payjoinReceivePayerAfterRounds = null
        ..payjoinReceiveFailingSteps = 2;
      await _pumpReceive(t);
      await t.tap(_switch);
      await _passGate(t, 'Turn on');
      await _wait(t, 800);
      expect(
        find.text('The directory did not answer in time · trying again'),
        findsOneWidget,
      );
      final afterFirst = _calls('payjoin_receive_step');
      // 2 s after the first failure, 4 s after the second.
      await _wait(t, 1500);
      expect(_calls('payjoin_receive_step'), afterFirst);
      await _wait(t, 6000);
      expect(find.textContaining('trying again'), findsNothing);
      expect(_rich('Waiting for the payer'), findsOneWidget);
      await _windDown(t);
    });

    test('backoff grows to a minute and stays there', () {
      expect(PayjoinReceiver.backoff(1), const Duration(seconds: 2));
      expect(PayjoinReceiver.backoff(3), const Duration(seconds: 8));
      expect(PayjoinReceiver.backoff(9), const Duration(seconds: 60));
    });
  });

  group('The mock engine', () {
    test('the coin added is reserved while the answer is live, and the '
        'payment received is marked payjoin', () async {
      final bridge = MockWalletBridge()
        ..payjoinReceiveRoundDelay = Duration.zero;
      final s = await bridge.payjoinReceiveStart(walletId: 'wallet-1');
      await bridge.payjoinReceiveStep('wallet-1', s.id);
      final ready = await bridge.payjoinReceiveFinish('wallet-1', s.id);
      final coin = ready.proposal!.contributed!.outpoint;
      final utxos = await bridge.listUtxos('wallet-1', 'BTC');
      expect(utxos.firstWhere((u) => u.outpoint == coin).reserved, isTrue);

      await bridge.syncWallet('wallet-1');
      final done = await bridge.payjoinReceiveStep('wallet-1', s.id);
      expect(done.state, PayjoinReceiveState.completed);
      final txs = await bridge.listActivity('wallet-1');
      expect(txs.firstWhere((x) => x.txid == done.txid).payjoin, isTrue);
      final after = await bridge.listUtxos('wallet-1', 'BTC');
      expect(
        after.where((u) => u.outpoint == coin).every((u) => !u.reserved),
        isTrue,
      );
    }, timeout: const Timeout(Duration(seconds: 10)));

    test('forget is refused while a payment is in the session', () async {
      final bridge = MockWalletBridge();
      final id = bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.requestReady,
      );
      await expectLater(
        bridge.payjoinReceiveForget('wallet-1', id),
        throwsA(
          predicate((Object e) => PayjoinErrors.hasTag(e, 'PAYJOIN_STATE')),
        ),
      );
    });
  });

  group('Activity', () {
    Future<void> pumpActivity(WidgetTester t) async {
      t.view.physicalSize = const Size(1280, 3000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final router = GoRouter(
        initialLocation: '/history',
        routes: [
          GoRoute(
            path: '/history',
            builder: (_, _) => HistoryScreen(bridge: _bridge),
          ),
          GoRoute(
            path: '/receive',
            builder: (_, _) => const Text('Receive page'),
          ),
        ],
      );
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: _app,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await _wait(t, 2000);
    }

    testWidgets('a link waiting for the payer leads Pending, says so, and '
        'Continue opens Receive', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.waiting,
      );
      await pumpActivity(t);
      expect(find.text('Payjoin receive'), findsOneWidget);
      expect(_rich('Waiting for the payer'), findsOneWidget);
      expect(_app.payjoinReceiveUnderWay, isTrue);

      await t.tap(find.widgetWithText(SecondaryButton, 'Continue'));
      await _wait(t, 300);
      expect(find.text('Receive page'), findsOneWidget);
      await _windDown(t);
    });

    testWidgets('a payjoin received: a row of its own, "Payjoin" in its '
        'detail with your coin and the fee share', (t) async {
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.completed,
      );
      await pumpActivity(t);
      expect(find.text('Payjoin receive'), findsNothing);
      // Flagged with the Payjoin mark (a placeholder in the text).
      expect(_rich(' · \uFFFCPayjoin'), findsWidgets);

      await t.tap(_rich(' · \uFFFCPayjoin').first);
      await _wait(t, 500);
      expect(find.text('Your coin added'), findsOneWidget);
      expect(find.text('Fee share'), findsOneWidget);
      expect(
        find.text('As the payer signed it first · never broadcast'),
        findsOneWidget,
      );
      await _windDown(t);
    });

    testWidgets('an ended session whose payment is coming in the normal way '
        'is an open row until it settles', (t) async {
      _bridge.payjoinReceiveFallbackDelay = const Duration(seconds: 4);
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.failed,
        reasonCode: 'proposal_failed',
        withPayment: true,
      );
      await pumpActivity(t);
      expect(find.text('Payjoin receive'), findsOneWidget);
      expect(_rich('Receiving it as a normal payment'), findsOneWidget);
      expect(_app.payjoinReceiveUnderWay, isTrue);

      await _wait(t, 5000);
      expect(find.text('Payjoin receive'), findsNothing);
      expect(_app.payjoinReceiveUnderWay, isFalse);
      await _windDown(t);
    });

    testWidgets('received as a normal payment: the detail says so and why', (
      t,
    ) async {
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.paidOriginal,
        reasonCode: 'original_seen',
      );
      await pumpActivity(t);
      await t.tap(find.textContaining('Received').first);
      await _wait(t, 500);
      expect(find.text('Received without payjoin'), findsOneWidget);
      expect(
        find.text('The payer sent the payment as they signed it'),
        findsOneWidget,
      );
      await _windDown(t);
    });
  });

  group('The waiting dot', () {
    testWidgets('beside Receive in the sidebar', (t) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await _app.setAutoSync(false);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: _app,
          child: const MaterialApp(
            home: AppShell(currentPath: '/dashboard', child: SizedBox()),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(find.bySemanticsLabel('Receive'), findsOneWidget);

      _app.setPayjoinReceivesUnderWay('wallet-1', ['pjr-1']);
      await t.pump();
      expect(
        find.bySemanticsLabel('Receive · A payjoin receive is under way'),
        findsOneWidget,
      );
      _app.setPayjoinReceivesUnderWay('wallet-1', const []);
      await t.pump();
      expect(find.bySemanticsLabel('Receive'), findsOneWidget);
      await _windDown(t);
    });

    testWidgets('on a phone, on the Dashboard tab', (t) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: MobileTabBar(
              items: mobileNavItems(
                liquid: false,
                payjoinReceiveUnderWay: true,
              ),
              currentRoute: '/history',
              onSelect: (_) {},
            ),
          ),
        ),
      );
      expect(
        find.bySemanticsLabel('Dashboard · A payjoin receive is under way'),
        findsOneWidget,
      );
    });
  });

  test('software wallets only, for now', () {
    bool soft(String type) => _appFor(type).isActiveWalletSoftware;
    expect(soft('Standard'), isTrue);
    expect(soft('Software'), isTrue);
    expect(soft('Singlesig'), isTrue);
    expect(soft('Hardware (73c5da0a)'), isFalse);
    expect(soft('Air-gap (Jade)'), isFalse);
    expect(soft('Multisig 2-of-3'), isFalse);
    expect(soft('Watch-only'), isFalse);
  });
}
