// The notes wall keeps every coin in the tray of the address it sits on:
// the address is the parent, the notes are what is in it. Two coins on one
// address share a tray — the fact a list of outpoints never shows — and an
// address carries the label Receive gave it, here as there. Each address is
// a card of its own, and an address is grey until the user colours it.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/wallet_bridge.dart';
import 'package:templar_wallet/features/utxos/models/utxo.dart';
import 'package:templar_wallet/features/utxos/utxo_screen.dart';
import 'package:templar_wallet/features/utxos/models/pending_consolidation.dart';
import 'package:templar_wallet/services/pending_consolidation_store.dart';
import 'package:templar_wallet/features/utxos/utxo_wall.dart';
import 'package:templar_wallet/services/address_label_store.dart';
import 'package:templar_wallet/services/utxo_label_store.dart';
import 'package:templar_wallet/shared/widgets/address_tag.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/shared/widgets/live_edge.dart';
import 'package:templar_wallet/shared/widgets/utxo_views.dart';
import 'package:templar_wallet/theme/app_scheme.dart';
import 'package:templar_wallet/theme/app_colors.dart';
import 'package:templar_wallet/theme/app_spacing.dart';

const _savings = 'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx';
const _exchange = 'tb1q9d4ywgfnd8h43da5tpcxcn6ajv590cg6d3tg6a';

Utxo _coin(
  String id,
  int sats, {
  String? address,
  UtxoState state = UtxoState.available,
}) => Utxo(
  outpoint: '${id * 64}:0',
  amount: sats,
  displayAmount: '$sats sats',
  confirmations: state == UtxoState.unconfirmed ? 0 : 6,
  state: state,
  ticker: 'BTC',
  address: address,
);

/// Two coins on the savings address, one settled and one arriving on the
/// exchange address.
final _coins = [
  _coin('a', 30000, address: _savings),
  _coin('b', 90000, address: _savings),
  _coin('c', 20000, address: _exchange),
  _coin('d', 5000, address: _exchange, state: UtxoState.unconfirmed),
];

class _Bridge implements WalletBridge {
  /// How many times the coins were read.
  int reads = 0;

