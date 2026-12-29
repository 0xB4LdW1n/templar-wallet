// The selection as a counter: the coins picked on the coin screen are laid
// out as notes in miniature at the foot, with how many and what the ones a
// spend would take add up to. The sum counts to its new value; a frozen
// coin is shown, drained, and never enters it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/wallet_bridge.dart';
import 'package:templar_wallet/features/utxos/models/utxo.dart';
import 'package:templar_wallet/features/utxos/selection_counter.dart';
import 'package:templar_wallet/features/utxos/utxo_screen.dart';
import 'package:templar_wallet/services/address_label_store.dart';
import 'package:templar_wallet/services/utxo_label_store.dart';
import 'package:templar_wallet/shared/widgets/utxo_views.dart';
import 'package:templar_wallet/theme/app_layout.dart';

const _savings = 'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx';
const _exchange = 'tb1q9d4ywgfnd8h43da5tpcxcn6ajv590cg6d3tg6a';

Utxo _coin(
  String id,
  int sats, {
  String address = _savings,
  UtxoState state = UtxoState.available,
}) => Utxo(
  outpoint: '${id * 64}:0',
  amount: sats,
  displayAmount: '$sats sats',
  confirmations: 6,
  state: state,
  ticker: 'BTC',
  address: address,
);

class _Bridge implements WalletBridge {
  _Bridge(this.coins);

  final List<Utxo> coins;

  @override
  Future<List<Utxo>> listUtxos(String walletId, String chain) async => coins;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(
  WidgetTester t,
  List<Utxo> coins, {
  Size size = const Size(1400, 1000),
  bool reduced = false,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>(
      create: (_) =>
          AppState()..setActiveWallet('w1', name: 'W', type: 'Software'),
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: UtxoScreen(bridge: _Bridge(coins)),
      ),
    ),
  );
  await t.pumpAndSettle();
  // Exercise the eight-decimal BTC counter and its tween explicitly.
  if (find.text('BTC').evaluate().isNotEmpty) {
    await t.tap(find.text('BTC'));
    await t.pumpAndSettle();
  } else if (find.byTooltip('Change unit').evaluate().isNotEmpty) {
    await t.tap(find.byTooltip('Change unit'));
    await t.pumpAndSettle();
  }
}

/// The figure the counter prints: `0.00120000 BTC`.
String? _sum(WidgetTester t) {
  final texts = t
      .widgetList<Text>(
        find.descendant(
          of: find.byType(SelectionFigure),
          matching: find.textContaining(' BTC'),
        ),
      )
      .map((w) => w.data)
      .toList();
  return texts.isEmpty ? null : texts.single;
}

