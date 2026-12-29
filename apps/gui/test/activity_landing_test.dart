// A payment the user watched confirm: its breathing edge closes in green,
// once, where the row stood, and the row then settles into its day group.
// Never on opening the page, never on a rebuild, never for a row that was
// confirmed already, and not at all under reduced motion. And the ring of
// six that says how deep a transaction sits: one sixth a block, one to five,
// only from the engine's own count.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/history/activity_rows.dart';
import 'package:templar_wallet/features/history/confirmation_arc.dart';
import 'package:templar_wallet/features/history/history_screen.dart';
import 'package:templar_wallet/features/history/landing.dart';
import 'package:templar_wallet/features/history/models/activity_entry.dart';
import 'package:templar_wallet/features/history/models/transaction.dart';
import 'package:templar_wallet/features/peg/models/peg_models.dart';
import 'package:templar_wallet/shared/widgets/live_edge.dart';
import 'package:templar_wallet/theme/app_scheme.dart';

final _rent = 'a1a1a1${'0' * 52}b2b2b2';

/// The payment the tests watch, named "Rent" so its row is found by title.
Transaction _payment(
  int confirmations, {
  String? txid,
  String? note,
  bool payjoin = false,
}) => Transaction(
  txid: txid ?? _rent,
  payjoin: payjoin,
  direction: TxDirection.incoming,
  chain: TxChain.bitcoin,
  amount: '+0.00250000 BTC',
  ticker: 'BTC',
  // Unconfirmed: no block time (the engine reports 0).
  timestamp: confirmations == 0
      ? DateTime.fromMillisecondsSinceEpoch(0)
      : DateTime.now(),
  confirmations: confirmations,
  note: note ?? 'Rent',
);

Widget _app(
  AppState state,
  MockWalletBridge bridge, {
  bool reduced = false,
  Key? key,
}) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
      child: child!,
    ),
    home: HistoryScreen(key: key, bridge: bridge),
  ),
);

AppState _state() =>
    AppState()..setActiveWallet('w1', name: 'Wallet', type: 'Software');

