// Payjoin send (BIP 77), on the mock engine's scriptable receiver.
//
// The flow the owner decided on 2026-12-10: Sign → Receiver → Sign again →
// Send. A link that asks for payjoin is paid through it by default; the
// signed payment goes to the receiver, the app waits one minute for its
// proposal, shows the payment as signed beside the payment as it goes out,
// and signs again. "Send without payjoin" is always there after the
// hand-over, and the end of the minute sends the payment as signed by
// itself — once. Every step is an engine call; these tests check that the
// screen makes the right calls in the right order, with the link whole.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/shell.dart' show syncActiveWallet;
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/features/send/payjoin_send_dialog.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/features/send/send_screen.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';
import 'package:templar_wallet/shared/widgets/hex_text.dart';
import 'package:templar_wallet/shared/widgets/list_rows.dart';
import 'package:templar_wallet/shared/widgets/live_edge.dart';
import 'package:templar_wallet/shared/widgets/phase_steps.dart';
import 'package:templar_wallet/shared/widgets/tx_flow.dart';
import 'package:templar_wallet/shared/widgets/ur_qr.dart';
import 'package:templar_wallet/theme/app_colors.dart';
import 'package:templar_wallet/theme/app_scheme.dart';

const _address = 'tb1q9vza2e8x573nczrlzms0wvx3gsqjx7vavgkx0l';

/// A v2 link: the directory's URL carries the receiver's keys and expiry in
/// its fragment (percent-encoded inside the `pj` parameter).
const _v2Link =
    'bitcoin:$_address?amount=0.0004&pj=https://payjo.in/TXJCGKTKXLUUZ'
    '%23EX1WKV8CEC-OH1QYPM5JXYNS754Y4R45QWE336QFX6ZR8DQGVQCULVZTV20TFVEYDM'
    'FQC-RK1Q0DJS3VVDXWQQTLQ8022QGXSX7ML9PHZ6EDSF6AKEWQG758JPS2EV';

/// A v1 link: a plain HTTPS endpoint the receiver runs.
const _v1Link = 'bitcoin:$_address?amount=0.0004&pj=https://example.com/pj';

late DateTime _clock;
late MockWalletBridge _bridge;

/// AppState sits above the app, as in the real one: the dialogs Send opens
/// (the hand-off sheet among them) read it from the root navigator.
Widget _host(AppState app, {String? payjoinId}) =>
    ChangeNotifierProvider<AppState>.value(
      value: app,
      child: MaterialApp(
        home: SendScreen(
          bridge: _bridge,
          now: () => _clock,
          payjoinId: payjoinId,
        ),
      ),
    );

AppState _app({String type = 'Standard', String id = 'wallet-1'}) =>
    AppState()..setActiveWallet(id, name: 'Test', type: type);

