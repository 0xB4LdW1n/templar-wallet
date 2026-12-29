import 'utxo.dart';

/// The one output of a broadcast Bitcoin consolidation, until confirmation.
/// Older records have only the gross input sum, without a destination.
class PendingConsolidation {
  const PendingConsolidation({
    required this.txid,
    required this.walletId,
    required this.chain,
    required this.inputs,
    required this.amount,
    required this.displayAmount,
    required this.ticker,
    required this.startedAt,
    this.address,
  });

  /// Transaction that spends [inputs] into one output.
  final String txid;

  final String walletId;

  /// 'BTC' or 'Liquid' — the views are per-chain, and a pending consolidation
  /// must not leak across the chain switcher.
  final String chain;

  /// Outpoints being spent. These are hidden from the view while pending.
  final List<String> inputs;

  /// Net value from PSBT inspection, or the pre-fee estimate on older records.
  final int amount;

  final String displayAmount;
  final String? ticker;
  final DateTime startedAt;
  final String? address;

  /// How many coins are being merged.
  int get count => inputs.length;

  /// The chain in the wire spelling the activity feeds use. [chain] is the
  /// UTXO screen's own switcher value ('BTC' / 'Liquid'); Activity and Home
  /// speak 'bitcoin' / 'liquid'.
  String get chainKey => chain == 'Liquid' ? 'liquid' : 'bitcoin';

  /// What the row says it is. Without this a consolidation reads as a payment
  /// to a stranger — it is a self-transfer, and saying so is the whole point.
  String get activityNote => 'Consolidating $count coins into one';

  /// True once [other] is the confirmed output of this consolidation.
  bool isSettledBy(String outpoint) => outpoint.startsWith('$txid:');

  String get activityAmount =>
      address == null ? '~$displayAmount' : displayAmount;

  /// A consolidation has one output (vout 0). Never infer the destination
  /// from an input, as the wallet usually derives a fresh address.
  Utxo get output => Utxo(
    outpoint: '$txid:0',
    amount: amount,
    displayAmount: address == null
        ? '~${(amount / 1e8).toStringAsFixed(8)} ${ticker ?? 'BTC'}'
        : displayAmount,
    confirmations: 0,
    state: UtxoState.unconfirmed,
    address: address,
    ticker: ticker,
  );

  /// Give up after a day. A replaced or dropped transaction must not leave a
  /// stale output in the wallet forever — better to show the truth
  /// from the node than a placeholder that will never resolve.
  bool get isStale =>
      DateTime.now().difference(startedAt) > const Duration(hours: 24);

  Map<String, dynamic> toJson() => {
    'txid': txid,
    if (address != null) 'address': address,
    'wallet_id': walletId,
    'chain': chain,
    'inputs': inputs,
    'amount': amount,
    'display_amount': displayAmount,
    'ticker': ticker,
    'started_at': startedAt.toIso8601String(),
  };

  static PendingConsolidation? fromJson(Map<String, dynamic> j) {
    final txid = j['txid'];
    final walletId = j['wallet_id'];
    final startedAt = DateTime.tryParse(j['started_at'] as String? ?? '');
    if (txid is! String || walletId is! String || startedAt == null) {
      return null;
    }
    return PendingConsolidation(
      txid: txid,
      address: j["address"] as String?,
      walletId: walletId,
      chain: j['chain'] as String? ?? 'BTC',
      inputs: (j['inputs'] as List?)?.whereType<String>().toList() ?? const [],
      amount: (j['amount'] as num?)?.toInt() ?? 0,
      displayAmount: j['display_amount'] as String? ?? '',
      ticker: j['ticker'] as String?,
      startedAt: startedAt,
    );
  }
}

/// Overlay only results that sync hasn't returned yet. Real outputs take
/// precedence, including their destination and the exact amount after fees.
List<Utxo> withPendingOutputs(
  List<Utxo> coins,
  List<PendingConsolidation> pending,
) {
  if (pending.isEmpty) return coins;
  final spent = {for (final p in pending) ...p.inputs};
  final results = {for (final p in pending) p.txid: p};
  final visible = <Utxo>[];
  for (final coin in coins) {
    final p = results.remove(coin.txid);
    if (spent.contains(coin.outpoint)) continue;
    if (p == null ||
        !coin.isPending ||
        coin.shortAddress != null ||
        p.address == null) {
      visible.add(coin);
    } else {
      visible.add(coin.copyWith(address: p.address));
    }
  }
  for (final p in results.values) {
    if (!spent.contains('${p.txid}:0')) visible.add(p.output);
  }
  return visible;
}
