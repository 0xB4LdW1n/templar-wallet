// Receiving with payjoin: "Use Payjoin" on the Bitcoin Receive screen, once
// Payjoin receive is on in Settings › Advanced (or while a session is still
// under way). The password once when the link is made, the link in a window
// of its own — its code with the mark, the whole link, Copy — and the same
// rectangle shows the payment going through once the payer pays. The app
// answers by itself — but never a request it finds after a restart, which
// waits for the password again. Nothing is sent by itself after the answer:
// the payer's second signature is waited for as long as the link lives, and
// receiving it the normal way is asked first. Hidden, the link keeps going
// and the button breathes in the pending orange. Software wallets only; the
// loop belongs to the app, not to the screen.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:templar_wallet/features/receive/payjoin_receive_window.dart';
import 'package:templar_wallet/features/receive/payjoin_receiver.dart';
import 'package:templar_wallet/features/receive/receive_screen.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/services/price_service.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';
import 'package:templar_wallet/shared/widgets/live_edge.dart';
import 'package:templar_wallet/shared/widgets/mobile_tab_bar.dart';
import 'package:templar_wallet/shared/widgets/payjoin_mark.dart';
import 'package:templar_wallet/shared/widgets/phase_steps.dart';
import 'package:templar_wallet/theme/app_layout.dart';
import 'package:templar_wallet/theme/app_scheme.dart';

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

/// What a code encodes (a tile keys its code by the payload).
String _payload(WidgetTester t, Finder qr) =>
    (t.widget<QrImageView>(qr).key as ValueKey<String>).value;

/// Receive's own code: the address, or the request.
String _receiveQr(WidgetTester t) => _payload(
  t,
  find.byWidgetPredicate(
    (w) => w is QrImageView && w.semanticsLabel == 'Receive address QR code',
  ),
);

Finder get _window => find.byType(PayjoinReceiveWindow);
Finder _inWindow(Finder f) => find.descendant(of: _window, matching: f);

/// The link's code, in its window.
Finder get _linkQr => find.descendant(
  of: find.byType(PayjoinQr),
  matching: find.byType(QrImageView),
);

Finder get _use => find.widgetWithText(SecondaryButton, 'Use Payjoin');

bool _useEnabled(WidgetTester t) =>
    t.widget<SecondaryButton>(_use).onPressed != null;

/// The edge round "Use Payjoin".
LiveEdge _useEdge(WidgetTester t) => t.widget<LiveEdge>(
  find.ancestor(of: _use, matching: find.byType(LiveEdge)).first,
);

/// The window's own edge.
LiveEdgeMode _windowEdge(WidgetTester t) => t
    .widget<AppDialog>(
      find.ancestor(
        of: find.text('Receive with Payjoin'),
        matching: find.byType(AppDialog),
      ),
    )
    .edge;

/// The edge round the link's code.
LiveEdgeMode _codeEdge(WidgetTester t) => t
    .widget<LiveEdge>(
      find.descendant(
        of: find.byType(PayjoinQr),
        matching: find.byType(LiveEdge),
      ),
    )
    .mode;

/// The layer the code and its mark come in by: the nearest fade above [of]
/// inside the code's frame.
Opacity _codeLayer(WidgetTester t, Finder of) => t.widget<Opacity>(
  find
      .ancestor(
        of: of,
        matching: find.descendant(
          of: find.byType(PayjoinQr),
          matching: find.byType(Opacity),
        ),
      )
      .first,
);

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

/// "Use Payjoin", the password, and the window with the link made.
Future<void> _makeLink(WidgetTester t) async {
  await t.tap(_use);
  await _passGate(t, 'Make link');
  await _wait(t, 600);
}

