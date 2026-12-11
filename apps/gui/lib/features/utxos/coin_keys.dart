// The coin screen's keys, printed at its foot (desktop only): the arrows
// move a cursor across the coins, Space picks, F freezes or unfreezes,
// Enter opens the coin's details, Esc lets the selection go. The cursor is
// the keyboard focus, so the coin under it wears the focus ring and its
// two controls, as it does under the pointer. A phone has no keyboard and
// keeps its touch.

import 'package:flutter/material.dart';

import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

/// The line of keys at the foot of the coin screen, right-aligned, quiet.
class CoinKeysFoot extends StatelessWidget {
  const CoinKeysFoot({super.key, required this.wall, required this.canClear});

  /// The notes, a card per address: up and down move between addresses.
  /// The list: they move a row.
  final bool wall;

  /// Something is picked, or a consolidation is being prepared: Esc lets it
  /// go, so its key is printed.
  final bool canClear;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final quiet = AppTypography.caption.copyWith(color: s.inkFaint);
    Widget hint(List<Widget> caps, String what) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final c in caps) ...[c, const SizedBox(width: AppSpacing.xs)],
        const SizedBox(width: AppSpacing.xs),
        Text(what, style: quiet),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.pagePadding(context),
        AppSpacing.sm,
        AppSpacing.pagePadding(context),
        AppSpacing.sm,
      ),
      child: Align(
        alignment: Alignment.centerRight,
        child: Wrap(
          spacing: AppSpacing.xl,
          runSpacing: AppSpacing.sm,
          alignment: WrapAlignment.end,
          children: [
            if (wall) ...[
              hint(const [
                CoinKeycap.icon(Icons.arrow_back_outlined),
                CoinKeycap.icon(Icons.arrow_forward_outlined),
              ], 'coin'),
              hint(const [
                CoinKeycap.icon(Icons.arrow_upward_outlined),
                CoinKeycap.icon(Icons.arrow_downward_outlined),
              ], 'address'),
            ] else
              hint(const [
                CoinKeycap.icon(Icons.arrow_upward_outlined),
                CoinKeycap.icon(Icons.arrow_downward_outlined),
              ], 'coin'),
            hint(const [CoinKeycap('Space')], 'pick'),
            hint(const [CoinKeycap('F')], 'freeze'),
            hint(const [
              CoinKeycap.icon(Icons.keyboard_return_outlined),
            ], 'details'),
            if (canClear) hint(const [CoinKeycap('Esc')], 'clear'),
          ],
        ),
      ),
    );
  }
}

/// A key as it is printed on the keyboard: a 24 px cap with a hairline,
/// holding the key's legend or — for Enter and the arrows, which no text
/// face is sure to carry — its glyph. The entry screen's keycap.
class CoinKeycap extends StatelessWidget {
  const CoinKeycap(String this.label, {super.key}) : icon = null;
  const CoinKeycap.icon(IconData this.icon, {super.key}) : label = null;

  final String? label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final ink = s.inkSecondary;
    return Container(
      constraints: const BoxConstraints(minWidth: AppSpacing.xl),
      height: AppSpacing.xl,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.radiusXs),
        border: Border.all(color: s.edgeStrong),
      ),
      child: icon != null
          ? Icon(icon, size: AppSpacing.md, color: ink)
          : Text(label!, style: AppTypography.monoSmall.copyWith(color: ink)),
    );
  }
}
