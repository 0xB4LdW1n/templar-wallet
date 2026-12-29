// The coin screen's keys (desktop): the arrows move a cursor across the
// coins — coin by coin, address by address on the wall — Space picks, F
// freezes or unfreezes, Enter opens the details, Esc lets the selection go.
// The keys are printed at the foot; a phone has none.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/wallet_bridge.dart';
import 'package:templar_wallet/features/utxos/coin_keys.dart';
import 'package:templar_wallet/features/utxos/models/utxo.dart';
import 'package:templar_wallet/features/utxos/utxo_screen.dart';
import 'package:templar_wallet/services/address_label_store.dart';
import 'package:templar_wallet/services/utxo_label_store.dart';
import 'package:templar_wallet/shared/widgets/utxo_details.dart';
import 'package:templar_wallet/shared/widgets/utxo_views.dart';
import 'package:templar_wallet/theme/app_layout.dart';

const _savings = 'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx';
const _exchange = 'tb1q9d4ywgfnd8h43da5tpcxcn6ajv590cg6d3tg6a';

Utxo _coin(String id, int sats, {String address = _savings}) => Utxo(
  outpoint: '${id * 64}:0',
  amount: sats,
  displayAmount: '$sats sats',
  confirmations: 6,
  state: UtxoState.available,
  ticker: 'BTC',
  address: address,
);

class _Bridge implements WalletBridge {
  final Set<String> frozen = {};
  final List<(List<String>, bool)> calls = [];

  @override
  Future<List<Utxo>> listUtxos(String walletId, String chain) async => [
    for (final u in [
      _coin('a', 90000),
      _coin('b', 30000),
      _coin('c', 20000, address: _exchange),
    ])
      frozen.contains(u.outpoint) ? u.copyWith(state: UtxoState.frozen) : u,
  ];

  @override
  Future<void> setUtxosFrozen({
    required String walletId,
    required String chain,
    required List<String> outpoints,
    required bool frozen,
  }) async {
    calls.add((outpoints, frozen));
    frozen ? this.frozen.addAll(outpoints) : this.frozen.removeAll(outpoints);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_Bridge> _open(
  WidgetTester t, {
  Size size = const Size(1400, 1000),
  _Bridge? with_,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final bridge = with_ ?? _Bridge();
  await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>(
      create: (_) =>
          AppState()..setActiveWallet('w1', name: 'W', type: 'Software'),
      child: MaterialApp(home: UtxoScreen(bridge: bridge)),
    ),
  );
  await t.pumpAndSettle();
  return bridge;
}

/// The amount of the coin under the cursor, or null.
int? _cursor(WidgetTester t) {
  for (final amount in [90000, 30000, 20000]) {
    final note = find.ancestor(
      of: find.text('$amount sats'),
      matching: find.byType(InkWell),
    );
    if (t
        .widgetList<InkWell>(note)
        .any((w) => w.focusNode?.hasPrimaryFocus ?? false)) {
      return amount;
    }
  }
  for (final row in t.widgetList<StackLedgerRow>(find.byType(StackLedgerRow))) {
    if (row.focusNode?.hasPrimaryFocus ?? false) return row.utxo.amount;
  }
  return null;
}

Future<void> _key(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AddressLabelStore.instance.debugReset();
  });