Future<void> _tapInWindow(WidgetTester t, String label) async {
  await t.tap(_inWindow(find.text(label)).last);
  await _wait(t, 400);
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PriceService.instance.debugSetPrice(0);
    PayjoinReceiver.debugReset();
    _bridge = MockWalletBridge();
    _app = _appFor('Standard');
  });

  /// Payjoin receive on in Settings › Advanced.
  Future<void> enable() => _app.setPayjoinReceiveEnabled(true);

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

  group('The setting', () {
    testWidgets('off by default: Bitcoin Receive has no payjoin control', (
      t,
    ) async {
      await _app.loadPrefs();
      expect(_app.payjoinReceiveEnabled, isFalse);
      await _pumpReceive(t);
      expect(_use, findsNothing);
      expect(find.text('Hides which coins are yours'), findsNothing);
      expect(_receiveQr(t), startsWith('tb1q'));
    });

    testWidgets('on: "Use Payjoin" under the request, calm', (t) async {
      await enable();
      await _pumpReceive(t);
      expect(_use, findsOneWidget);
      expect(_useEnabled(t), isTrue);
      expect(_useEdge(t).mode, LiveEdgeMode.off);
      expect(find.text('Hides which coins are yours'), findsOneWidget);
      // The mark leads the label.
      expect(
        find.descendant(of: _use, matching: find.byType(PayjoinMark)),
        findsOneWidget,
      );
    });

    testWidgets('off, a session still under way keeps its button until it '
        'ends', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      _bridge.seedPayjoinReceive(
        walletId: 'wallet-1',
        state: PayjoinReceiveState.waiting,
      );
      await _pumpReceive(t);
      expect(_app.payjoinReceiveEnabled, isFalse);
      expect(_use, findsOneWidget);
      expect(_useEdge(t).mode, LiveEdgeMode.breathing);

      // Opened without the password (nothing new is authorised), then
      // cancelled: the button goes with it.
      await t.tap(_use);
      await _wait(t, 400);
      expect(find.text('Confirm with your app password'), findsNothing);
      // A poll may hold the session a moment: the forget waits for it.
      await _tapInWindow(t, 'Cancel link');
      await _wait(t, 3000);
      expect(_window, findsNothing);
      expect(_calls('payjoin_receive_forget'), greaterThanOrEqualTo(1));
      expect(PayjoinReceiver.instance.sessionsOf('wallet-1'), isEmpty);
      expect(_use, findsNothing);
      await _windDown(t);
    });

    testWidgets('Liquid Receive has no payjoin control', (t) async {
      await enable();
      _app = AppState()
        ..setActiveWallet(
          'wallet-1',
          name: 'Test',
          type: 'Standard',
          bitcoin: false,
          liquid: true,
        );
      await _app.setPayjoinReceiveEnabled(true);
      await _pumpReceive(t);
      expect(_use, findsNothing);
    });
  });

  group('Receive', () {
    testWidgets('the password once, then the link in its own window: its '
        'code with the mark, the whole link, Copy; Receive keeps the '
        'request', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await enable();
      await _pumpReceive(t);
      await t.tap(find.text('Request an amount'));
      await _wait(t, 300);
      await t.enterText(find.byType(TextField).first, '0.0004');
      await t.enterText(find.byType(TextField).last, 'Rent');
      await _wait(t, 100);
      final request = _receiveQr(t);

      await _makeLink(t);
      expect(_calls('payjoin_receive_start'), 1);
      expect(_lastCall('payjoin_receive_start'), {
        'wallet_id': 'wallet-1',
        'amount_sats': 40000,
        'label': 'Rent',
      });
      expect(_window, findsOneWidget);
      final link = _payload(t, _linkQr);
      expect(link, contains('pj='));
      expect(link, contains('amount=0.0004'));
      // Level Q: the mark's disc covers what error correction rebuilds.
      expect(
        t.widget<QrImageView>(_linkQr).errorCorrectionLevel,
        QrErrorCorrectLevel.Q,
      );
      expect(_inWindow(find.byType(PayjoinMark)), findsOneWidget);
      // The whole link, as text.
      expect(
        find.byWidgetPredicate(
          (w) => w is SelectableText && w.textSpan?.toPlainText() == link,
        ),
        findsOneWidget,
      );
      expect(_rich('Waiting for the payer'), findsWidgets);
      expect(_windowEdge(t), LiveEdgeMode.working);
      expect(_app.payjoinReceiveUnderWay, isTrue);

      await _tapInWindow(t, 'Copy');
      expect(copied, link);
      expect(_inWindow(find.text('Copied')), findsOneWidget);

      // Behind it, Receive's own code and Copy stay on the request.
      expect(_receiveQr(t), request);
      expect(_receiveQr(t), isNot(contains('pj=')));
      expect(find.text('Copy payment link'), findsOneWidget);
      await _windDown(t);
    });

    testWidgets('while the link is made, the frame holds its loading and '
        'nothing else: no mark, no code, no label, no Copy; then the code '
        'and its mark come in together', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      await t.tap(_use);
      await _passGate(t, 'Make link');
      await t.pump(const Duration(milliseconds: 100));
      expect(_window, findsOneWidget);
      expect(_linkQr, findsNothing);
      // The mark never stands on an empty frame.
      expect(_inWindow(find.byType(PayjoinMark)), findsNothing);
      expect(_inWindow(find.text('Payjoin link')), findsNothing);
      expect(_inWindow(find.text('Copy')), findsNothing);
      // "Cancel link" keeps its place but is not there to press.
      expect(_inWindow(find.text('Cancel link')).hitTestable(), findsNothing);
      expect(_codeEdge(t), LiveEdgeMode.working);
      expect(_rich('Making the payjoin link…'), findsWidgets);
      // What the link is made to ask for is already said.
      expect(_inWindow(find.text('Amount')), findsOneWidget);
      expect(t.widget<SecondaryButton>(_use).isLoading, isTrue);

      // The link: on its first frame the code and the mark are there
      // together, in one layer that has just begun to come in.
      for (var i = 0; i < 40 && _linkQr.evaluate().isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(_linkQr, findsOneWidget);
      expect(_inWindow(find.byType(PayjoinMark)), findsOneWidget);
      final layer = _codeLayer(t, _linkQr);
      expect(_codeLayer(t, _inWindow(find.byType(PayjoinMark))), same(layer));
      expect(layer.opacity, lessThan(1));
      await _wait(t, 1000);
      expect(_codeLayer(t, _linkQr).opacity, 1);
      expect(_codeEdge(t), LiveEdgeMode.off);
      expect(_payload(t, _linkQr), contains('pj='));
      expect(_inWindow(find.text('Payjoin link')), findsOneWidget);
      expect(_inWindow(find.text('Copy')).hitTestable(), findsOneWidget);
      expect(_inWindow(find.text('Cancel link')).hitTestable(), findsOneWidget);
      expect(t.widget<SecondaryButton>(_use).isLoading, isFalse);
      await _windDown(t);
    });

    testWidgets('nothing moves when the link comes: the window is as tall '
        'while it is made as once it is there', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      await t.tap(find.text('Request an amount'));
      await _wait(t, 300);
      await t.enterText(find.byType(TextField).first, '0.0004');
      await t.enterText(find.byType(TextField).last, 'Rent');
      await _wait(t, 100);
      await t.tap(_use);
      await _passGate(t, 'Make link');
      await t.pump(const Duration(milliseconds: 100));
      expect(_linkQr, findsNothing);
      final making = t.getSize(_window);
      await _wait(t, 1000);
      expect(_linkQr, findsOneWidget);
      expect(t.getSize(_window), making);
      await _windDown(t);
    });

    testWidgets('on a phone too: the link and its two buttons come into a '
        'place kept for them', (t) async {
      AppLayout.debugMobileOverride = true;
      addTearDown(() => AppLayout.debugMobileOverride = null);
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      t.view.physicalSize = const Size(411, 2000);
      await _wait(t, 300);
      await t.tap(_use);
      await _passGate(t, 'Make link');
      await t.pump(const Duration(milliseconds: 100));
      expect(_linkQr, findsNothing);
      expect(_inWindow(find.text('Share')), findsNothing);
      final making = t.getSize(_window);
      await _wait(t, 1000);
      expect(_linkQr, findsOneWidget);
      expect(_inWindow(find.text('Share')).hitTestable(), findsOneWidget);
      expect(t.getSize(_window), making);
      await _windDown(t);
    });

    testWidgets('reduced motion: the states without the motion — the code, '
        'its mark and its words are simply there', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      await t.tap(_use);
      await _passGate(t, 'Make link');
      await t.pump(const Duration(milliseconds: 100));
      expect(_linkQr, findsNothing);
      expect(_inWindow(find.byType(PayjoinMark)), findsNothing);
      for (var i = 0; i < 40 && _linkQr.evaluate().isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(_linkQr, findsOneWidget);
      expect(_codeLayer(t, _linkQr).opacity, 1);
      expect(_codeLayer(t, _inWindow(find.byType(PayjoinMark))).opacity, 1);
      expect(_inWindow(find.text('Copy')).hitTestable(), findsOneWidget);
      await _windDown(t);
    });

    testWidgets('the mark is larger, on a white disc a quarter of the code '
        'across, inside what level Q rebuilds', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      final side = t.getSize(_linkQr).width;
      final mark = t.getSize(_inWindow(find.byType(PayjoinMark)));
      expect(mark.width / side, closeTo(PayjoinQr.markShare, 0.01));
      final disc = t.getSize(
        find
            .ancestor(
              of: _inWindow(find.byType(PayjoinMark)),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(disc.width / side, closeTo(PayjoinQr.discShare, 0.01));
      expect(PayjoinQr.discShare, lessThanOrEqualTo(0.25));
      expect(PayjoinQr.errorCorrection, QrErrorCorrectLevel.Q);
      await _windDown(t);
    });

    testWidgets('no password, no link, no window', (t) async {
      await enable();
      await _pumpReceive(t);
      await t.tap(_use);
      await _wait(t, 300);
      await t.tap(find.widgetWithText(GhostButton, 'Cancel').last);
      await _wait(t, 300);
      expect(_calls('payjoin_receive_start'), 0);
      expect(_window, findsNothing);
    });

    testWidgets('hidden, the link keeps going: the button breathes in the '
        'pending orange, says where it stands, and opens the same window '
        'again without the password', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      final link = _payload(t, _linkQr);
      await _tapInWindow(t, 'Hide');
      await _wait(t, 400);
      expect(_window, findsNothing);
      expect(_calls('payjoin_receive_forget'), 0);

      final edge = _useEdge(t);
      expect(edge.mode, LiveEdgeMode.breathing);
      expect(edge.color, AppScheme.of(t.element(_use)).pending);
      expect(_rich('Waiting for the payer'), findsOneWidget);
      // The polls go on behind it.
      final polls = _calls('payjoin_receive_step');
      await _wait(t, 3000);
      expect(_calls('payjoin_receive_step'), greaterThan(polls));

      await t.tap(_use);
      await _wait(t, 400);
      expect(find.text('Confirm with your app password'), findsNothing);
      expect(_payload(t, _linkQr), link);
      expect(_calls('payjoin_receive_start'), 1);
      await _windDown(t);
    });

    testWidgets('Cancel link forgets a link nobody paid; the button is plain '
        'again', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      await _tapInWindow(t, 'Cancel link');
      await _wait(t, 600);
      expect(_calls('payjoin_receive_forget'), 1);
      expect(_window, findsNothing);
      expect(PayjoinReceiver.instance.sessionsOf('wallet-1'), isEmpty);
      expect(_useEdge(t).mode, LiveEdgeMode.off);
      expect(find.text('Hides which coins are yours'), findsOneWidget);
      // A poll that was under way does not bring it back.
      await _wait(t, 2000);
      expect(_app.payjoinReceiveUnderWay, isFalse);
      await _windDown(t);
    });

    testWidgets('Cancel link in the middle of a poll: asked again until the '
        'poll returns', (t) async {
      _bridge
        ..payjoinReceivePayerAfterRounds = null
        ..payjoinReceiveRoundDelay = const Duration(seconds: 5);
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      // The first poll holds the session for 5 s: PAYJOIN_BUSY.
      await _tapInWindow(t, 'Cancel link');
      expect(_rich('Cancelling the payjoin link…'), findsWidgets);
      expect(_useEnabled(t), isFalse);
      await _wait(t, 6000);
      expect(_calls('payjoin_receive_forget'), greaterThan(1));
      expect(_window, findsNothing);
      expect(_rich('Cancelling the payjoin link…'), findsNothing);
      expect(_useEnabled(t), isTrue);
      expect(PayjoinReceiver.instance.sessionsOf('wallet-1'), isEmpty);
      await _windDown(t);
    });

    testWidgets('Cancel link just as the payment came: the link stays, says '
        'why, and is answered', (t) async {
      _bridge
        ..payjoinReceiveRoundDelay = const Duration(seconds: 2)
        ..payjoinReceivePayerFinishes = false;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      // The poll under way brings the payment; the forget is refused.
      await _tapInWindow(t, 'Cancel link');
      await _wait(t, 5000);
      expect(_calls('payjoin_receive_finish'), 1);
      expect(_window, findsOneWidget);
      expect(
        find.text(
          'The payer paid before the link could be cancelled: it stays '
          'open until this payment is received',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('PAYJOIN'), findsNothing);
      await _windDown(t);
    });

    testWidgets('the payment arrives with the window open: the code gives '
        'way to the steps, the app answers by itself, and it closes green', (
      t,
    ) async {
      _bridge.payjoinReceivePayerFinishes = false;
      final told = <PayjoinArrival>[];
      final sub = PayjoinReceiver.instance.arrivals.listen(told.add);
      addTearDown(sub.cancel);
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      expect(_linkQr, findsOneWidget);

      // A poll, the answer: the payer has it and signs again.
      await _wait(t, 3000);
      expect(
        PayjoinReceiver.instance.sessionsOf('wallet-1').single.state,
        PayjoinReceiveState.proposalSent,
      );
      expect(_calls('payjoin_receive_finish'), 1);
      // No dialog on the way: the password was given for this link.
      expect(find.text('Confirm with your app password'), findsNothing);
      expect(_linkQr, findsNothing);
      final steps = t.widget<PhaseSteps>(_inWindow(find.byType(PhaseSteps)));
      expect(steps.steps.map((s) => s.label), [
        'Payer paid',
        'Your coin added',
        'Payer signs again',
        'Received',
      ]);
      expect(steps.steps[1].signature, isTrue);
      expect(steps.steps[2].signature, isTrue);
      expect(steps.current, 2);
      expect(steps.busy, isTrue);
      expect(_inWindow(find.text('Your coin')), findsOneWidget);
      expect(_windowEdge(t), LiveEdgeMode.working);

      // They sign: the next check finds the payjoin.
      _bridge.payjoinReceivePayerFinishes = true;
      await _wait(t, PayjoinReceiver.syncGap.inMilliseconds + 2000);
      expect(
        PayjoinReceiver.instance.sessionsOf('wallet-1').single.state,
        PayjoinReceiveState.completed,
      );
      expect(
        t.widget<PhaseSteps>(_inWindow(find.byType(PhaseSteps))).current,
        4,
      );
      expect(_windowEdge(t), LiveEdgeMode.done);
      expect(_rich('Received with payjoin'), findsOneWidget);
      expect(_inWindow(find.text('Your coin added')), findsWidgets);
      expect(_inWindow(find.text('Fee share')), findsOneWidget);
      // Told here, so no notice besides.
      expect(told, isEmpty);

      await _tapInWindow(t, 'Close');
      expect(_window, findsNothing);
      // Not repeated on Receive: Activity flags it. The button is plain.
      expect(find.text('Hides which coins are yours'), findsOneWidget);
      expect(_useEdge(t).mode, LiveEdgeMode.off);
      expect(_app.payjoinReceiveUnderWay, isFalse);
      await _windDown(t);
    });

    testWidgets('the payer has not signed again: nothing arrives by itself; '
        'receiving it now is asked first', (t) async {
      _bridge.payjoinReceivePayerFinishes = false;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      await _wait(t, 3400);
      expect(
        _rich('Answered · waiting for the payer to send it'),
        findsWidgets,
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
      expect(_windowEdge(t), LiveEdgeMode.done);
      // As the payer signed it: two steps.
      expect(
        t
            .widget<PhaseSteps>(_inWindow(find.byType(PhaseSteps)))
            .steps
            .map((s) => s.label),
        ['Payer paid', 'Received'],
      );
      await _windDown(t);
    });

    testWidgets('an answer that does not get through is sent again', (t) async {
      _bridge
        ..payjoinReceiveFinishFailures = 1
        ..payjoinReceivePayerFinishes = false;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      await _wait(t, 900);
      expect(_calls('payjoin_receive_finish'), 1);
      expect(
        find.textContaining('The directory did not take the answer'),
        findsOneWidget,
      );
      await _wait(t, 2500);
      expect(_calls('payjoin_receive_finish'), 2);
      expect(_rich('Answered · waiting for the payer'), findsWidgets);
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
      // Setting off: the session keeps its button, and says so.
      expect(_rich('A payment arrived · confirm to answer'), findsOneWidget);
      expect(_useEdge(t).mode, LiveEdgeMode.breathing);

      await t.tap(_use);
      await _wait(t, 400);
      expect(find.text('Confirm with your app password'), findsNothing);
      // A decision waits: the window's edge is still.
      expect(_windowEdge(t), LiveEdgeMode.off);
      expect(_inWindow(find.text('Not added yet')), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Answer with payjoin'));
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
      await t.tap(_use);
      await _wait(t, 400);
      await t.tap(
        find.widgetWithText(SecondaryButton, 'Receive as a normal payment'),
      );
      await _wait(t, 3000);
      expect(_calls('payjoin_receive_fallback'), 1);
      expect(_calls('payjoin_receive_finish'), 0);
      final s = PayjoinReceiver.instance.sessionsOf('wallet-1').single;
      expect(s.state, PayjoinReceiveState.paidOriginal);
      expect(
        payjoinReceiveReason(s),
        'You chose to receive it as a normal payment',
      );
      await _windDown(t);
    });

    testWidgets('a finish whose checks fail: the payment comes in as a '
        'normal one, by itself', (t) async {
      _bridge
        ..payjoinReceiveFinishRefuses = true
        ..payjoinReceiveFallbackDelay = const Duration(seconds: 2);
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      // A poll, the refused finish, the session read again.
      await _wait(t, 1000);
      expect(_calls('payjoin_receive_finish'), 1);
      expect(_rich('Receiving it as a normal payment…'), findsWidgets);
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

      // Its reason is Activity's; ended, it keeps no button on Receive.
      expect(
        payjoinReceiveReason(s),
        'The link expired before the answer went out',
      );
      await _pumpReceive(t);
      expect(_use, findsNothing);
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
      await enable();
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
      await enable();
      await _pumpReceive(t);
      await t.tap(_use);
      await _passGate(t, 'Make link');
      await _wait(t, 800);
      expect(find.text('No relay answered · trying again'), findsOneWidget);
      await _wait(t, 4000);
      expect(find.textContaining('trying again'), findsNothing);
      await _windDown(t);
    });

    testWidgets('no coin to add: the link is made, with a calm line', (
      t,
    ) async {
      _bridge
        ..payjoinReceivePayerAfterRounds = null
        ..payjoinReceiveCanContribute = false;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      expect(_payload(t, _linkQr), contains('pj='));
      expect(
        find.text(
          'No coin of yours can be added right now: the payment will '
          'arrive as a normal one',
        ),
        findsOneWidget,
      );
      await _windDown(t);
    });

    testWidgets('"Request an amount" changed under a hidden link: it is '
        'made again for the new amount, without the password', (t) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      await _tapInWindow(t, 'Hide');
      await t.tap(find.text('Request an amount'));
      await _wait(t, 300);
      await t.enterText(find.byType(TextField).first, '0.0004');
      await _wait(t, 2000);
      expect(find.text('Confirm with your app password'), findsNothing);
      expect(_calls('payjoin_receive_start'), 2);
      expect(_lastCall('payjoin_receive_start')['amount_sats'], 40000);
      expect(PayjoinReceiver.instance.sessionsOf('wallet-1'), hasLength(1));
      await _windDown(t);
    });

    testWidgets('a hardware wallet: disabled, and why', (t) async {
      _app = _appFor('Hardware (73c5da0a)');
      await enable();
      await _pumpReceive(t);
      expect(_useEnabled(t), isFalse);
      expect(find.text(kPayjoinReceiveUnsupported), findsOneWidget);
    });

    testWidgets('a multisig wallet: disabled', (t) async {
      _app = _appFor('Multisig 2-of-3', id: 'wallet-2');
      await enable();
      await _pumpReceive(t);
      expect(_useEnabled(t), isFalse);
    });

    testWidgets('the engine refuses the wallet: the window and the button '
        'say why', (t) async {
      _bridge.payjoinReceiveUnsupported = true;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      expect(_inWindow(find.text(kPayjoinReceiveUnsupported)), findsOneWidget);
      expect(_windowEdge(t), LiveEdgeMode.off);
      await _tapInWindow(t, 'Close');
      expect(_window, findsNothing);
      expect(find.text(kPayjoinReceiveUnsupported), findsOneWidget);
      expect(PayjoinReceiver.instance.sessionsOf('wallet-1'), isEmpty);
    });
  });

  group('The loop', () {
    testWidgets('outlives the screen, and stops when the wallet is locked', (
      t,
    ) async {
      _bridge.payjoinReceivePayerAfterRounds = null;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);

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
      await enable();
      await _pumpReceive(t);
      _bridge.payjoinReceivePayerAfterRounds = null;
      await _makeLink(t);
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
      await enable();
      await _pumpReceive(t);
      await t.tap(_use);
      await _passGate(t, 'Make link');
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
      expect(_rich('Waiting for the payer'), findsWidgets);
      await _windDown(t);
    });

    testWidgets('while the payer signs again, the history is checked every '
        '10 s', (t) async {
      expect(PayjoinReceiver.syncGap, const Duration(seconds: 10));
      _bridge.payjoinReceivePayerFinishes = false;
      await enable();
      await _pumpReceive(t);
      await _makeLink(t);
      await _wait(t, 3000);
      expect(
        PayjoinReceiver.instance.sessionsOf('wallet-1').single.state,
        PayjoinReceiveState.proposalSent,
      );
      // Each check is a sync (2 s in the mock); the next starts 10 s after
      // one ends — not a minute.
      final at = _bridge.syncCount;
      for (var i = 0; i < 150 && _bridge.syncCount == at; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final first = _bridge.syncCount;
      expect(first, greaterThan(at));
      await _wait(t, 11000);
      expect(_bridge.syncCount, first);
      await _wait(t, 1500);
      expect(_bridge.syncCount, first + 1);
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
