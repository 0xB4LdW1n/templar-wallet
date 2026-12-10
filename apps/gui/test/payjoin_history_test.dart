// Payjoin in Activity: the word on a payjoin's row, a Payjoin section in its
// detail from the engine's session, no Speed up or Cancel on it; a payment
// sent without payjoin says so only in its detail.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/history/history_screen.dart';
import 'package:templar_wallet/features/history/speed_up_button.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';

Widget _screen(MockWalletBridge bridge) => ChangeNotifierProvider<AppState>(
  create: (_) =>
      AppState()..setActiveWallet('wallet-1', name: 'Test', type: 'Standard'),
  child: MaterialApp(home: HistoryScreen(bridge: bridge)),
);

Future<void> _pump(WidgetTester t, MockWalletBridge bridge) async {
  t.view.physicalSize = const Size(1280, 4000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(_screen(bridge));
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<String> _txidOf(WidgetTester t, MockWalletBridge bridge) async {
  final sessions = await t.runAsync(() => bridge.payjoinList('wallet-1'));
  return sessions!.single.txid!;
}

/// The row whose facts line shows [txid] (short form).
Finder _rowOf(String txid) => find.textContaining(
  '${txid.substring(0, 6)}…${txid.substring(txid.length - 6)}',
  findRichText: true,
);

Future<void> _open(WidgetTester t, Finder row) async {
  await t.tap(row);
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a payjoin: the word on its row, no Speed up, and its section '
      'in the detail', (t) async {
    final bridge = MockWalletBridge();
    bridge.seedPayjoinSession(
      walletId: 'wallet-1',
      state: PayjoinState.completed,
    );
    final txid = await _txidOf(t, bridge);
    await _pump(t, bridge);

    final facts = _rowOf(txid);
    expect(facts, findsOneWidget);
    final line = t.widget<RichText>(facts).text.toPlainText();
    expect(line, endsWith('Pending · Payjoin'));
    // Pending, yet no fee bump: the engine answers none on a payjoin (the
    // receiver signed a coin into it), and the row follows its flags.
    final row = find.ancestor(
      of: facts,
      matching: find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_TxRow',
      ),
    );
    final speedUp = find.descendant(
      of: row,
      matching: find.byType(SpeedUpButton),
    );
    expect(speedUp, findsOneWidget);
    expect(t.widget<SpeedUpButton>(speedUp).onPressed, isNull);
    final cancel = find.descendant(
      of: row,
      matching: find.widgetWithText(GhostButton, 'Cancel'),
    );
    expect(cancel, findsOneWidget);
    expect(t.widget<GhostButton>(cancel).onPressed, isNull);

    await _open(t, facts);
    expect(find.text('Payjoin'), findsOneWidget);
    expect(
      find.text('The receiver added one of their coins to this payment.'),
      findsOneWidget,
    );
    expect(find.text('Receiver\'s coin'), findsOneWidget);
    // 3 sat/vB: 450 sats as first signed, 654 as it went out.
    expect(find.text('+204 sats · 450 → 654 sats'), findsOneWidget);
    expect(
      find.text('As you signed it first · never broadcast'),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AppDialog),
        matching: find.text('Speed up'),
      ),
      findsNothing,
    );
  });

  testWidgets('sent without payjoin: a plain row, the reason in the detail', (
    t,
  ) async {
    final bridge = MockWalletBridge();
    bridge.seedPayjoinSession(
      walletId: 'wallet-1',
      state: PayjoinState.fallback,
      reason: 'the receiver refused the payment',
    );
    final txid = await _txidOf(t, bridge);
    await _pump(t, bridge);

    final facts = _rowOf(txid);
    expect(facts, findsOneWidget);
    expect(
      t.widget<RichText>(facts).text.toPlainText(),
      isNot(contains('Payjoin')),
    );

    await _open(t, facts);
    expect(find.text('Sent without payjoin'), findsOneWidget);
    expect(find.text('The receiver refused the payment'), findsOneWidget);
    expect(find.textContaining('never broadcast'), findsNothing);
  });

  testWidgets('sent without payjoin by the user\'s choice: the detail says '
      'so (reason_code user)', (t) async {
    final bridge = MockWalletBridge();
    bridge.seedPayjoinSession(
      walletId: 'wallet-1',
      state: PayjoinState.fallback,
      reasonCode: 'user',
    );
    final txid = await _txidOf(t, bridge);
    await _pump(t, bridge);
    await _open(t, _rowOf(txid));
    expect(find.text('Sent without payjoin'), findsOneWidget);
    expect(find.text('You chose to send it without payjoin'), findsOneWidget);
  });
}