  testWidgets('the arrows walk the wall: coin by coin, address by address', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({utxoViewModePref: "notes"});
    await _open(t);
    expect(_cursor(t), isNull);

    await _key(t, LogicalKeyboardKey.arrowRight);
    expect(_cursor(t), 90000);
    await _key(t, LogicalKeyboardKey.arrowRight);
    expect(_cursor(t), 30000);
    // Down: the first coin of the next address.
    await _key(t, LogicalKeyboardKey.arrowDown);
    expect(_cursor(t), 20000);
    // Past the last coin the cursor stays.
    await _key(t, LogicalKeyboardKey.arrowRight);
    expect(_cursor(t), 20000);
    // Up: the first coin of the address above.
    await _key(t, LogicalKeyboardKey.arrowUp);
    expect(_cursor(t), 90000);
    await _key(t, LogicalKeyboardKey.arrowLeft);
    expect(_cursor(t), 90000);
  });

  testWidgets('Space picks, Esc lets the selection go', (t) async {
    await _open(t);
    await _key(t, LogicalKeyboardKey.arrowRight);
    await _key(t, LogicalKeyboardKey.space);
    expect(find.text('1 selected'), findsOneWidget);
    await _key(t, LogicalKeyboardKey.arrowRight);
    await _key(t, LogicalKeyboardKey.space);
    expect(find.text('2 selected'), findsOneWidget);
    // Space again puts the coin back.
    await _key(t, LogicalKeyboardKey.space);
    expect(find.text('1 selected'), findsOneWidget);

    await _key(t, LogicalKeyboardKey.escape);
    expect(find.textContaining('selected'), findsNothing);
  });

  testWidgets('Enter opens the details of the coin under the cursor', (
    t,
  ) async {
    await _open(t);
    await _key(t, LogicalKeyboardKey.arrowRight);
    await _key(t, LogicalKeyboardKey.enter);
    final dialog = t.widget<UtxoDetailsDialog>(find.byType(UtxoDetailsDialog));
    expect(dialog.utxo.amount, 90000);
    // Enter did not pick it.
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    expect(find.textContaining('selected'), findsNothing);
  });

  testWidgets('F freezes the coin under the cursor, and unfreezes it', (
    t,
  ) async {
    final bridge = await _open(t);
    await _key(t, LogicalKeyboardKey.arrowRight);
    await _key(t, LogicalKeyboardKey.keyF);
    expect(bridge.calls.single.$1, ['${'a' * 64}:0']);
    expect(bridge.calls.single.$2, isTrue);
    expect(find.text('Frozen'), findsOneWidget);

    // The cursor is still on it after the reload.
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(_cursor(t), 90000);
    await _key(t, LogicalKeyboardKey.keyF);
    expect(bridge.calls.last.$2, isFalse);
  });

  testWidgets('Space never picks a frozen coin into a consolidation', (
    t,
  ) async {
    // The 30000 coin is frozen.
    await _open(t, with_: _Bridge()..frozen.add('${'b' * 64}:0'));
    expect(find.text('Frozen'), findsOneWidget);

    await t.tap(find.text('90000 sats'));
    await t.tap(find.text('20000 sats'));
    await t.pumpAndSettle();
    await t.tap(find.text('Consolidate').last);
    await t.pumpAndSettle();
    expect(find.text('Review & consolidate'), findsOneWidget);

    // The frozen coin under the cursor (left of the 20000 clicked last):
    // Space is refused, and says why; the merge still counts two coins.
    await _key(t, LogicalKeyboardKey.arrowLeft);
    expect(_cursor(t), 30000);
    await _key(t, LogicalKeyboardKey.space);
    expect(
      find.textContaining('Frozen coins are not consolidated'),
      findsOneWidget,
    );
    expect(find.textContaining('2 coins · '), findsOneWidget);

    // Esc leaves the consolidation; the selection stays.
    await _key(t, LogicalKeyboardKey.escape);
    expect(find.text('Review & consolidate'), findsNothing);
    expect(find.text('2 selected'), findsOneWidget);
  });

  testWidgets('a key typed in a field is the field\'s', (t) async {
    final bridge = await _open(t);
    await t.tap(find.text('90000 sats'));
    await t.tap(find.text('20000 sats'));
    await t.pumpAndSettle();
    await t.tap(find.text('Consolidate').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Custom'));
    await t.pumpAndSettle();
    await t.tap(find.byType(TextField));
    await t.pumpAndSettle();
    await _key(t, LogicalKeyboardKey.keyF);
    await _key(t, LogicalKeyboardKey.space);
    expect(bridge.calls, isEmpty);
    expect(find.text('2 selected'), findsNothing); // the bar is the merge's
    expect(find.textContaining('2 coins · '), findsOneWidget);
  });

  testWidgets('the list: up and down move a row', (t) async {
    await _open(t);
    await t.tap(find.text('List'));
    await t.pumpAndSettle();
    await _key(t, LogicalKeyboardKey.arrowDown);
    expect(_cursor(t), 90000);
    await _key(t, LogicalKeyboardKey.arrowDown);
    expect(_cursor(t), 30000);
    await _key(t, LogicalKeyboardKey.arrowUp);
    expect(_cursor(t), 90000);
    await _key(t, LogicalKeyboardKey.space);
    expect(find.text('1 selected'), findsOneWidget);
  });

  testWidgets('the keys are printed at the foot on a desktop', (t) async {
    await _open(t);
    expect(find.byType(CoinKeysFoot), findsOneWidget);
    expect(find.text('pick'), findsOneWidget);
    expect(find.text('freeze'), findsOneWidget);
    expect(find.text('details'), findsOneWidget);
    // Esc is printed once there is something to let go.
    expect(find.text('Esc'), findsNothing);
    await t.tap(find.text('90000 sats'));
    await t.pumpAndSettle();
    expect(find.text('Esc'), findsOneWidget);
  });

  testWidgets('a phone keeps its touch: no keys printed', (t) async {
    AppLayout.debugMobileOverride = true;
    addTearDown(() => AppLayout.debugMobileOverride = null);
    await _open(t, size: const Size(411, 914));
    expect(find.byType(CoinKeysFoot), findsNothing);
  });
}
