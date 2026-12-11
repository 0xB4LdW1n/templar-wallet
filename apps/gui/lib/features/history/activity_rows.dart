// The Activity rows for what is not a plain payment: a loan, a swap, a peg.
// Same anatomy and height as the payment row (history_screen.dart) — glyph
// tile, title, one line of facts and the status, figures on the right — so
// the list reads as one ledger. What differs is the glyph on the tile — the
// kind's own, as the sidebar draws its page — and the badge on its corner:
// the asset that comes in. The tile itself is the payment row's: iron, the
// glyph in the secondary ink. A kind is told by its glyph and its title,
// never by a colour.

import 'package:flutter/material.dart';

import '../../shared/widgets/asset_logo.dart';
import '../../shared/widgets/list_rows.dart';
import '../../shared/widgets/live_edge.dart';
import '../../shared/widgets/privacy.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'models/activity_entry.dart';

/// A row's height: 60 on desktop, 64 on a phone (a touch row clears 48 with
/// room for two lines). The payment row uses the same pair.
const double kActivityRowHeight = 60;
const double kActivityRowHeightPhone = 64;

/// The glyph of a kind, as the sidebar draws its page.
IconData activityKindIcon(ActivityKind kind) => switch (kind) {
  ActivityKind.payment => Icons.swap_horiz_outlined,
  ActivityKind.loan => Icons.handshake_outlined,
  ActivityKind.swap => Icons.swap_horiz_outlined,
  ActivityKind.peg => Icons.swap_vert_outlined,
};

/// The glyph of an entry: its kind's, but a payjoin under way is a payment
/// going out or coming in, drawn as the Sent or Received row it becomes.
IconData activityEntryIcon(ActivityEntry e) => switch (e) {
  PayjoinEntry() => Icons.arrow_outward_outlined,
  PayjoinReceiveEntry() => Icons.call_received_outlined,
  _ => activityKindIcon(e.kind),
};

/// The dot of a status: only a wait or a loss earns one.
Color? activityToneColor(AppScheme s, ActivityTone tone) => switch (tone) {
  ActivityTone.neutral => null,
  ActivityTone.wait => s.pending,
  ActivityTone.loss => s.danger,
};

/// The figure under the lead one: where a swap or a peg lands, or what a
/// loan is secured by.
String activitySecondaryText(ActivityEntry e, String formatted) => switch (e) {
  LoanEntry() => '$formatted collateral',
  _ => '→ $formatted',
};

/// The kind's tile: the same raised square a payment's arrow sits on, with
/// the kind's glyph in the secondary ink and (when the entry names one) the
/// incoming asset on its corner.
class ActivityKindGlyph extends StatelessWidget {
  const ActivityKindGlyph({
    super.key,
    required this.kind,
    this.badgeTicker,
    this.size = kListTile,
    this.icon,
  });

  final ActivityKind kind;
  final String? badgeTicker;
  final double size;

  /// In place of the kind's glyph (a payment's direction).
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final tile = ListIconTile(icon: icon ?? activityKindIcon(kind), size: size);
    final badge = badgeTicker;
    if (badge == null || badge.isEmpty) return tile;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          tile,
          Positioned(
            right: -AppSpacing.xs,
            bottom: -AppSpacing.xs,
            // A ring of the card's own tone keeps the badge off the tile.
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(color: s.panel, shape: BoxShape.circle),
              child: AssetLogo(ticker: badge, size: AppSpacing.lg),
            ),
          ),
        ],
      ),
    );
  }
}

/// 6 px status dot, inline with the word it qualifies.
InlineSpan activityDotSpan(Color color) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  child: Padding(
    padding: const EdgeInsets.only(right: AppSpacing.xs),
    child: Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
      ),
    ),
  ),
);

