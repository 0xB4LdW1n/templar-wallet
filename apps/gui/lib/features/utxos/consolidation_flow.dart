// A consolidation drawn as a flow (design.md, "The flow"): many coins into
// one. The review of a consolidation draws the transaction the engine built
// — its inputs on the left, the one new coin and the fee on the right — to
// scale, so the new coin is nearly as tall as all of them together and the
// fee is the small box beside it.
//
// Every number comes from the engine's reading of the unsigned transaction
// (`inspect_psbt`): the inputs, the output and the fee. Nothing is added up
// in Dart to stand for one of them; when the reading leaves an amount
// unknown the flow is not drawn at all and the list under it says so.

import 'package:flutter/material.dart';

import '../../features/psbt/models/psbt_inspection.dart';
import '../../shared/widgets/tx_flow.dart';
import '../../theme/app_layout.dart';

/// The flow of a consolidation from the engine's [inspection], or null when
/// it cannot be drawn truthfully: an input with no amount, no fee, or an
/// input the engine could not check.
class ConsolidationFlow extends StatelessWidget {
  const ConsolidationFlow({super.key, required this.inspection});

  final PsbtInspection inspection;

  /// Whether [inspection] carries every number the drawing needs.
  static bool canDraw(PsbtInspection i) =>
      i.utxoCheckOk &&
      i.inputs.isNotEmpty &&
      i.outputs.isNotEmpty &&
      i.feeSats != null &&
      i.inputs.every((x) => x.amountSats != null);

  /// [ConsolidationFlow] when it can be drawn; null otherwise.
  static Widget? of(PsbtInspection i) =>
      canDraw(i) ? ConsolidationFlow(inspection: i) : null;

  @override
  Widget build(BuildContext context) {
    final i = inspection;
    // The scale: the largest box holds what all the inputs hold together,
    // so the new coin is nearly as tall as the stack it replaces.
    final scale = i.inputs.fold<int>(0, (sum, x) => sum + x.amountSats!);
    return TxFlowDiagram(
      framed: false,
      compact: true,
      // A small picture read for its sizes: on a phone too the coins stay
      // on the left and the new one on the right.
      sideBySide: AppLayout.isPhone(context),
      scaleSats: scale,
      inputs: [
        for (final x in i.inputs)
          TxFlowEntry(
            role: TxFlowRole.input,
            title: x.outpoint,
            amount: x.displayAmount,
            sats: x.amountSats,
          ),
      ],
      outputs: [
        for (final o in i.outputs)
          o.isMine == true
              // The coin the merge makes comes back to this wallet.
              ? TxFlowEntry(
                  role: TxFlowRole.change,
                  title: o.address,
                  amount: o.displayAmount,
                  sats: o.amountSats,
                  tag: 'New coin',
                )
              // Never expected of a consolidation; drawn as what it is.
              : TxFlowEntry(
                  role: TxFlowRole.recipient,
                  title: o.address,
                  amount: o.displayAmount,
                  sats: o.amountSats,
                ),
        TxFlowEntry(
          role: TxFlowRole.fee,
          title: 'Network fee',
          mono: false,
          amount: i.feeDisplay,
          sats: i.feeSats,
        ),
      ],
    );
  }
}
