// Payjoin in Activity: the word on a payjoin's row, a Payjoin section in its
// detail from the engine's session, Speed up by a child only (CPFP) and no
// Cancel; a payment sent without payjoin says so only in its detail.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/history/history_screen.dart';
import 'package:templar_wallet/features/history/models/fee_bump_preview.dart';
import 'package:templar_wallet/features/history/speed_up_button.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';

/// Records what the fee-bump dialog asks the engine for.
class _BumpBridge extends MockWalletBridge {
  final asked = <(String, String)>[];

  @override
  Future<FeeBumpPreview> previewFeeBump({
    required String walletId,
    required String txid,
    required String action,
    required String method,
    required double feeRate,
  }) {
    asked.add((action, method));
    return super.previewFeeBump(
      walletId: walletId,
      txid: txid,
      action: action,
      method: method,
      feeRate: feeRate,
    );
  }
}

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

  testWidgets('a payjoin: the word on its row, Speed up (by a child) but no '
      'Cancel, and its section in the detail', (t) async {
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
    // The Payjoin mark is a placeholder in the line's text.
    expect(line, endsWith('Pending · \uFFFCPayjoin'));
    // The engine answers no RBF and no Cancel on a payjoin (it also spends
    // the receiver's coin), a child (CPFP) when its change can pay for
    // one; the row follows its flags.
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
    expect(t.widget<SpeedUpButton>(speedUp).onPressed, isNotNull);
    expect(
      find
          .ancestor(of: speedUp, matching: find.byType(Tooltip))
          .evaluate()
          .map((e) => (e.widget as Tooltip).message),
      contains('A child transaction pays the fee for both (CPFP)'),
    );
    final cancel = find.descendant(
      of: row,
      matching: find.widgetWithText(GhostButton, 'Cancel'),
    );
    expect(t.widget<GhostButton>(cancel).onPressed, isNull);
    expect(
      find
          .ancestor(of: cancel, matching: find.byType(Tooltip))
          .evaluate()
          .map((e) => (e.widget as Tooltip).message),
      contains(
        'A payjoin cannot be cancelled: it also spends the receiver\'s coin',
      ),
    );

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
    // The detail offers the same Speed up.
    expect(
      find.descendant(
        of: find.byType(AppDialog),
        matching: find.byType(SpeedUpButton),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Speed up on a payjoin goes the CPFP way: no RBF offered, the '
      'engine asked for a child', (t) async {
    final bridge = _BumpBridge();
    bridge.seedPayjoinSession(
      walletId: 'wallet-1',
      state: PayjoinState.completed,
    );
    final txid = await _txidOf(t, bridge);
    await _pump(t, bridge);
    final row = find.ancestor(
      of: _rowOf(txid),
      matching: find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_TxRow',
      ),
    );
    await t.tap(find.descendant(of: row, matching: find.byType(SpeedUpButton)));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('RBF'), findsNothing);
    await t.tap(find.widgetWithText(PrimaryButton, 'Preview fee bump'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(bridge.asked, [('speed_up', 'cpfp')]);
    expect(find.text('CPFP'), findsOneWidget);
    await t.tap(find.widgetWithText(GhostButton, 'Back'));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  });

  test(
    'the mock refuses RBF and Cancel on a payjoin, as the engine does',
    () async {
      final bridge = MockWalletBridge();
      bridge.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.completed,
      );
      final txid = (await bridge.payjoinList('wallet-1')).single.txid!;
      for (final (action, method) in [
        ('speed_up', 'rbf'),
        ('cancel', 'auto'),
      ]) {
        await expectLater(
          bridge.previewFeeBump(
            walletId: 'wallet-1',
            txid: txid,
            action: action,
            method: method,
            feeRate: 8,
          ),
          throwsA(
            predicate((e) => '$e'.contains('only a child transaction (CPFP)')),
          ),
        );
      }
      final auto = await bridge.previewFeeBump(
        walletId: 'wallet-1',
        txid: txid,
        action: 'speed_up',
        method: 'auto',
        feeRate: 8,
      );
      expect(auto.method, 'cpfp');
    },
  );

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
