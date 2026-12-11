// A consolidation's review draws the transaction the engine built as a
// flow: the coins in, one new coin and the fee out, to scale. Every number
// is the engine's; a frozen coin is never among the inputs.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/wallet_bridge.dart';
import 'package:templar_wallet/features/psbt/models/psbt_inspection.dart';
import 'package:templar_wallet/features/utxos/consolidation_flow.dart';
import 'package:templar_wallet/features/utxos/models/utxo.dart';
import 'package:templar_wallet/features/utxos/utxo_screen.dart';
import 'package:templar_wallet/services/address_label_store.dart';
import 'package:templar_wallet/services/utxo_label_store.dart';
import 'package:templar_wallet/shared/widgets/tx_flow.dart';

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

final _coins = [
  _coin('a', 90000),
  _coin('b', 30000, state: UtxoState.frozen),
  _coin('c', 20000, address: _exchange),
];

/// Builds a consolidation of what it is asked for and reads it back the way
/// the engine does: those coins in, one coin of this wallet out, a fee.
class _Bridge implements WalletBridge {
  _Bridge({this.fee = 1234});

  final int? fee;
  List<String>? built;

  @override
  Future<List<Utxo>> listUtxos(String walletId, String chain) async => _coins;

  @override
  Future<String> buildConsolidationPsbt({
    required String walletId,
    required List<String> outpoints,
    required String chain,
    required double feeRate,
  }) async {
    built = outpoints;
    return 'cHNidP8consolidation';
  }

  @override
  Future<PsbtInspection> inspectPsbt(String psbtBase64) async {
    final ins = [
      for (final o in built!) _coins.firstWhere((u) => u.outpoint == o),
    ];
    final total = ins.fold<int>(0, (sum, u) => sum + u.amount);
    final out = total - (fee ?? 0);
    return PsbtInspection(
      inputs: [
        for (final u in ins)
          PsbtInput(
            outpoint: u.outpoint,
            amountSats: u.amount,
            displayAmount: u.displayAmount,
            utxoStatus: PsbtUtxoStatus.ok,
            isMine: true,
          ),
      ],
      outputs: [
        PsbtOutput(
          address: 'tb1qnewcoin',
          amountSats: out,
          displayAmount: '$out sats',
          isMine: true,
        ),
      ],
      feeSats: fee,
      feeDisplay: fee == null ? '' : '$fee sats',
      sigsPresent: 0,
      sigsRequired: 1,
      signers: const [],
      policyHint: '',
      rawPsbt: psbtBase64,
      ownershipKnown: true,
    );
  }

  @override
  Future<List<String>> urPsbtEncode(
    String psbtBase64, {
    int maxFragmentLen = 100,
  }) async => const ['ur:crypto-psbt/mock'];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _review(WidgetTester t, _Bridge bridge) async {
  t.view.physicalSize = const Size(1400, 1100);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>(
      create: (_) =>
          AppState()..setActiveWallet('w1', name: 'W', type: 'Software'),
      child: MaterialApp(home: UtxoScreen(bridge: bridge)),
    ),
  );
  await t.pumpAndSettle();
  // The frozen coin is picked too (to label or unfreeze it, say).
  for (final amount in ['90000 sats', '30000 sats', '20000 sats']) {
    await t.tap(find.text(amount));
  }
  await t.pumpAndSettle();
  await t.tap(find.text('Consolidate').last);
  await t.pumpAndSettle();
  await t.tap(find.text('Review & consolidate'));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AddressLabelStore.instance.debugReset();
  });

  testWidgets('the review draws the coins into one new coin and the fee', (
    t,
  ) async {
    final bridge = _Bridge();
    await _review(t, bridge);

    // The engine was asked for the spendable coins only.
    expect(bridge.built, [_coins[0].outpoint, _coins[2].outpoint]);

    final flow = t.widget<TxFlowDiagram>(find.byType(TxFlowDiagram));
    expect(flow.inputs.map((e) => e.title), [
      _coins[0].outpoint,
      _coins[2].outpoint,
    ]);
    // A frozen coin is never drawn as about to be spent.
    expect(
      flow.inputs.map((e) => e.title),
      isNot(contains(_coins[1].outpoint)),
    );
    // One new coin of this wallet, then the fee: both the engine's figures.
    expect(flow.outputs.map((e) => e.role), [
      TxFlowRole.change,
      TxFlowRole.fee,
    ]);
    expect(flow.outputs.first.tag, 'New coin');
    expect(flow.outputs.first.sats, 110000 - 1234);
    expect(flow.outputs.last.amount, '1234 sats');
    // To scale: the tallest box holds what all the coins held.
    expect(flow.scaleSats, 110000);
    expect(find.text('New coin'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('no fee from the engine, no flow', (t) async {
    await _review(t, _Bridge(fee: null));
    expect(find.text('Consolidate coins'), findsOneWidget);
    expect(find.byType(TxFlowDiagram), findsNothing);
  });

  test('an input the engine could not price is never drawn', () {
    PsbtInspection inspection({int? amount, int? fee = 10}) => PsbtInspection(
      inputs: [
        PsbtInput(
          outpoint: 'x:0',
          amountSats: amount,
          displayAmount: '',
          utxoStatus: PsbtUtxoStatus.ok,
        ),
      ],
      outputs: const [
        PsbtOutput(address: 'a', amountSats: 1, displayAmount: '1 sats'),
      ],
      feeSats: fee,
      feeDisplay: '',
      sigsPresent: 0,
      sigsRequired: 1,
      signers: const [],
      policyHint: '',
      rawPsbt: '',
    );
    expect(ConsolidationFlow.of(inspection(amount: 100)), isNotNull);
    expect(ConsolidationFlow.of(inspection()), isNull);
    expect(ConsolidationFlow.of(inspection(amount: 100, fee: null)), isNull);
  });
}