Future<void> _open(WidgetTester t, Widget app) async {
  t.view.physicalSize = const Size(1400, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(app);
  // The mock answers after 400 ms.
  await t.pump(const Duration(milliseconds: 500));
  await t.pumpAndSettle();
}

/// A sync finishes: the screen reads the timeline again.
Future<void> _sync(WidgetTester t, AppState state) async {
  state.bumpSync();
  await t.pump();
  await t.pump(const Duration(milliseconds: 450));
  await t.pump();
}

final _closingEdge = find.byWidgetPredicate(
  (w) => w is LiveEdge && w.mode == LiveEdgeMode.done,
);

Finder _rowOf(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byWidgetPredicate((w) => w is PendingEdge || w is SettleIn),
);

double _top(WidgetTester t, Finder f) => t.getTopLeft(f.first).dy;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final payjoin in [false, true]) {
    testWidgets(
      'Activity syncs a pending receipt (payjoin=$payjoin) and stops after confirmation',
      (t) async {
        final state = _state();
        final bridge = MockWalletBridge()
          ..debugExtraActivity = [_payment(0, payjoin: payjoin)];
        await _open(t, _app(state, bridge, reduced: true));
        await t.pump(const Duration(seconds: 2));
        await t.pump(const Duration(seconds: 3));
        await t.pump(const Duration(seconds: 1));
        await t.pumpAndSettle();
        expect(bridge.syncCount, 1);
        expect(
          state.cachedTransactions!
              .firstWhere((tx) => tx.txid == _rent)
              .confirmations,
          0,
        );
        bridge.debugExtraActivity = [_payment(1, payjoin: payjoin)];
        await t.pump(const Duration(minutes: 1));
        await t.pump(const Duration(seconds: 3));
        await t.pump(const Duration(seconds: 1));
        await t.pumpAndSettle();
        expect(bridge.syncCount, 2);
        expect(find.byTooltip(confirmationArcLabel(1)), findsOneWidget);
        await t.pump(const Duration(minutes: 2));
        await t.pump(const Duration(seconds: 3));
        expect(bridge.syncCount, 2);
      },
    );
  }
  group('a payment watched confirm', () {
    testWidgets('closes its edge once where it stood, then settles into '
        'its day group', (t) async {
      final state = _state();
      // A confirmed fixture keeps today's group present just after midnight.
      final earlier = _payment(7, txid: 'b' * 64, note: 'Earlier');
      final bridge = MockWalletBridge()
        ..debugExtraActivity = [_payment(0), earlier];
      await _open(t, _app(state, bridge));

      // Pending, breathing, above the day groups.
      expect(_top(t, find.text('Rent')), lessThan(_top(t, find.text('Today'))));
      expect(_closingEdge, findsNothing);

      bridge.debugExtraActivity = [_payment(1), earlier];
      await _sync(t, state);

      // Closing: still in its place in "Pending", the edge in success.
      final edge = find.ancestor(of: find.text('Rent'), matching: _closingEdge);
      expect(edge, findsOneWidget);
      final ctx = t.element(edge);
      expect(t.widget<LiveEdge>(edge).color, AppScheme.of(ctx).success);
      expect(find.text('Pending'), findsOneWidget);
      expect(_top(t, find.text('Rent')), lessThan(_top(t, find.text('Today'))));
      // Already confirmed in what it says: one block, its ring.
      expect(find.byTooltip(confirmationArcLabel(1)), findsOneWidget);

      // Settling: in its day group, fading and rising in, no edge.
      await t.pump(ActivityLandings.hold);
      await t.pump();
      expect(_closingEdge, findsNothing);
      expect(
        find.ancestor(of: find.text('Rent'), matching: find.byType(SettleIn)),
        findsOneWidget,
      );
      expect(
        _top(t, find.text('Rent')),
        greaterThan(_top(t, find.text('Today'))),
      );
      // A frame in, it is part way: not yet opaque.
      final fade = find.descendant(
        of: find.byType(SettleIn),
        matching: find.byType(Opacity),
      );
      expect(t.widget<Opacity>(fade.first).opacity, lessThan(1));

      // Done: an ordinary row.
      await t.pump(ActivityLandings.settle);
      await t.pump();
      expect(find.byType(SettleIn), findsNothing);
      expect(_closingEdge, findsNothing);
      expect(_rowOf('Rent'), findsOneWidget);

      // A rebuild, or another sync with the same answer, plays nothing.
      await _sync(t, state);
      await t.pumpAndSettle();
      expect(_closingEdge, findsNothing);
      expect(find.byType(SettleIn), findsNothing);

      // Nor does opening the page again.
      await t.pumpWidget(_app(state, bridge, key: const ValueKey('again')));
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();
      expect(_closingEdge, findsNothing);
      expect(find.byType(SettleIn), findsNothing);
    });

    testWidgets('confirmed while the page was closed: nothing plays when '
        'it opens', (t) async {
      final state = _state();
      final bridge = MockWalletBridge()..debugExtraActivity = [_payment(0)];
      await _open(t, _app(state, bridge));
      // Leave the page; the payment confirms meanwhile.
      await t.pumpWidget(const SizedBox.shrink());
      bridge.debugExtraActivity = [_payment(1)];
      // Back: the cached rows show it pending until the first read lands.
      await t.pumpWidget(_app(state, bridge, key: const ValueKey('back')));
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect(_closingEdge, findsNothing);
      expect(find.byType(SettleIn), findsNothing);
      await t.pumpAndSettle();
      expect(
        _top(t, find.text('Rent')),
        greaterThan(_top(t, find.text('Today'))),
      );
    });

    testWidgets('a row that was confirmed already plays nothing on a sync', (
      t,
    ) async {
      final state = _state();
      final bridge = MockWalletBridge()..debugExtraActivity = [_payment(1)];
      await _open(t, _app(state, bridge));
      bridge.debugExtraActivity = [_payment(2)];
      await _sync(t, state);
      expect(_closingEdge, findsNothing);
      expect(find.byType(SettleIn), findsNothing);
      await t.pumpAndSettle();
    });

    testWidgets('a row filtered off the screen did not confirm in front of '
        'the user', (t) async {
      final state = _state()
        ..setActiveWallet(
          'w1',
          name: 'Wallet',
          type: 'Software',
          bitcoin: true,
          liquid: true,
        );
      final bridge = MockWalletBridge()..debugExtraActivity = [_payment(0)];
      await _open(t, _app(state, bridge));
      // Liquid only: the Bitcoin payment is not on screen.
      await t.tap(find.text('Liquid').last);
      await t.pumpAndSettle();
      expect(find.text('Rent'), findsNothing);
      bridge.debugExtraActivity = [_payment(1)];
      await _sync(t, state);
      await t.tap(find.text('All').first);
      await t.pump();
      expect(_closingEdge, findsNothing);
      expect(find.byType(SettleIn), findsNothing);
      await t.pumpAndSettle();
    });

    testWidgets('under reduced motion the row simply is in its day group', (
      t,
    ) async {
      final state = _state();
      final bridge = MockWalletBridge()..debugExtraActivity = [_payment(0)];
      await _open(t, _app(state, bridge, reduced: true));
      bridge.debugExtraActivity = [_payment(1)];
      await _sync(t, state);
      expect(_closingEdge, findsNothing);
      expect(find.byType(SettleIn), findsNothing);
      expect(
        _top(t, find.text('Rent')),
        greaterThan(_top(t, find.text('Today'))),
      );
      await t.pumpAndSettle();
    });
  });

  group('the confirmations ring', () {
    testWidgets('one sixth a block, one to five; gone at six', (t) async {
      final state = _state();
      final bridge = MockWalletBridge()
        ..debugExtraActivity = [
          _payment(1, txid: 'c1' * 32, note: 'One'),
          _payment(3, txid: 'c3' * 32, note: 'Three'),
          _payment(6, txid: 'c6' * 32, note: 'Six'),
        ];
      await _open(t, _app(state, bridge));

      Finder ringOf(String title) => find.descendant(
        of: _rowOf(title),
        matching: find.byType(ConfirmationArc),
      );
      expect(ringOf('One'), findsOneWidget);
      expect(ringOf('Three'), findsOneWidget);
      // Six is settled: no ring, the count in words as before.
      expect(find.byTooltip(confirmationArcLabel(6)), findsNothing);
      expect(
        find.descendant(of: _rowOf('Six'), matching: find.byType(CustomPaint)),
        findsNothing,
      );
      expect(find.byTooltip(confirmationArcLabel(1)), findsOneWidget);
      expect(find.byTooltip(confirmationArcLabel(3)), findsOneWidget);
      // It reads without colour: its count is its label.
      final semantics = t.ensureSemantics();
      expect(
        find.bySemanticsLabel(RegExp('3 of 6 confirmations')),
        findsWidgets,
      );
      semantics.dispose();

      // The detail writes the count against six beside the same ring.
      await t.tap(find.text('Three'));
      await t.pumpAndSettle();
      expect(find.text('3 of 6 confirmations'), findsOneWidget);
      // The two rows' rings, and the detail's.
      expect(find.byType(ConfirmationArc), findsNWidgets(3));
    });

    testWidgets('no ring without the engine\'s number', (t) async {
      // Unconfirmed: the dot and "Pending" say it, not an empty ring.
      final painted = find.descendant(
        of: find.byType(ConfirmationArc),
        matching: find.byType(CustomPaint),
      );
      await t.pumpWidget(
        const MaterialApp(home: ConfirmationArc(confirmations: 0)),
      );
      expect(painted, findsNothing);
      await t.pumpWidget(
        const MaterialApp(home: ConfirmationArc(confirmations: 6)),
      );
      expect(painted, findsNothing);
      await t.pumpWidget(
        const MaterialApp(home: ConfirmationArc(confirmations: 3)),
      );
      expect(painted, findsOneWidget);

      // An operation's row has no count of its own: no ring at all.
      final peg = PegEntry(
        PegOrder.fromJson({
          'order_id': 'pg_1',
          'wallet_id': 'w1',
          'direction': 'in',
          'status': 'deposit_seen',
          'deposit_expected_sats': 500000,
          'payout_expected_sats': 499250,
          'created_at': 1790000000,
          'updated_at': 1790000000,
          'txid_deposit': 'd' * 64,
          'confirmations': 3,
          'simulated': true,
        }),
      );
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: _state(),
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  ActivityEntryRow(entry: peg, useSats: false, onTap: () {}),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ConfirmationArc), findsNothing);
    });
  });
}