  @override
  Future<List<Utxo>> listUtxos(String walletId, String chain) async {
    reads++;
    return _coins;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _screen({_Bridge? bridge, AppState? state}) =>
    ChangeNotifierProvider<AppState>.value(
      value:
          state ??
          (AppState()..setActiveWallet('w1', name: 'W', type: 'Software')),
      child: MaterialApp(home: UtxoScreen(bridge: bridge ?? _Bridge())),
    );

/// One coin of the set is still arriving, and its note's spinner is live: the
/// tree never settles. A few frames across the longest transition is enough.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(
  WidgetTester t, {
  _Bridge? bridge,
  AppState? state,
  Size size = const Size(1400, 1000),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  // The coin-label store reads a real file, which only completes outside
  // the test's fake clock.
  await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
  await t.pumpWidget(_screen(bridge: bridge, state: state));
  await _settle(t);
}

// The manual Send picker still uses the shared address trays.
Future<void> _openTrays(WidgetTester t) async {
  t.view.physicalSize = const Size(1400, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await AddressLabelStore.instance.load();
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>(
      create: (_) => AppState(),
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: UtxoPicker(
              utxos: _coins,
              initialNotes: true,
              maxHeight: double.infinity,
              onToggle: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(t);
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AddressLabelStore.instance.debugReset();
  });

  testWidgets(
    'unlabelled addresses keep a distinct identity and connected notes at desktop width',
    (t) async {
      await _open(t, size: const Size(1624, 904));
      expect(find.byType(StackLedgerRow), findsNWidgets(4));
      await t.tap(find.text('Notes'));
      await _settle(t);
      expect(find.text('Address 1'), findsNWidgets(2));
      expect(find.text('Address 2'), findsOneWidget);
      expect(find.byTooltip('Copy address'), findsOneWidget);
      final notes = find.byType(NoteWatermark);
      expect(notes, findsNWidgets(2));
      final first = t.getRect(notes.first);
      final second = t.getRect(notes.last);
      expect(first.width, greaterThan(second.width));
      expect(first.height, greaterThan(130));
      expect(first.bottom, lessThan(second.top));
      await t.tap(find.text('90000 sats'));
      await _settle(t);
      expect(find.text('90,000 sat'), findsOneWidget);
      await t.tap(find.text('Summary'));
      await _settle(t);
      expect(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.text('90,000 sat'),
        ),
        findsNWidgets(2),
      );
      await t.tap(find.text('Back'));
      await _settle(t);
      await t.tap(find.text('Address 2'));
      await _settle(t);
      expect(find.text('Address 2'), findsNWidgets(2));
      expect(find.textContaining('· Pending'), findsOneWidget);
      expect(
        t.widget<NoteWatermark>(notes.first).color,
        isNot(t.widget<NoteWatermark>(notes.last).color),
      );
    },
  );

  for (final same in [true, false]) {
    testWidgets(
      'pending result is a normal note at its own address (same: $same)',
      (t) async {
        final dest = same ? _savings : 'tb1q2newaddress5r3zarvary0c5xw7kxpjzsx';
        final p = PendingConsolidation(
          txid: 'f' * 64,
          walletId: 'w1',
          chain: 'BTC',
          inputs: [_coins[0].outpoint, _coins[2].outpoint],
          amount: 49655,
          address: dest,
          displayAmount: '0.00049655 BTC',
          ticker: 'BTC',
          startedAt: DateTime.now(),
        );
        await PendingConsolidationStore.instance.add(p);
        await _open(t);
        final rows = t
            .widgetList<StackLedgerRow>(find.byType(StackLedgerRow))
            .toList();
        expect(rows.length, 3);
        expect(rows.first.utxo.amount, 90000);
        expect(rows.where((r) => r.utxo.address == dest).length, same ? 2 : 1);
        expect(find.text('Consolidating'), findsOneWidget);
        await t.tap(find.text('Notes'));
        await _settle(t);
        await t.tap(find.text(shortCoinAddress(dest)).first);
        await _settle(t);
        expect(find.byType(NoteWatermark), findsNWidgets(same ? 2 : 1));
        expect(find.text('Consolidating'), findsOneWidget);
        if (same) {
          expect(
            t.getTopLeft(find.text('Consolidating')).dy,
            greaterThan(t.getTopLeft(find.text('90000 sats')).dy),
          );
        }
        await t.tap(find.byTooltip('Select visible coins'));
        await _settle(t);
        expect(find.text('1 selected'), same ? findsOneWidget : findsNothing);
        await t.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  group('groupCoinsByAddress', () {
    test('one group per address, the fullest first', () {
      final groups = groupCoinsByAddress(_coins);
      expect(groups.map((g) => g.address), [_savings, _exchange]);
      expect(groups.first.total, 120000);
      expect(groups.last.total, 25000);
    });

    test('inside a group: settled coins by size, then what is arriving', () {
      final groups = groupCoinsByAddress(_coins);
      // Savings: 90000 (index 1) before 30000 (index 0).
      expect(groups.first.indices, [1, 0]);
      // Exchange: the settled 20000 before the pending 5000.
      expect(groups.last.indices, [2, 3]);
    });

    test(
      'coins the engine named no address for share a group of their own',
      () {
        final groups = groupCoinsByAddress([
          _coin('a', 1000),
          _coin('b', 5000, address: _savings),
          _coin('c', 2000, address: ''),
        ]);
        expect(groups.map((g) => g.address), [_savings, null]);
        expect(groups.last.indices, [2, 0]);
      },
    );
  });

  group('send picker trays', () {
    testWidgets('every address is a card, and coins on one address share it', (
      t,
    ) async {
      await _openTrays(t);
      expect(find.byType(AddressTray), findsNWidgets(2));
      // Three settled coins are banknotes; the one arriving is provisional.
      expect(find.byType(UtxoBanknote), findsNWidgets(3));
      expect(find.byType(PendingCoinNote), findsOneWidget);
      // A card says how many coins it holds and what they add up to.
      expect(find.text('2 coins'), findsNWidgets(2));
      expect(find.text('0.00120000 BTC'), findsOneWidget);
      expect(find.text('0.00025000 BTC'), findsOneWidget);
      // Each tray is named by its address until the user names it.
      expect(find.text(shortCoinAddress(_savings)), findsOneWidget);
      expect(find.text(shortCoinAddress(_exchange)), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('both notes of an address sit inside its card', (t) async {
      await _openTrays(t);
      final tray = find.ancestor(
        of: find.text('0.00120000 BTC'),
        matching: find.byType(AddressTray),
      );
      expect(
        find.descendant(of: tray, matching: find.byType(UtxoBanknote)),
        findsNWidgets(2),
      );
      // The bigger coin's note is the longer one: same height, more paper.
      final notes = t
          .widgetList<UtxoBanknote>(
            find.descendant(of: tray, matching: find.byType(UtxoBanknote)),
          )
          .toList();
      expect(notes.first.utxo.amount, 90000);
      expect(
        notes.first.tier.size.width,
        greaterThan(notes.last.tier.size.width),
      );
      expect(notes.first.tier.size.height, notes.last.tier.size.height);
    });

    testWidgets('a tray is named by the label Receive gave its address', (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({
        'address_labels_v1': json.encode({_savings: 'Savings'}),
      });
      await _openTrays(t);
      expect(find.textContaining('Savings'), findsOneWidget);
      // The address stays beside its name.
      expect(find.textContaining(shortCoinAddress(_savings)), findsOneWidget);
    });

    testWidgets('the card labels its address from its head', (t) async {
      await _openTrays(t);
      final tray = find.ancestor(
        of: find.text('0.00120000 BTC'),
        matching: find.byType(AddressTray),
      );
      // The head's controls come with the pointer.
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(tray));
      await _settle(t);

      await t.tap(
        find.descendant(of: tray, matching: find.byIcon(Icons.label_outlined)),
      );
      await _settle(t);
      await t.enterText(find.byType(TextField), 'Rent');
      await t.tap(find.text('Save'));
      await _settle(t);

      expect(AddressLabelStore.instance.labelFor(_savings), 'Rent');
      expect(find.textContaining('Rent'), findsOneWidget);
      // Labelling an address picks no coin.
      expect(find.textContaining('selected'), findsNothing);
    });
  });

  group('the card of an address', () {
    testWidgets('its label is a tag in the colour the user picked, and its '
        'swatch wears it', (t) async {
      SharedPreferences.setMockInitialValues({
        'address_labels_v1': json.encode({_savings: 'Savings'}),
        'address_label_hues_v1': json.encode({_savings: 3}),
      });
      await _openTrays(t);
      final s = AppScheme.of(t.element(find.byType(UtxoPicker)));
      final hue = tagHue(s, 3);

      final tray = find.ancestor(
        of: find.text('Savings'),
        matching: find.byType(AddressTray),
      );
      final tag = t.widget<AddressTag>(
        find.descendant(of: tray, matching: find.byType(AddressTag)),
      );
      expect(tag.label, 'Savings');
      expect(tag.hue, hue);
      final swatch = t.widget<AddressSwatch>(
        find.descendant(of: tray, matching: find.byType(AddressSwatch)),
      );
      expect(swatch.hue, hue);
    });

    testWidgets('an address nobody coloured is red, labelled or not', (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({
        'address_labels_v1': json.encode({_savings: 'Savings'}),
      });
      await _openTrays(t);
      final s = AppScheme.of(t.element(find.byType(UtxoPicker)));
      final red = tagHue(s, AddressLabelStore.defaultHue);
      expect(red, AppColors.accentDefault);
      for (final tray in t.widgetList<AddressTray>(find.byType(AddressTray))) {
        final swatch = t.widget<AddressSwatch>(
          find.descendant(
            of: find.byWidget(tray),
            matching: find.byType(AddressSwatch),
          ),
        );
        expect(swatch.hue, red);
      }
      // The label is a red tag; the unlabelled address is printed as it is.
      expect(t.widget<AddressTag>(find.byType(AddressTag)).hue, red);
      expect(find.text(shortCoinAddress(_exchange)), findsOneWidget);
    });

    testWidgets('every address is a card of the kit: panel, hairline, no '
        'colour of its own', (t) async {
      await _openTrays(t);
      final s = AppScheme.of(t.element(find.byType(UtxoPicker)));
      expect(find.byType(AddressCards), findsOneWidget);
      for (final tray in t.widgetList<AddressTray>(find.byType(AddressTray))) {
        final card =
            t
                    .widget<Container>(
                      find
                          .descendant(
                            of: find.byWidget(tray),
                            matching: find.byType(Container),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration;
        expect(card.color, s.panel);
        expect((card.border! as Border).top.color, s.edge);
        expect(card.borderRadius, BorderRadius.circular(AppSpacing.radiusLg));
        // No coloured spine or band: nothing solid in the card.
        expect(
          find.descendant(
            of: find.byWidget(tray),
            matching: find.byType(ColoredBox),
          ),
          findsNothing,
        );
      }
    });

    testWidgets('the cards stack: one width, the addresses and the first '
        'notes on one line', (t) async {
      await _openTrays(t);
      final trays = t
          .widgetList<AddressTray>(find.byType(AddressTray))
          .map(find.byWidget)
          .toList();
      expect(trays, hasLength(2));
      // Every card is the page's whole width, one under the other, apart.
      expect(trays.map((f) => t.getSize(f).width).toSet(), hasLength(1));
      expect(trays.map((f) => t.getTopLeft(f).dx).toSet(), hasLength(1));
      expect(
        t.getTopLeft(trays.last).dy,
        greaterThanOrEqualTo(
          t.getBottomLeft(trays.first).dy + AddressCards.gap,
        ),
      );
      // The addresses start on one line, and so do the first notes.
      final names = [
        _savings,
        _exchange,
      ].map((a) => t.getTopLeft(find.text(shortCoinAddress(a))).dx);
      expect(names.toSet(), hasLength(1));
      final firstNotes = trays.map(
        (f) => t
            .getTopLeft(
              find.descendant(of: f, matching: find.byType(UtxoBanknote)).first,
            )
            .dx,
      );
      expect(firstNotes.toSet(), hasLength(1));
    });

    test('a note\'s seal stands clear of its figures', () {
      for (final tier in BanknoteTier.values) {
        final width = tier.size.width;
        final column = NoteFace.columnOf(width, min: tier.column);
        final seal = NoteFace.sealOf(width, min: tier.column);
        // Edge, inset, the writing, a gap, the seal, its inset from the
        // frame and the frame's from the edge: never more than the paper.
        expect(1 + NoteFace.inset + column, lessThan(width));
        expect(
          1 +
              NoteFace.inset +
              column +
              NoteFace.gap +
              seal +
              2 * NoteFace.frame,
          lessThanOrEqualTo(width),
        );
        // Every note carries one, and a longer note never a smaller one.
        expect(seal, greaterThanOrEqualTo(32));
        expect(seal, lessThanOrEqualTo(NoteFace.sealMax));
      }
      final seals = [
        for (final tier in BanknoteTier.values)
          NoteFace.sealOf(tier.size.width, min: tier.column),
      ];
      expect(seals, [...seals]..sort());
    });

    testWidgets('a coin on its way is a grey note with a running edge', (
      t,
    ) async {
      await _openTrays(t);
      final note = find.byType(ProvisionalNote);
      expect(note, findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Waiting for confirmation'), findsOneWidget);
      final edge = t.widget<LiveEdge>(
        find.descendant(of: note, matching: find.byType(LiveEdge)),
      );
      expect(edge.mode, LiveEdgeMode.working);
      final s = AppScheme.of(t.element(note));
      final paper = t
          .widgetList<Container>(
            find.descendant(of: note, matching: find.byType(Container)),
          )
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .first;
      // Drained to iron: the raised grey, not a tier's hue.
      expect(paper.color, s.panelInset);
    });
  });

  group('after a sync', () {
    testWidgets('the coins are read again, and a selection survives it', (
      t,
    ) async {
      final bridge = _Bridge();
      final state = AppState()
        ..setActiveWallet('w1', name: 'W', type: 'Software');
      await _open(t, bridge: bridge, state: state);
      expect(bridge.reads, 1);

      // Pick the 90,000 sat coin, then a sync finishes.
      await t.tap(find.text('90000 sats'));
      await _settle(t);
      expect(find.textContaining('1 selected'), findsWidgets);

      state.bumpSync();
      await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
      await _settle(t);

      expect(bridge.reads, 2);
      expect(find.textContaining('1 selected'), findsWidgets);
    });
  });

  group('on a phone', () {
    setUp(() => AppLayout.debugMobileOverride = true);
    tearDown(() => AppLayout.debugMobileOverride = null);

    testWidgets(
      'list, address picker and notes share a selection on a small phone',
      (t) async {
        SharedPreferences.setMockInitialValues({
          'address_labels_v1': json.encode({_savings: 'Savings'}),
        });
        await _open(t, size: const Size(320, 568));
        expect(find.byType(NoteWatermark), findsNothing);
        await t.tap(find.text('30000 sats'));
        await _settle(t);
        await t.tap(find.text('All addresses'));
        await _settle(t);
        expect(find.text('Choose address'), findsOneWidget);
        await t.tap(find.text('Savings').last);
        await _settle(t);
        expect(find.text('20000 sats'), findsNothing);
        await t.tap(find.text('Notes'));
        await _settle(t);
        expect(find.byType(NoteWatermark), findsNWidgets(2));
        await t.tap(find.byTooltip('Next address'));
        await _settle(t);
        expect(find.text('20000 sats'), findsOneWidget);
        await t.tap(find.byTooltip('Previous address'));
        await _settle(t);
        await t.drag(find.text('90000 sats'), const Offset(-160, 0));
        await _settle(t);
        expect(find.text('20000 sats'), findsOneWidget);
        expect(find.text('1 selected'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets('address details open the address label prompt', (t) async {
      await _open(t, size: const Size(411, 810));
      await t.tap(find.text('All addresses'));
      await _settle(t);
      await t.tap(find.byTooltip('Address details').last);
      await _settle(t);
      await t.tap(find.text('Label address'));
      await _settle(t);
      await t.enterText(find.byType(TextField), 'Exchange');
      await t.tap(find.text('Save'));
      await _settle(t);

      expect(AddressLabelStore.instance.labelFor(_exchange), 'Exchange');
      expect(find.text('Exchange'), findsNWidgets(2));
    });
  });

  group('the list', () {
    testWidgets(
      'address filters, select visible and summary remove preserve other groups',
      (t) async {
        await _open(t);
        await t.tap(find.text(shortCoinAddress(_savings)).first);
        await _settle(t);
        expect(find.byType(StackLedgerRow), findsNWidgets(2));
        await t.tap(find.byTooltip('Select visible coins'));
        await _settle(t);
        await t.tap(find.text(shortCoinAddress(_exchange)).first);
        await _settle(t);
        await t.tap(find.byTooltip('Select visible coins'));
        await _settle(t);
        expect(find.text('3 selected'), findsOneWidget);
        await t.tap(find.text('Summary'));
        await _settle(t);
        expect(find.text('Selection summary'), findsOneWidget);
        expect(find.byTooltip('Remove coin'), findsNWidgets(3));
        await t.tap(find.byTooltip('Remove coin').last);
        await _settle(t);
        await t.tap(find.text('Back'));
        await _settle(t);
        expect(find.text('2 selected'), findsOneWidget);
        await t.tap(find.text('Summary'));
        await _settle(t);
        await t.tap(find.text('Consolidate').last);
        await _settle(t);
        expect(find.text('Review & consolidate'), findsOneWidget);
      },
    );

    testWidgets('privacy masks stack values, lengths and summary totals', (
      t,
    ) async {
      final app = AppState()
        ..setActiveWallet('w1', name: 'W', type: 'Software');
      await _open(t, state: app);
      await t.tap(find.text('90000 sats'));
      await _settle(t);
      await t.tap(find.text('Notes'));
      await _settle(t);
      await app.setBalancesHidden(true);
      await _settle(t);
      expect(find.text('90000 sats'), findsNothing);
      expect(find.textContaining('0.00120000 BTC'), findsNothing);
      final sizes = t
          .widgetList<NoteWatermark>(find.byType(NoteWatermark))
          .map(
            (seal) => t
                .getSize(
                  find
                      .ancestor(
                        of: find.byWidget(seal),
                        matching: find.byType(InkWell),
                      )
                      .first,
                )
                .width,
          );
      expect(sizes.toSet(), hasLength(1));
      await t.tap(find.text('Summary'));
      await _settle(t);
      expect(find.text('Selection summary'), findsOneWidget);
      expect(find.text('90000 sats'), findsNothing);
      expect(find.textContaining('0.00090000 BTC'), findsNothing);
    });

    testWidgets('a narrow desktop keeps the summary usable', (t) async {
      await _open(t, size: const Size(760, 640));
      await t.tap(find.text('30000 sats'));
      await _settle(t);
      await t.ensureVisible(find.text('20000 sats'));
      await _settle(t);
      await t.tap(find.text('20000 sats'));
      await _settle(t);
      await t.tap(find.text('Summary'));
      await _settle(t);
      expect(find.text('Continue to send').hitTestable(), findsOneWidget);
      await t.tap(find.text('Back'));
      await _settle(t);
      await t.tap(find.text('Notes'));
      await _settle(t);
      expect(find.byType(NoteWatermark), findsNWidgets(2));
      expect(t.takeException(), isNull);
    });

    testWidgets('names each coin\'s address and sorts coins by it', (t) async {
      SharedPreferences.setMockInitialValues({
        'address_labels_v1': json.encode({_exchange: 'Exchange'}),
      });
      await _open(t);
      await t.tap(find.text('List'));
      await _settle(t);

      // The label over the address, once per coin on it.
      final table = find.byType(CoinListCard);
      expect(
        find.descendant(of: table, matching: find.text('Exchange')),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: table,
          matching: find.text(shortCoinAddress(_savings)),
        ),
        findsNWidgets(2),
      );

      // Sorting by address brings a named address's coins together, first.
      await t.tap(find.text('Address'));
      await _settle(t);
      await t.tap(find.text('Address'));
      await _settle(t);
      final rows = t
          .widgetList<StackLedgerRow>(find.byType(StackLedgerRow))
          .toList();
      // The named address comes first. Pending coins stay at the bottom.
      expect(rows.map((r) => r.utxo.amount), [20000, 90000, 30000, 5000]);
    });
  });
}