Finder get _counterNotes => find.descendant(
  of: find.byType(PickedNotes),
  matching: find.byType(MiniNote),
);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AddressLabelStore.instance.debugReset();
  });

  final coins = [
    _coin('a', 90000),
    _coin('b', 30000),
    _coin('c', 20000, address: _exchange),
  ];

  testWidgets('picked coins land in the counter as notes, with their sum', (
    t,
  ) async {
    await _open(t, coins);
    expect(find.byType(PickedNotes), findsNothing);

    await t.tap(find.text('90000 sats'));
    await t.pumpAndSettle();
    expect(_counterNotes, findsOneWidget);
    expect(find.text('1 selected'), findsOneWidget);
    expect(_sum(t), '0.00090000 BTC');

    await t.tap(find.text('20000 sats'));
    await t.pumpAndSettle();
    expect(_counterNotes, findsNWidgets(2));
    expect(find.text('2 selected'), findsOneWidget);
    expect(_sum(t), '0.00110000 BTC');

    // The newest pick stands last.
    final notes = t.widgetList<MiniNote>(_counterNotes).toList();
    final tiers = [
      utxoTierIn(coins[0], utxoAssetTotals(coins)),
      utxoTierIn(coins[2], utxoAssetTotals(coins)),
    ];
    expect(notes.map((n) => n.tier), tiers);

    // Put back: the note leaves and the sum follows.
    await t.tap(find.text('90000 sats'));
    await t.pumpAndSettle();
    expect(_counterNotes, findsOneWidget);
    expect(_sum(t), '0.00020000 BTC');
  });

  testWidgets('the sum counts from the old total to the new one', (t) async {
    await _open(t, coins);
    await t.tap(find.text('90000 sats'));
    await t.pumpAndSettle();
    expect(_sum(t), '0.00090000 BTC');

    await t.tap(find.text('30000 sats'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    // On its way: past the old figure, short of the new one, still eight
    // decimals.
    final mid = _sum(t)!;
    final value = double.parse(mid.split(' ').first);
    expect(value, greaterThan(0.0009));
    expect(value, lessThan(0.0012));
    expect(mid.split(' ').first.split('.').last, hasLength(8));

    await t.pumpAndSettle();
    expect(_sum(t), '0.00120000 BTC');
  });

  testWidgets('under reduced motion the sum stands at once', (t) async {
    await _open(t, coins, reduced: true);
    await t.tap(find.text('90000 sats'));
    await t.pumpAndSettle();
    await t.tap(find.text('30000 sats'));
    await t.pump();
    expect(_sum(t), '0.00120000 BTC');
  });

  testWidgets('a frozen coin is shown drained and never enters the sum', (
    t,
  ) async {
    await _open(t, [
      _coin('a', 90000),
      _coin('b', 30000, state: UtxoState.frozen),
    ]);
    await t.tap(find.text('90000 sats'));
    await t.pumpAndSettle();
    await t.tap(find.text('30000 sats'));
    await t.pumpAndSettle();

    expect(find.text('2 selected'), findsOneWidget);
    // Only the coin a spend would take is counted.
    expect(_sum(t), '0.00090000 BTC');
    expect(find.textContaining('1 frozen, not counted'), findsOneWidget);
    final notes = t.widgetList<MiniNote>(_counterNotes).toList();
    expect(notes.map((n) => n.drained), [false, true]);
  });

  testWidgets('a selection of frozen coins alone has no sum to spend', (
    t,
  ) async {
    await _open(t, [_coin('a', 90000, state: UtxoState.frozen)]);
    await t.tap(find.text('90000 sats'));
    await t.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(_sum(t), isNull);
    expect(find.textContaining('1 frozen, not counted'), findsOneWidget);
  });

  test('the counter adds what a spend would take, and nothing else', () {
    final count = SelectionCount([
      _coin('a', 1000),
      _coin('b', 2000, state: UtxoState.frozen),
      _coin('c', 4000).copyWith(reserved: true),
    ]);
    expect(count.sats, 1000);
    expect(count.leftOut, '1 frozen and 1 held by a payjoin, not counted');
    expect(SelectionCount([_coin('a', 5)]).leftOut, isNull);
  });

  group('the privacy line', () {
    const line =
        'These coins sit on 2 addresses; spending them together links them';

    testWidgets('shows at two addresses, not at one', (t) async {
      await _open(t, coins);
      // Two coins on the savings address: one address, no line.
      await t.tap(find.text('90000 sats'));
      await t.tap(find.text('30000 sats'));
      await t.pumpAndSettle();
      expect(find.byType(LinkedAddressesLine), findsOneWidget);
      expect(find.textContaining('spending them together'), findsNothing);

      // A coin on the exchange address joins them: the line, with the count.
      await t.tap(find.text('20000 sats'));
      await t.pumpAndSettle();
      expect(find.text(line), findsOneWidget);

      // Put back: one address again, and the line is gone.
      await t.tap(find.text('20000 sats'));
      await t.pumpAndSettle();
      expect(find.textContaining('spending them together'), findsNothing);
    });

    testWidgets('a frozen coin is not spent, so it links nothing', (t) async {
      await _open(t, [
        _coin('a', 90000),
        _coin('c', 20000, address: _exchange, state: UtxoState.frozen),
      ]);
      await t.tap(find.text('90000 sats'));
      await t.tap(find.text('20000 sats'));
      await t.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.textContaining('spending them together'), findsNothing);
    });

    testWidgets('the consolidation bar says it too', (t) async {
      await _open(t, coins);
      await t.tap(find.text('90000 sats'));
      await t.tap(find.text('20000 sats'));
      await t.pumpAndSettle();
      await t.tap(find.text('Consolidate').last);
      await t.pumpAndSettle();
      expect(find.text('Review & consolidate'), findsOneWidget);
      expect(find.text(line), findsOneWidget);
    });

    test('counts the addresses a spend would take coins from', () {
      expect(SelectionCount(coins).addresses, 2);
      expect(SelectionCount([coins[0], coins[1]]).addresses, 1);
      expect(linkedAddressesText(1), isNull);
      expect(linkedAddressesText(3), contains('3 addresses'));
    });
  });

  group('on a phone', () {
    setUp(() => AppLayout.debugMobileOverride = true);
    tearDown(() => AppLayout.debugMobileOverride = null);

    testWidgets(
      'the compact bar keeps the total and the summary explains linked addresses',
      (t) async {
        final semantics = t.ensureSemantics();
        await _open(t, coins, size: const Size(411, 914));
        await t.tap(find.text('90000 sats'));
        await t.pumpAndSettle();
        expect(_counterNotes, findsNothing);
        expect(find.text('1 selected'), findsOneWidget);
        expect(_sum(t), '0.00090000 BTC');
        expect(find.textContaining('spending them together'), findsNothing);
        // A coin of the other address: the same line as on the desktop.
        await t.tap(find.text('20000 sats'));
        await t.pumpAndSettle();
        await t.tap(find.text('Summary'));
        await t.pumpAndSettle();
        expect(find.textContaining('sit on 2 addresses'), findsOneWidget);
        expect(t.takeException(), isNull);
        semantics.dispose();
      },
    );
  });
}