Future<void> _pump(WidgetTester t, AppState app) async {
  t.view.physicalSize = const Size(1280, 2000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(_host(app));
  await _wait(t, 700);
  if (find.text('A payjoin is under way').evaluate().isEmpty) {
    await t.tap(find.text('Bitcoin'));
    await _wait(t, 400);
  }
}

/// Pump [ms] of fake time in small steps (the screens run timers and a
/// spinner, so nothing ever settles).
Future<void> _wait(WidgetTester t, int ms) async {
  await t.pump();
  for (var left = ms; left > 0; left -= 100) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Finder get _addressField => find.ancestor(
  of: find.text('Paste, scan or type'),
  matching: find.byType(TextField),
);

Future<void> _typeLink(WidgetTester t, String link) async {
  await t.enterText(_addressField, link);
  await _wait(t, 100);
}

Future<void> _review(WidgetTester t) async {
  await t.tap(find.widgetWithText(PrimaryButton, 'Continue'));
  await _wait(t, 400);
  await t.tap(find.widgetWithText(PrimaryButton, 'Continue'));
  await _wait(t, 400);
  await t.tap(find.widgetWithText(PrimaryButton, 'Review'));
  await _wait(t, 800);
}

/// The app password, typed into the gate that is open, then its confirm.
Future<void> _passGate(WidgetTester t, String confirm) async {
  await _wait(t, 300);
  expect(find.text('Confirm with your app password'), findsOneWidget);
  await t.enterText(find.byType(TextField).last, 'app password');
  await t.tap(find.widgetWithText(PrimaryButton, confirm).last);
  await _wait(t, 300);
}

int _calls(String method) =>
    _bridge.payjoinCalls.where((c) => c.$1 == method).length;

Map<String, Object?> _lastCall(String method) =>
    _bridge.payjoinCalls.lastWhere((c) => c.$1 == method).$2;

/// Fake time for the dialog's minute: the clock and the timers together.
Future<void> _seconds(WidgetTester t, int n) async {
  for (var i = 0; i < n; i++) {
    _clock = _clock.add(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
  }
  await _wait(t, 500);
}

/// Start the payjoin of [_v2Link] from a software wallet, up to the wait.
Future<void> _startSoftware(WidgetTester t, {AppState? app}) async {
  await _pump(t, app ?? _app());
  await _typeLink(t, _v2Link);
  await _review(t);
  await t.tap(find.widgetWithText(PrimaryButton, 'Sign'));
  await _passGate(t, 'Sign');
  // payjoin_start, then the first round (it hands the payment over).
  await _wait(t, 800);
}

/// The titles of the outputs of "As you signed it" (the first diagram of
/// the second review).
List<String> _signedOutputs(WidgetTester t) {
  // Review's own diagram first, then the dialog's pair.
  final pair = t.widgetList<TxFlowDiagram>(find.byType(TxFlowDiagram)).toList();
  return [for (final e in pair[pair.length - 2].outputs) e.title];
}

/// The mock engine's sessions of wallet-1, read in fake time (its answer
/// waits a little, so the clock has to move).
Future<List<PayjoinSession>> _sessions(WidgetTester t) async {
  final answer = _bridge.payjoinList('wallet-1');
  await t.pump(const Duration(milliseconds: 100));
  return answer;
}

/// Let the pending engine timers (post-broadcast sync, mock delays) run
/// out before the test ends.
Future<void> _drain(WidgetTester t) => t.pump(const Duration(seconds: 5));

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _clock = DateTime(2026, 12, 10, 12);
    _bridge = MockWalletBridge()
      ..payjoinNow = (() => _clock)
      ..payjoinRoundDelay = const Duration(milliseconds: 100);
  });
  tearDown(() => debugUrScanOverride = null);

  group('Compose', () {
    testWidgets('a typed link keeps its payjoin and says so under the '
        'address', (t) async {
      await _pump(t, _app());
      await _typeLink(t, _v2Link);
      expect(t.widget<TextField>(_addressField).controller!.text, _address);
      expect(
        find.text('Payjoin · the receiver can add a coin · 23 h left'),
        findsOneWidget,
      );
      expect(_lastCall('parse_bitcoin_uri')['uri'], _v2Link);
    });

    testWidgets('a pasted link reaches payjoin_start whole', (t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? <String, dynamic>{'text': _v2Link}
            : null,
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pump(t, _app());
      await t.tap(find.byTooltip('Paste'));
      await _wait(t, 200);
      expect(find.textContaining('Payjoin · the receiver'), findsOneWidget);
      await _review(t);
      await t.tap(find.widgetWithText(PrimaryButton, 'Sign'));
      await _passGate(t, 'Sign');
      await _wait(t, 500);
      expect(_lastCall('payjoin_start')['uri'], _v2Link);
      // Out of the wait the way a user would: send it as signed.
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 600);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('a scanned link reaches payjoin_start whole', (t) async {
      debugCameraScanSupportedOverride = true;
      addTearDown(() => debugCameraScanSupportedOverride = null);
      debugUrScanOverride = ({required bool expectPsbt}) async =>
          const UrScanOutcome(kind: 'descriptor', descriptor: _v2Link);
      await _pump(t, _app());
      await t.tap(find.byTooltip('Scan QR'));
      await _wait(t, 200);
      expect(find.textContaining('Payjoin · the receiver'), findsOneWidget);
      await _review(t);
      await t.tap(find.widgetWithText(PrimaryButton, 'Sign'));
      await _passGate(t, 'Sign');
      await _wait(t, 500);
      expect(_lastCall('payjoin_start')['uri'], _v2Link);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 600);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('editing the address drops the link and its payjoin', (
      t,
    ) async {
      await _pump(t, _app());
      await _typeLink(t, _v2Link);
      expect(find.textContaining('Payjoin ·'), findsOneWidget);
      await t.enterText(_addressField, '${_address}x');
      await _wait(t, 100);
      await t.enterText(_addressField, _address);
      await _wait(t, 100);
      expect(find.textContaining('Payjoin'), findsNothing);
      await _review(t);
      expect(find.text('Payjoin'), findsNothing);
      expect(find.widgetWithText(PrimaryButton, 'Sign and send'), findsOne);
    });

    testWidgets('a v1 link is paid as a normal payment, with one line why', (
      t,
    ) async {
      await _pump(t, _app());
      await _typeLink(t, _v1Link);
      expect(
        find.text(
          'Payjoin v1 link · paid as a normal payment, this wallet uses v2 '
          'only',
        ),
        findsOneWidget,
      );
      await _review(t);
      expect(find.text('Payjoin'), findsNothing);
      expect(find.text('Joins after you sign'), findsNothing);
      expect(find.widgetWithText(PrimaryButton, 'Sign and send'), findsOne);
    });

    testWidgets('payjoin off in Settings: the link is paid normally, no '
        'row', (t) async {
      final app = _app();
      await app.setPayjoinEnabled(false);
      await _pump(t, app);
      await _typeLink(t, _v2Link);
      expect(find.textContaining('Payjoin'), findsNothing);
      await _review(t);
      expect(find.text('Payjoin'), findsNothing);
      expect(find.text('Joins after you sign'), findsNothing);
      expect(_calls('preview_transaction'), 0);
    });

    testWidgets('two recipients: no payjoin, and the line says why', (t) async {
      await _pump(t, _app());
      await _typeLink(t, _v2Link);
      await t.tap(find.text('Add recipient'));
      await _wait(t, 100);
      expect(
        find.text(
          'Payjoin · only with one recipient · paid as a normal payment',
        ),
        findsOneWidget,
      );
    });
  });

  group('Review', () {
    testWidgets('the Payjoin row: a dashed place for the receiver\'s coin, '
        'the fee allowance, a switch that turns it off', (t) async {
      await _pump(t, _app());
      await _typeLink(t, _v2Link);
      await _review(t);
      expect(find.text('Payjoin'), findsOneWidget);
      expect(find.text('Joins after you sign'), findsOneWidget);
      // 3 sat/vB × one input of the receiver's, as the engine says.
      expect(
        find.text(
          'The receiver can add one of their coins · if they join: fee up '
          'to +204 sats',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(PrimaryButton, 'Sign'), findsOneWidget);

      await t.tap(find.byType(ListSwitch));
      await _wait(t, 100);
      expect(find.text('Joins after you sign'), findsNothing);
      expect(
        find.text('Off for this payment · paid as a normal payment'),
        findsOneWidget,
      );
      expect(find.widgetWithText(PrimaryButton, 'Sign and send'), findsOne);
    });

    testWidgets('the engine\'s preview answers no allowance: no Payjoin row, '
        'paid normally', (t) async {
      _bridge.payjoinPreviewRefuses = true;
      await _pump(t, _app());
      await _typeLink(t, _v2Link);
      // As far as this screen can tell, the link fits.
      expect(find.textContaining('Payjoin · the receiver'), findsOneWidget);
      await _review(t);
      expect(_lastCall('preview_transaction')['payjoin_uri'], _v2Link);
      expect(find.text('Payjoin'), findsNothing);
      expect(find.text('Joins after you sign'), findsNothing);
      expect(find.widgetWithText(PrimaryButton, 'Sign and send'), findsOne);
    });

    testWidgets('a hardware wallet is told its device asks twice', (t) async {
      await _pump(t, _app(type: 'Hardware (deadbeef)'));
      await _typeLink(t, _v2Link);
      await _review(t);
      expect(find.text('Your device asks twice'), findsOneWidget);
      expect(find.widgetWithText(PrimaryButton, 'Sign on device'), findsOne);
    });
  });

  group('The flow', () {
    testWidgets('proposal → second review → second gate → finish', (t) async {
      await _startSoftware(t);
      expect(find.text('Waiting for the receiver'), findsOneWidget);
      expect(
        find.text('Waiting for the receiver to come online'),
        findsOneWidget,
      );
      expect(_lastCall('payjoin_start')['signed_psbt'], isNull);

      // The receiver answers on the next round.
      await t.pump(kPayjoinPollInterval);
      await _wait(t, 300);
      expect(find.text('The receiver added a coin'), findsOneWidget);
      expect(find.textContaining('As you signed it'), findsOneWidget);
      expect(find.textContaining('As it goes out'), findsOneWidget);
      expect(find.text('The receiver added 1 coin'), findsOneWidget);
      expect(find.text('0.00040000 BTC · unchanged'), findsOneWidget);
      expect(
        find.text('654 sats · +204 sats · up to +204 allowed'),
        findsOneWidget,
      );
      // The wait is over.
      expect(
        find.text('Waiting for the receiver to come online'),
        findsNothing,
      );
      // "As you signed it" is the engine's `original`, output by output.
      expect(_signedOutputs(t), [
        _address,
        'tb1qmockchangeaddr9999',
        'Network fee',
      ]);

      await t.tap(find.widgetWithText(PrimaryButton, 'Sign again'));
      await _passGate(t, 'Sign and send');
      await _wait(t, 500);
      expect(_calls('payjoin_finish'), 1);
      expect(_lastCall('payjoin_finish')['signed_psbt'], isNull);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Sent'), findsOneWidget);
      expect(find.text('Payjoin · the receiver added 1 coin'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    // The owner's rule: the line that runs while the payment is signed,
    // answered or sent is the wallet's colour (here a blue one); it turns
    // green only once the payment went out.
    testWidgets('the running edges wear the wallet\'s colour, green only '
        'once sent', (t) async {
      const blue = Color(0xFF2563EB);
      AppColors.applyAccent(blue);
      addTearDown(() => AppColors.applyAccent(null));
      await _startSoftware(t);
      final s = AppScheme.of(t.element(find.byType(SendScreen)));
      expect(s.accent, blue);
      LiveEdge dialogEdge() => t.widget<LiveEdge>(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.byType(LiveEdge),
        ),
      );

      // Waiting for the receiver: the dialog's edge, the flow on Review
      // behind it and the step under way, all in the accent.
      expect(find.text('Waiting for the receiver'), findsOneWidget);
      expect(dialogEdge().mode, LiveEdgeMode.working);
      expect(dialogEdge().color, s.accent);
      final review = t.widget<LiveEdge>(
        find.descendant(
          of: find.byType(SendScreen),
          matching: find.byType(LiveEdge),
        ),
      );
      expect(review.mode, LiveEdgeMode.working);
      expect(review.color, s.accent);
      final spinner = t.widget<CircularProgressIndicator>(
        find.descendant(
          of: find.byType(PhaseSteps),
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(spinner.valueColor?.value, s.accentGlyph);

      // Answered, signed again, sent: the outline closes in green.
      await t.pump(kPayjoinPollInterval);
      await _wait(t, 300);
      await t.tap(find.widgetWithText(PrimaryButton, 'Sign again'));
      await _passGate(t, 'Sign and send');
      await _wait(t, 500);
      expect(find.text('Sent'), findsOneWidget);
      expect(dialogEdge().mode, LiveEdgeMode.done);
      expect(dialogEdge().color, s.success);
      // Nothing runs behind the green outline: the flow on Review stopped.
      expect(
        t
            .widget<LiveEdge>(
              find.descendant(
                of: find.byType(SendScreen),
                matching: find.byType(LiveEdge),
              ),
            )
            .mode,
        LiveEdgeMode.off,
      );
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('the waiting dot: on once the session opens, off once it '
        'settles', (t) async {
      final app = _app();
      expect(app.payjoinUnderWay, isFalse);
      await _startSoftware(t, app: app);
      expect(app.payjoinUnderWay, isTrue);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 800);
      expect(app.payjoinUnderWay, isFalse);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
      expect(app.payjoinUnderWay, isFalse);
    });

    testWidgets('no clock: it waits and sends nothing by itself; Send '
        'without payjoin sends it, once', (t) async {
      _bridge.payjoinProposalAfterRounds = null;
      await _startSoftware(t);
      await _seconds(t, 300);
      expect(_calls('payjoin_fallback'), 0);
      expect(
        find.text('Waiting for the receiver to come online'),
        findsOneWidget,
      );
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 800);
      expect(_calls('payjoin_fallback'), 1);
      expect(_lastCall('payjoin_fallback')['cause'], 'user');
      expect(find.text('Sent without payjoin'), findsOneWidget);
      expect(find.text('You chose to send it without payjoin'), findsOneWidget);
      await _seconds(t, 10);
      expect(_calls('payjoin_fallback'), 1);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('a send as signed that fails no longer says it waits for '
        'the receiver', (t) async {
      _bridge
        ..payjoinProposalAfterRounds = null
        ..payjoinFallbackBroadcastFailures = 1;
      await _startSoftware(t);
      expect(find.text('Waiting for the receiver'), findsOneWidget);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 800);
      expect(_calls('payjoin_fallback'), 1);
      expect(find.text('Waiting for the receiver'), findsNothing);
      expect(find.text('Not sent yet'), findsOneWidget);
      expect(find.text('It is still signed and waits to be sent'), findsOne);
      expect(
        find.text('Broadcast failed: the Electrum server answered an error'),
        findsOneWidget,
      );
      // Signed once, then the send: no receiver, no second signature.
      Finder inDialog(String text) => find.descendant(
        of: find.byType(AppDialog),
        matching: find.text(text),
      );
      expect(inDialog('Receiver'), findsNothing);
      expect(inDialog('Sign again'), findsNothing);
      expect(inDialog('Send'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Signed once; not sent yet, the send failed'),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      // Nothing more by itself: the user tries again.
      await _seconds(t, 30);
      expect(_calls('payjoin_fallback'), 1);

      await t.tap(find.widgetWithText(PrimaryButton, 'Try again'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Sending it as you signed it'), findsOneWidget);
      await _wait(t, 600);
      expect(_calls('payjoin_fallback'), 2);
      expect(find.text('Sent without payjoin'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('"Send without payjoin" while waiting', (t) async {
      _bridge.payjoinProposalAfterRounds = null;
      await _startSoftware(t);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 600);
      expect(_calls('payjoin_fallback'), 1);
      expect(_lastCall('payjoin_fallback')['cause'], 'user');
      expect(find.text('Sent without payjoin'), findsOneWidget);
      expect(find.text('You chose to send it without payjoin'), findsOne);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('"Send without payjoin" at the second review', (t) async {
      await _startSoftware(t);
      await t.pump(kPayjoinPollInterval);
      await _wait(t, 300);
      expect(find.widgetWithText(PrimaryButton, 'Sign again'), findsOne);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 600);
      expect(_calls('payjoin_fallback'), 1);
      expect(_calls('payjoin_finish'), 0);
      expect(find.text('Sent without payjoin'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('a round that does not get through keeps waiting', (t) async {
      _bridge.payjoinTransientRounds = 2;
      await _startSoftware(t);
      expect(find.text('Waiting for the receiver'), findsOneWidget);
      expect(
        find.text('The last try did not reach the receiver · trying again'),
        findsOneWidget,
      );
      expect(_calls('payjoin_fallback'), 0);
      // Two missed rounds, the hand-over, then the proposal.
      for (var i = 0; i < 3; i++) {
        await t.pump(kPayjoinPollInterval);
        await _wait(t, 300);
      }
      expect(find.text('The receiver added a coin'), findsOneWidget);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 600);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('the receiver broadcast the payment as signed while '
        'waiting: the same receipt, with that reason', (t) async {
      _bridge.payjoinProposalAfterRounds = null;
      await _startSoftware(t);
      _bridge.payjoinOriginalSeen = true;
      await t.pump(kPayjoinPollInterval);
      await _wait(t, 400);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Sent without payjoin'), findsOneWidget);
      expect(
        find.text('The receiver sent the payment as you signed it'),
        findsOneWidget,
      );
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('…or before the second signature: finish answers '
        'PAYJOIN_STATE and the same receipt follows', (t) async {
      await _startSoftware(t);
      await t.pump(kPayjoinPollInterval);
      await _wait(t, 300);
      expect(find.text('The receiver added a coin'), findsOneWidget);
      _bridge.payjoinOriginalSeen = true;
      await t.tap(find.widgetWithText(PrimaryButton, 'Sign again'));
      await _passGate(t, 'Sign and send');
      await _wait(t, 800);
      expect(_calls('payjoin_finish'), 1);
      expect(find.text('Sent without payjoin'), findsOneWidget);
      expect(
        find.text('The receiver sent the payment as you signed it'),
        findsOneWidget,
      );
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('a proposal that fails the checks: kept, told why, never '
        '"failed"; sent only when the user says so', (t) async {
      _bridge.payjoinRejectProposal = true;
      await _startSoftware(t);
      await t.pump(kPayjoinPollInterval);
      await _wait(t, 800);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Not sent yet'), findsOneWidget);
      expect(
        find.textContaining('The receiver\'s proposal did not pass the checks'),
        findsOneWidget,
      );
      expect(find.textContaining('failed'), findsNothing);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send it as signed'));
      await _wait(t, 800);
      expect(_calls('payjoin_fallback'), 1);
      expect(_lastCall('payjoin_fallback')['cause'], 'user');
      expect(find.text('Sent without payjoin'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('backing out of the first password sends nothing', (t) async {
      await _pump(t, _app());
      await _typeLink(t, _v2Link);
      await _review(t);
      await t.tap(find.widgetWithText(PrimaryButton, 'Sign'));
      await _wait(t, 300);
      await t.tap(find.widgetWithText(GhostButton, 'Cancel').last);
      await _wait(t, 300);
      expect(_calls('payjoin_start'), 0);
      expect(find.text('Sign the payment'), findsNothing);
      expect(find.widgetWithText(PrimaryButton, 'Sign'), findsOneWidget);
    });
  });

  // The owner's choice, "Annulla vero, anche dopo": after the first
  // signature, Cancel is the quiet way out in every phase. A payment that
  // never left this device is dropped for free; one the receiver may hold
  // is voided by a transaction of its own, after a question with the
  // engine's figures.
  group('Cancel', () {
    Finder inDialog(Finder f) =>
        find.descendant(of: find.byType(AppDialog), matching: f);
    Finder cancelButton() =>
        inDialog(find.widgetWithText(GhostButton, 'Cancel'));

    testWidgets('waiting: the question with the engine\'s figures; the '
        'minute does not send behind it; the cancellation goes out', (t) async {
      final app = _app();
      _bridge.payjoinProposalAfterRounds = null;
      await _startSoftware(t, app: app);
      expect(cancelButton(), findsOneWidget);
      await t.tap(cancelButton());
      await _wait(t, 600);
      expect(find.text('Cancel this payment?'), findsOneWidget);
      expect(_calls('payjoin_forget'), 0);
      expect(_calls('payjoin_cancel_preview'), 1);
      // The mock's build: 65,450 sats in, 450 + 110 sats to replace it.
      expect(find.text('0.00064890 BTC'), findsOneWidget);
      expect(find.text('560 sats · 5.09 sat/vB'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is HexText &&
              w.value == 'tb1qmockcancelback000000000000000000000000',
        ),
        findsOneWidget,
      );
      // Nothing runs while the question is open.
      final edge = t.widget<LiveEdge>(inDialog(find.byType(LiveEdge)));
      expect(edge.mode, LiveEdgeMode.off);

      // The minute runs out behind the question: nothing is sent.
      await _seconds(t, 70);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Cancel this payment?'), findsOneWidget);

      await t.tap(find.widgetWithText(PrimaryButton, 'Cancel payment'));
      await _passGate(t, 'Sign and send');
      await _wait(t, 500);
      expect(_calls('payjoin_cancel'), 1);
      expect(_lastCall('payjoin_cancel')['signed_psbt'], isNull);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Payment cancelled'), findsOneWidget);
      expect(find.text('Back to you'), findsOneWidget);
      expect(find.text('0.00064890 BTC'), findsOneWidget);
      expect(find.text('560 sats'), findsOneWidget);
      expect((await _sessions(t)).single.state, PayjoinState.cancelled);
      // A transaction went out: the outline closes, in green.
      final s = AppScheme.of(t.element(find.byType(SendScreen)));
      final done = t.widget<LiveEdge>(inDialog(find.byType(LiveEdge)));
      expect(done.mode, LiveEdgeMode.done);
      expect(done.color, s.success);
      expect(
        t
            .widget<LiveEdge>(
              find.descendant(
                of: find.byType(SendScreen),
                matching: find.byType(LiveEdge),
              ),
            )
            .mode,
        LiveEdgeMode.off,
      );
      expect(app.payjoinUnderWay, isFalse);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
      await _wait(t, 300);
      // The draft is gone with it: Review is left for Compose.
      expect(find.byType(AppDialog), findsNothing);
      expect(find.text('Check every address before you sign'), findsNothing);
    });

    testWidgets('"Close, keep it" leaves the session open, for later', (
      t,
    ) async {
      final app = _app();
      _bridge.payjoinProposalAfterRounds = null;
      await _startSoftware(t, app: app);
      await t.tap(cancelButton());
      await _wait(t, 600);
      await t.tap(find.widgetWithText(SecondaryButton, 'Close, keep it'));
      await _wait(t, 600);
      expect(find.byType(AppDialog), findsNothing);
      expect(_calls('payjoin_cancel'), 0);
      expect(_calls('payjoin_fallback'), 0);
      final open = (await _sessions(t)).single;
      expect(open.state, PayjoinState.waiting);
      expect(app.payjoinUnderWay, isTrue);
      await _drain(t);
    });

    testWidgets('never left this device: dropped at once, for free', (t) async {
      final app = _app();
      // The round that would hand the payment over does not get through.
      _bridge.payjoinTransientRounds = 1;
      await _startSoftware(t, app: app);
      expect((await _sessions(t)).single.originalExposed, isFalse);
      await t.tap(cancelButton());
      await _wait(t, 600);
      expect(_calls('payjoin_forget'), 1);
      expect(_calls('payjoin_cancel_preview'), 0);
      expect(find.text('Payment cancelled'), findsOneWidget);
      expect(
        find.text(
          'Nothing left this device. Its coins are free again; it cost '
          'nothing',
        ),
        findsOneWidget,
      );
      expect(find.text('TxID'), findsNothing);
      expect(await _sessions(t), isEmpty);
      expect(app.payjoinUnderWay, isFalse);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('a round under way is let land first: the payment it '
        'handed over takes a cancellation', (t) async {
      _bridge
        ..payjoinProposalAfterRounds = null
        ..payjoinRoundDelay = const Duration(milliseconds: 900);
      await _pump(t, _app());
      await _typeLink(t, _v2Link);
      await _review(t);
      await t.tap(find.widgetWithText(PrimaryButton, 'Sign'));
      await _passGate(t, 'Sign');
      // payjoin_start, and the round that hands the payment over is still
      // running.
      await _wait(t, 500);
      expect((await _sessions(t)).single.originalExposed, isFalse);
      await t.tap(cancelButton());
      await _wait(t, 1500);
      expect(_calls('payjoin_forget'), 0);
      expect(find.text('Cancel this payment?'), findsOneWidget);
      await t.tap(find.widgetWithText(SecondaryButton, 'Close, keep it'));
      await _drain(t);
    });

    testWidgets('a broadcast that fails: the engine\'s words, and "Try '
        'again" sends it with no new signature', (t) async {
      _bridge
        ..payjoinProposalAfterRounds = null
        ..payjoinCancelBroadcastFailures = 1;
      await _startSoftware(t);
      await t.tap(cancelButton());
      await _wait(t, 600);
      await t.tap(find.widgetWithText(PrimaryButton, 'Cancel payment'));
      await _passGate(t, 'Sign and send');
      await _wait(t, 800);
      expect(find.text('Not cancelled yet'), findsOneWidget);
      expect(
        find.text(
          'Broadcast failed: the Electrum server refused the transaction',
        ),
        findsOneWidget,
      );
      expect(
        find.text('The cancellation is signed and waits to be sent'),
        findsOneWidget,
      );
      expect(find.widgetWithText(SecondaryButton, 'Close, keep it'), findsOne);
      expect((await _sessions(t)).single.state, PayjoinState.waiting);

      await t.tap(find.widgetWithText(PrimaryButton, 'Try again'));
      await _wait(t, 600);
      // No password this time: nothing is signed again.
      expect(find.text('Confirm with your app password'), findsNothing);
      expect(_calls('payjoin_cancel'), 2);
      expect(find.text('Payment cancelled'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('the payment already went out: said so, settled as sent', (
      t,
    ) async {
      _bridge.payjoinProposalAfterRounds = null;
      await _startSoftware(t);
      _bridge.payjoinOriginalSeen = true;
      await t.tap(cancelButton());
      await _wait(t, 800);
      expect(_calls('payjoin_cancel'), 0);
      expect(find.text('Sent without payjoin'), findsOneWidget);
      expect(
        find.text('The receiver sent the payment as you signed it'),
        findsOneWidget,
      );
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('offered at the second review', (t) async {
      await _startSoftware(t);
      await t.pump(kPayjoinPollInterval);
      await _wait(t, 300);
      expect(find.text('The receiver added a coin'), findsOneWidget);
      await t.tap(cancelButton());
      await _wait(t, 600);
      expect(find.text('Cancel this payment?'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Cancel payment'));
      await _passGate(t, 'Sign and send');
      await _wait(t, 500);
      expect(_calls('payjoin_finish'), 0);
      expect(find.text('Payment cancelled'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('offered when the send as signed failed ("Not sent yet")', (
      t,
    ) async {
      _bridge
        ..payjoinProposalAfterRounds = null
        ..payjoinFallbackBroadcastFailures = 1;
      await _startSoftware(t);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 800);
      expect(find.text('Not sent yet'), findsOneWidget);
      await t.tap(cancelButton());
      await _wait(t, 600);
      expect(find.text('Cancel this payment?'), findsOneWidget);
      // Still nothing sends by itself behind the question.
      await _seconds(t, 5);
      expect(_calls('payjoin_fallback'), 1);
      await t.tap(find.widgetWithText(SecondaryButton, 'Close, keep it'));
      await _drain(t);
    });
  });

  group('Signed elsewhere', () {
    Future<void> runDialog(
      WidgetTester t,
      PayjoinSignerKind kind,
      List<String> log,
    ) async {
      t.view.physicalSize = const Size(1280, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: _app(),
          child: MaterialApp(
            home: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showPayjoinSendDialog(
                    context,
                    bridge: _bridge,
                    walletId: 'wallet-2',
                    now: () => _clock,
                    signer: PayjoinSigner.external(
                      kind: kind,
                      signOriginal: () async {
                        log.add('original');
                        return 'SIGNED-ORIGINAL';
                      },
                      signProposal: (psbt) async {
                        log.add('proposal:$psbt');
                        return 'SIGNED-PROPOSAL';
                      },
                      signCancel: (psbt) async {
                        log.add('cancel:$psbt');
                        return 'SIGNED-CANCEL';
                      },
                    ),
                    start: const PayjoinStartRequest(
                      uri: _v2Link,
                      feeRate: 3,
                      amountSats: 40000,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await _wait(t, 900);
      await t.pump(kPayjoinPollInterval);
      await _wait(t, 300);
    }

    for (final kind in [
      PayjoinSignerKind.device,
      PayjoinSignerKind.airgap,
      PayjoinSignerKind.multisig,
    ]) {
      testWidgets('${kind.name}: both signatures go through signed_psbt', (
        t,
      ) async {
        final log = <String>[];
        await runDialog(t, kind, log);
        expect(log, ['original']);
        expect(_lastCall('payjoin_start')['signed_psbt'], 'SIGNED-ORIGINAL');
        expect(find.text('The receiver added a coin'), findsOneWidget);
        // A second signature that can take days can be left for later;
        // a device's cannot (it is on the desk).
        expect(
          find.widgetWithText(GhostButton, 'Finish later'),
          kind == PayjoinSignerKind.device ? findsNothing : findsOneWidget,
        );
        await t.tap(find.widgetWithText(PrimaryButton, 'Sign again'));
        await _wait(t, 600);
        expect(log.last, 'proposal:cHNidP8BAH0mockPAYJOIN');
        expect(_lastCall('payjoin_finish')['signed_psbt'], 'SIGNED-PROPOSAL');
        expect(find.text('Sent'), findsOneWidget);
        await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
        await _drain(t);
      });
    }

    for (final kind in [
      PayjoinSignerKind.device,
      PayjoinSignerKind.airgap,
      PayjoinSignerKind.multisig,
    ]) {
      testWidgets('${kind.name}: the cancellation goes through its signer '
          'and signed_psbt', (t) async {
        final log = <String>[];
        await runDialog(t, kind, log);
        await t.tap(
          find.descendant(
            of: find.byType(AppDialog),
            matching: find.widgetWithText(GhostButton, 'Cancel'),
          ),
        );
        await _wait(t, 600);
        await t.tap(find.widgetWithText(PrimaryButton, 'Cancel payment'));
        await _wait(t, 600);
        expect(log.last, 'cancel:cHNidP8BAH0mockCANCEL');
        expect(_lastCall('payjoin_cancel')['signed_psbt'], 'SIGNED-CANCEL');
        expect(find.text('Payment cancelled'), findsOneWidget);
        await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
        await _drain(t);
      });
    }

    testWidgets('air-gap on Send: the QR round trip hands the payment to '
        'the receiver', (t) async {
      final app = _app(type: 'Air-gap (Jade)', id: 'wallet-1');
      await _pump(t, app);
      await _typeLink(t, _v2Link);
      await _review(t);
      await t.tap(find.widgetWithText(PrimaryButton, 'Export PSBT'));
      await _wait(t, 800);
      expect(find.text('Sign the payment'), findsWidgets);
      // The signer's copy comes back (the mock reads signatures off the
      // blob: two marks meet its 2-of-2).
      await t.tap(find.text('Paste signed copy'));
      await _wait(t, 200);
      await t.enterText(
        find.byType(TextField).last,
        'cHNidP8BAHUCAAAAASaBcTce3/KF6Tet7qSze3gADAVmy7OtZGQXE8pn/xMAAAAAAAD+'
        '////AtPf9QUAAAAAGXapFNDFmQPFusKGh2DpD9UhpGZap2UgiKwA8gUqAQAAACJRIGDY'
        'V0EaKVNO0V02YSEVfx7T/9lJAAAAAA==MOCK~sig~sig',
      );
      await t.tap(find.text('Add signature'));
      await _wait(t, 1200);
      // The sheet's primary names where the copy goes: to the receiver.
      if (find.text('Hand to the receiver').evaluate().isEmpty) {
        await t.tap(find.widgetWithText(PrimaryButton, 'Review and hand over'));
        await _wait(t, 800);
      }
      await t.tap(find.widgetWithText(PrimaryButton, 'Hand to the receiver'));
      await _wait(t, 800);
      expect(_lastCall('payjoin_start')['signed_psbt'], endsWith('~sig~sig'));
      expect(find.text('Waiting for the receiver'), findsOneWidget);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 600);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });
  });

  // A payment the user stopped from the Cancel question and then kept
  // ("Close, keep it", the engine's `cancel_pending`) waits for the user:
  // never sent by itself — not by the minute, not when it is reopened.
  group('Kept', () {
    Finder inDialog(Finder f) =>
        find.descendant(of: find.byType(AppDialog), matching: f);
    const keptLine =
        'You stopped this payment; it is still signed. Cancel it, or send '
        'it as you signed it';

    Future<void> reopen(WidgetTester t, String id, {AppState? app}) async {
      t.view.physicalSize = const Size(1280, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      // Continue in Activity opens Send on the session.
      await t.pumpWidget(_host(app ?? _app(), payjoinId: id));
      await _wait(t, 1200);
    }

    testWidgets('stopped and kept, the minute runs out, reopened: nothing '
        'is sent by itself, the two ways are offered', (t) async {
      final app = _app();
      _bridge.payjoinProposalAfterRounds = null;
      await _startSoftware(t, app: app);
      await t.tap(inDialog(find.widgetWithText(GhostButton, 'Cancel')));
      await _wait(t, 600);
      await t.tap(find.widgetWithText(SecondaryButton, 'Close, keep it'));
      await _wait(t, 600);
      final kept = (await _sessions(t)).single;
      expect(kept.cancelPending, isTrue);
      await _seconds(t, 70);
      final steps = _calls('payjoin_step');

      await reopen(t, kept.id, app: app);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Not sent yet'), findsOneWidget);
      expect(find.text(keptLine), findsOneWidget);
      expect(
        inDialog(find.widgetWithText(SecondaryButton, 'Cancel')),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(SecondaryButton, 'Send it as signed'),
        findsOneWidget,
      );
      // Nothing runs: no rounds, no countdown, no send.
      await _seconds(t, 70);
      expect(_calls('payjoin_fallback'), 0);
      expect(_calls('payjoin_step'), steps);
      expect(
        t.widget<LiveEdge>(inDialog(find.byType(LiveEdge))).mode,
        LiveEdgeMode.off,
      );
      await t.tap(find.widgetWithText(GhostButton, 'Close, keep it'));
      await _drain(t);
      expect(app.payjoinUnderWay, isTrue);
    });

    testWidgets('"Send it as signed" sends it, by the user\'s own choice', (
      t,
    ) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
        createdAt: _clock.subtract(const Duration(minutes: 5)),
        cancelPending: true,
      );
      await reopen(t, id);
      expect(_calls('payjoin_fallback'), 0);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send it as signed'));
      await _wait(t, 600);
      expect(_calls('payjoin_fallback'), 1);
      expect(_lastCall('payjoin_fallback')['cause'], 'user');
      expect(find.text('Sent without payjoin'), findsOneWidget);
      expect(find.text('You chose to send it without payjoin'), findsOne);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('"Cancel" leads to the question, then the password', (t) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
        createdAt: _clock.subtract(const Duration(minutes: 5)),
        cancelPending: true,
      );
      await reopen(t, id);
      await t.tap(inDialog(find.widgetWithText(SecondaryButton, 'Cancel')));
      await _wait(t, 600);
      expect(find.text('Cancel this payment?'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Cancel payment'));
      await _passGate(t, 'Sign and send');
      await _wait(t, 500);
      expect(find.text('Payment cancelled'), findsOneWidget);
      expect(_calls('payjoin_fallback'), 0);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('a cancellation already signed (its broadcast failed) goes '
        'out with no new password', (t) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
        createdAt: _clock.subtract(const Duration(minutes: 5)),
        cancelSigned: true,
      );
      await reopen(t, id);
      expect(find.text('Not sent yet'), findsOneWidget);
      await t.tap(inDialog(find.widgetWithText(SecondaryButton, 'Cancel')));
      await _wait(t, 600);
      await t.tap(find.widgetWithText(PrimaryButton, 'Cancel payment'));
      await _wait(t, 600);
      expect(find.text('Confirm with your app password'), findsNothing);
      expect(_lastCall('payjoin_cancel')['signed_psbt'], isNull);
      expect(find.text('Payment cancelled'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('kept after the receiver\'s link expired: not sent either', (
      t,
    ) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.expired,
        originalExposed: true,
        cancelPending: true,
      );
      await reopen(t, id);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Not sent yet'), findsOneWidget);
      expect(find.text(keptLine), findsOneWidget);
      await t.tap(find.widgetWithText(GhostButton, 'Close, keep it'));
      await _drain(t);
    });

    testWidgets('kept with a proposal ready: the second review as it is, '
        'nothing sent by itself', (t) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.proposalReady,
        cancelPending: true,
      );
      await reopen(t, id);
      expect(find.text('The receiver added a coin'), findsOneWidget);
      await _seconds(t, 70);
      expect(_calls('payjoin_fallback'), 0);
      expect(_calls('payjoin_finish'), 0);
      await _drain(t);
    });

    test('the wallet opens on a payjoin under way, never on a kept one', () {
      PayjoinSession pj(String id, String state, {bool? pending}) =>
          PayjoinSession.fromJson({
            'id': id,
            'state': state,
            'cancel_pending': ?pending,
          });
      // Absent from an engine that does not send it: false.
      expect(pj('a', 'waiting').cancelPending, isFalse);
      expect(
        payjoinToOpenOn([
          pj('a', 'waiting', pending: true),
          pj('b', 'proposal_ready'),
        ])?.id,
        'b',
      );
      expect(payjoinToOpenOn([pj('a', 'expired', pending: true)]), isNull);
      expect(
        payjoinToOpenOn([pj('a', 'completed'), pj('b', 'waiting')])?.id,
        'b',
      );
    });
  });

  group('Resume', () {
    testWidgets('a session waiting for its second signature opens where it '
        'stands', (t) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.proposalReady,
      );
      t.view.physicalSize = const Size(1280, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(_app(), payjoinId: id));
      await _wait(t, 800);
      expect(find.text('The receiver added a coin'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Sign again'));
      await _passGate(t, 'Sign and send');
      await _wait(t, 500);
      expect(find.text('Sent'), findsOneWidget);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('reopened long after: still waiting for the receiver, '
        'nothing sent by itself', (t) async {
      _bridge.payjoinProposalAfterRounds = null;
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
        createdAt: _clock.subtract(const Duration(hours: 5)),
      );
      t.view.physicalSize = const Size(1280, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(_app(), payjoinId: id));
      await _wait(t, 1200);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Waiting for the receiver'), findsOneWidget);
      expect(
        find.widgetWithText(SecondaryButton, 'Send without payjoin'),
        findsOneWidget,
      );
      await _drain(t);
    });

    testWidgets('a link that closed after the hand-over: kept, the user '
        'cancels or sends it', (t) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.expired,
        originalExposed: true,
      );
      t.view.physicalSize = const Size(1280, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(_app(), payjoinId: id));
      await _wait(t, 1000);
      expect(_calls('payjoin_fallback'), 0);
      expect(find.text('Not sent yet'), findsOneWidget);
      expect(
        find.textContaining(
          'The receiver\'s link expired before they answered',
        ),
        findsOneWidget,
      );
      await t.tap(find.widgetWithText(SecondaryButton, 'Send it as signed'));
      await _wait(t, 800);
      expect(_calls('payjoin_fallback'), 1);
      expect(_lastCall('payjoin_fallback')['cause'], 'user');
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('a link that expired before the hand-over is an error like '
        'any other: nothing is sent', (t) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.expired,
        originalExposed: false,
      );
      t.view.physicalSize = const Size(1280, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(_app(), payjoinId: id));
      await _wait(t, 1000);
      expect(_calls('payjoin_fallback'), 0);
      expect(_calls('payjoin_forget'), 1);
      expect(
        find.text('The receiver\'s link expired before they answered'),
        findsOneWidget,
      );
      expect(find.text('Sent without payjoin'), findsNothing);
      expect(find.widgetWithText(PrimaryButton, 'Try again'), findsNothing);
      await t.tap(find.widgetWithText(GhostButton, 'Cancel'));
      await _wait(t, 400);
      expect(find.text('Sign the payment'), findsNothing);
      await _drain(t);
    });

    testWidgets('its coins spent by another transaction: "Not sent", said '
        'plainly, and the session is forgotten', (t) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.failed,
        reasonCode: kPayjoinSpentElsewhere,
      );
      final app = _app();
      t.view.physicalSize = const Size(1280, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(app, payjoinId: id));
      await _wait(t, 1000);
      expect(find.text('Not sent'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.textContaining(
            'its coins were spent by another transaction',
          ),
        ),
        findsOneWidget,
      );
      expect(_calls('payjoin_fallback'), 0);
      expect(_calls('payjoin_forget'), 1);
      expect(find.textContaining('failed'), findsNothing);
      expect(app.payjoinUnderWay, isFalse);
      await t.tap(find.widgetWithText(PrimaryButton, 'Close'));
      await _wait(t, 400);
      expect(find.text('Not sent'), findsNothing);
      expect(find.text('A payjoin is under way'), findsNothing);
      await _drain(t);
    });

    testWidgets('a sync while the dialog holds a session leaves it to the '
        'dialog', (t) async {
      final id = _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.proposalReady,
      );
      final app = _app();
      t.view.physicalSize = const Size(1280, 2000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(app, payjoinId: id));
      await _wait(t, 1000);
      expect(find.text('The receiver added a coin'), findsOneWidget);
      final stepsBefore = _calls('payjoin_step');
      final sync = syncActiveWallet(app, _bridge);
      await _wait(t, 2500);
      await sync;
      expect(_calls('payjoin_step'), stepsBefore);
      expect(find.text('The receiver added a coin'), findsOneWidget);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 700);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _drain(t);
    });

    testWidgets('an open session is offered on Compose', (t) async {
      _bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.proposalReady,
      );
      await _pump(t, _app());
      expect(find.text('A payjoin is under way'), findsOneWidget);
      // The same words as its row in Activity.
      expect(
        find.textContaining('waiting for your second signature'),
        findsOneWidget,
      );
      await t.tap(find.widgetWithText(SecondaryButton, 'Continue'));
      await _wait(t, 400);
      expect(find.text('The receiver added a coin'), findsOneWidget);
      await t.tap(find.widgetWithText(SecondaryButton, 'Send without payjoin'));
      await _wait(t, 600);
      await t.tap(find.widgetWithText(PrimaryButton, 'Done'));
      await _wait(t, 300);
      expect(find.text('A payjoin is under way'), findsNothing);
      await _drain(t);
    });
  });
}
