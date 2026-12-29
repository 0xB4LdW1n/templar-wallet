// The selection as a counter (design.md, "The coin list"): the coins picked
// on the coin screen as their notes in miniature, in the order they were
// picked, then how many and what the ones a spend would take add up to.
//
// The figure counts from the old sum to the new one when a coin is picked or
// put back — a changed figure tweens (design.md, "Motion") — in tabular
// figures and never abbreviated. A frozen coin can be picked here (to label
// or unfreeze it), but it is never spent, so it never enters the sum: its
// note is drained to iron and the line says it was left out. The same for a
// coin an open payjoin holds.

import 'package:flutter/material.dart';

import '../../shared/widgets/privacy.dart';
import '../../shared/widgets/utxo_views.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'models/utxo.dart';

/// The coins of [selection] a spend would take: settled, not frozen, not
/// held by an open payjoin. The engine enforces the same rule; this is only
/// what the counter adds up.
List<Utxo> spendableOf(List<Utxo> selection) => [
  for (final u in selection)
    if (!u.isFrozen && !u.isPending && !u.reserved) u,
];

/// What the picked coins a spend would take add up to, and what was left
/// out of the sum.
class SelectionCount {
  SelectionCount(this.selection) : spendable = spendableOf(selection);

  final List<Utxo> selection;
  final List<Utxo> spendable;

  int get frozen => selection.where((u) => u.isFrozen).length;
  int get held => selection.where((u) => u.reserved && !u.isFrozen).length;

  /// The sum in satoshis, or null when the coins are not one asset counted
  /// in the chain's own units (a sum would add apples to pears) or none of
  /// them would be spent.
  int? get sats {
    if (spendable.isEmpty) return null;
    final keys = spendable.map(utxoAssetKey).toSet();
    if (keys.length != 1 || !spendable.first.isBtcLike) return null;
    return spendable.fold<int>(0, (sum, u) => sum + u.amount);
  }

  /// The unit the sum is written in.
  String get unit =>
      spendable.isEmpty ? 'BTC' : (spendable.first.ticker ?? 'BTC');

  /// `1 frozen, not counted` — null when nothing was left out.
  String? get leftOut {
    final parts = [
      if (frozen > 0) '$frozen frozen',
      if (held > 0) '$held held by a payjoin',
    ];
    return parts.isEmpty ? null : '${parts.join(' and ')}, not counted';
  }

  /// How many addresses the coins a spend would take sit on. Spent in one
  /// transaction, they are tied together on-chain for anyone to see. Coins
  /// the engine named no address for are not counted: nothing is known.
  int get addresses => {
    for (final u in spendable)
      if (u.address case final a? when a.isNotEmpty) a,
  }.length;
}

/// `These coins sit on 3 addresses; spending them together links them`, or
/// null when they sit on one.
String? linkedAddressesText(int addresses) => addresses < 2
    ? null
    : 'These coins sit on $addresses addresses; spending them together '
          'links them';

/// The privacy line: one quiet sentence under the counter when the coins a
/// spend would take sit on several addresses. A fact, not an alarm — the
/// secondary ink, no colour, no icon. It folds open and shut with the
/// selection.
class LinkedAddressesLine extends StatelessWidget {
  const LinkedAddressesLine({
    super.key,
    required this.addresses,
    this.top = AppSpacing.xs,
  });

  final int addresses;

  /// Space above the line when it shows.
  final double top;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final text = linkedAddressesText(addresses);
    final duration = AppMotion.of(context, AppMotion.standard);
    final line = text == null
        ? const SizedBox(width: double.infinity, key: ValueKey('one'))
        : Padding(
            key: const ValueKey('linked'),
            padding: EdgeInsets.only(top: top),
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.caption.copyWith(color: s.inkSecondary),
            ),
          );
    if (duration == Duration.zero) return line;
    return AnimatedSize(
      duration: duration,
      curve: AppMotion.settle,
      alignment: Alignment.topLeft,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: AppMotion.settle,
        switchOutCurve: AppMotion.exit,
        child: line,
      ),
    );
  }
}