/// The facts line: `Borrowed · 2 of 6 paid · due 4 Dec · Active`. On a phone
/// the status leads, so a narrow column cuts a fact, never the state.
class ActivityFactsLine extends StatelessWidget {
  const ActivityFactsLine({super.key, required this.entry, this.maxLines = 1});
  final ActivityEntry entry;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppSpacing.isPhone(context);
    final faint = AppTypography.caption.copyWith(color: s.inkFaint);
    final status = entry.status;
    final dot = status == null ? null : activityToneColor(s, status.tone);
    final statusSpans = <InlineSpan>[
      if (dot != null) activityDotSpan(dot),
      if (status != null) TextSpan(text: status.label, style: faint),
    ];
    final facts = entry.facts.join(' · ');
    final sep = TextSpan(text: ' · ', style: faint);
    final spans = phone
        ? [
            ...statusSpans,
            if (statusSpans.isNotEmpty && facts.isNotEmpty) sep,
            TextSpan(text: facts, style: faint),
          ]
        : [
            TextSpan(text: facts, style: faint),
            if (statusSpans.isNotEmpty && facts.isNotEmpty) sep,
            ...statusSpans,
          ];
    return Text.rich(
      TextSpan(children: spans),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// One loan, swap, peg or payjoin under way in the timeline.
class ActivityEntryRow extends StatefulWidget {
  const ActivityEntryRow({
    super.key,
    required this.entry,
    required this.useSats,
    required this.onTap,
    this.action,
  });

  final ActivityEntry entry;
  final bool useSats;
  final VoidCallback onTap;

  /// The way on, under the facts line (desktop) or across the row under it
  /// (phone) — where a pending payment keeps its Speed up.
  final Widget? action;

  @override
  State<ActivityEntryRow> createState() => _ActivityEntryRowState();
}

class _ActivityEntryRowState extends State<ActivityEntryRow> {
  bool _hover = false;
  bool _down = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppSpacing.isPhone(context);
    final e = widget.entry;
    final primary = e.primary;
    // A phone's amount column (144 dp) cannot hold "0.01200000 LBTC
    // collateral"; the loan's collateral stays in its detail rather than
    // being cut mid-word.
    final secondary = phone && e is LoanEntry ? null : e.secondary;
    final action = widget.action;
    final inlineAction = action != null && !phone;
    // A row that asks for the user on a phone says in full what waits: its
    // title and state may take a second line rather than an ellipsis.
    final lines = action != null && phone ? 2 : 1;

    final amount = primary == null && secondary == null
        ? null
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: phone ? 144 : 240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (primary != null)
                  Amount(
                    primary.format(useSats: widget.useSats),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: AppTypography.numeric.copyWith(
                      color: e.isPending ? s.inkSecondary : s.ink,
                    ),
                  ),
                if (secondary != null)
                  Amount(
                    activitySecondaryText(
                      e,
                      secondary.format(useSats: widget.useSats),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: AppTypography.numericSmall.copyWith(
                      color: s.inkFaint,
                    ),
                  ),
              ],
            ),
          );

    final body = AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.instant),
      curve: AppMotion.settle,
      constraints: BoxConstraints(
        minHeight: phone ? kActivityRowHeightPhone : kActivityRowHeight,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: kListPad,
        vertical: AppSpacing.sm,
      ),
      color: _down ? s.pressed : (_hover ? s.hover : Colors.transparent),
      foregroundDecoration: _focus
          ? BoxDecoration(border: Border.all(color: s.focus, width: 2))
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: inlineAction
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              Padding(
                padding: EdgeInsets.only(top: inlineAction ? AppSpacing.xs : 0),
                child: ActivityKindGlyph(
                  kind: e.kind,
                  badgeTicker: e.badgeTicker,
                  icon: activityEntryIcon(e),
                ),
              ),
              const SizedBox(width: kListGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      e.title,
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyOf(
                        context,
                      ).copyWith(color: s.ink),
                    ),
                    ActivityFactsLine(entry: e, maxLines: lines),
                    if (inlineAction) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(children: [action]),
                      const SizedBox(height: AppSpacing.xs),
                    ],
                  ],
                ),
              ),
              if (amount != null) ...[
                const SizedBox(width: AppSpacing.md),
                amount,
              ],
              const SizedBox(width: AppSpacing.xs),
              Padding(
                padding: EdgeInsets.only(top: inlineAction ? AppSpacing.sm : 0),
                child: Icon(
                  Icons.chevron_right_outlined,
                  size: AppSpacing.icon,
                  color: s.inkFaint,
                ),
              ),
            ],
          ),
          // On a phone the action takes the row's width under it, from the
          // text's edge.
          if (action != null && phone)
            Padding(
              padding: const EdgeInsets.only(
                left: kListTile + kListGap,
                top: AppSpacing.sm,
              ),
              child: action,
            ),
        ],
      ),
    );

    return Semantics(
      button: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() {
          _hover = v;
          if (!v) _down = false;
        }),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          child: PendingEdge(pending: e.isPending, child: body),
        ),
      ),
    );
  }
}

/// The mark of a row that is still in motion (design.md, "Motion"): an
/// orange outline just inside the row, breathing for as long as the
/// transaction or the operation is pending. The row's status word and its
/// dot say the same thing; the edge is how the eye finds it in a long list.
///
/// A row the user watched confirm is [landed] for a moment: the same edge
/// draws itself closed in `success`, once (landing.dart).
class PendingEdge extends StatelessWidget {
  const PendingEdge({
    super.key,
    required this.pending,
    required this.child,
    this.landed = false,
  });

  final bool pending;
  final Widget child;

  /// It just confirmed under the user's eyes: the edge closes in green.
  final bool landed;

  @override
  Widget build(BuildContext context) {
    if (!pending && !landed) return child;
    final s = AppScheme.of(context);
    return LiveEdge(
      mode: pending ? LiveEdgeMode.breathing : LiveEdgeMode.done,
      color: pending ? s.pending : s.success,
      // A row sits in a card of radius 12: four in, the corner is 8.
      borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
      inset: AppSpacing.xs,
      child: child,
    );
  }
}