/// `0.00934567 BTC`: eight decimals, the format of every sum on the screen.
String selectionSumText(int sats, String unit) =>
    '${(sats / 1e8).toStringAsFixed(8)} $unit';

/// The picked coins as notes in miniature, side by side, as many as the
/// width holds and the count of the rest after them. A note comes in with a
/// fade and a slight scale when its coin is picked.
class PickedNotes extends StatelessWidget {
  const PickedNotes({super.key, required this.coins, required this.totals});

  /// In the order they were picked.
  final List<Utxo> coins;

  /// Per-asset totals of the whole set, for each note's tier.
  final Map<String, int> totals;

  /// Between two notes.
  static const double gap = AppSpacing.xs;

  /// What "+12" needs after the last note shown.
  static const double _moreW = AppSpacing.xxl;

  /// How wide the notes of [coins] stand side by side.
  static double widthOf(List<Utxo> coins, Map<String, int> totals) {
    var w = 0.0;
    for (var i = 0; i < coins.length; i++) {
      if (i > 0) w += gap;
      w += utxoTierIn(coins[i], totals).miniWidth;
    }
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        height: MiniNote.height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final max = constraints.maxWidth;
            final all = widthOf(coins, totals);
            var shown = coins.length;
            if (all > max) {
              // Room for "+n" after the last note that fits.
              var w = 0.0;
              shown = 0;
              for (final u in coins) {
                final next =
                    w + (shown > 0 ? gap : 0) + utxoTierIn(u, totals).miniWidth;
                if (next + gap + _moreW > max) break;
                w = next;
                shown++;
              }
            }
            final rest = coins.length - shown;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < shown; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  _Arrive(
                    key: ValueKey(coins[i].outpoint),
                    child: MiniNote.of(
                      coins[i],
                      tier: utxoTierIn(coins[i], totals),
                      tight: true,
                    ),
                  ),
                ],
                if (rest > 0) ...[
                  const SizedBox(width: gap),
                  Text(
                    '+$rest',
                    maxLines: 1,
                    softWrap: false,
                    style: AppTypography.label.copyWith(
                      color: s.inkSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A note that was just picked: it fades in and settles from a slightly
/// smaller size, once. Nothing under reduced motion.
class _Arrive extends StatelessWidget {
  const _Arrive({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: AppMotion.of(context, AppMotion.quick),
    curve: AppMotion.settle,
    builder: (_, t, c) => Opacity(
      opacity: t,
      child: Transform.scale(scale: 0.9 + 0.1 * t, child: c),
    ),
    child: child,
  );
}

/// `3 selected · 0.00934567 BTC · 1 frozen, not counted`. The sum counts
/// to its new value when the selection changes; masked with the privacy eye,
/// it does not move.
class SelectionFigure extends StatelessWidget {
  const SelectionFigure({
    super.key,
    required this.count,
    this.large = false,
    this.formatSats,
  });

  final SelectionCount count;
  final String Function(int)? formatSats;

  /// The phone's body size.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final base = (large ? AppTypography.bodyOf(context) : AppTypography.body)
        .copyWith(
          color: s.ink,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    final quiet = base.copyWith(color: s.inkSecondary);
    final sats = count.sats;
    final unit = count.unit;
    final leftOut = count.leftOut;
    final hidden = balancesHidden(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${count.selection.length} selected',
          maxLines: 1,
          softWrap: false,
          style: base,
        ),
        if (sats != null) ...[
          Text(' · ', style: quiet),
          if (hidden)
            Text(kMaskedAmount, style: base)
          else
            // A changed figure tweens; the first one simply stands.
            TweenAnimationBuilder<double>(
              tween: Tween<double>(end: sats.toDouble()),
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.settle,
              builder: (_, v, _) => Text(
                formatSats?.call(v.round()) ??
                    selectionSumText(v.round(), unit),
                maxLines: 1,
                softWrap: false,
                style: base.copyWith(fontWeight: FontWeight.w500),
              ),
            ),
        ],
        if (leftOut != null)
          Flexible(
            child: Text(
              ' · $leftOut',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: quiet,
            ),
          ),
      ],
    );
  }
}
