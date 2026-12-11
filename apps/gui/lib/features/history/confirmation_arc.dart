// How deep a transaction sits, drawn: a small ring of six arcs, one lit per
// block the engine counts, up to six. Six is where a payment is commonly
// taken as settled, so from six on the ring is gone and the row is a plain
// confirmed row again (design.md, "Motion").
//
// The count is always the engine's `confirmations`: a row that has no such
// number of its own (a Liquid leg, an operation) draws no ring, and none is
// drawn for an unconfirmed transaction — its dot and "Pending" say that.
// The ring is ink, not a colour: confirmed is the normal state, and the
// words beside it (or its tooltip and semantic label) say the same count.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';

/// The depth at which the ring is full and stops being drawn.
const int kConfirmationsSettled = 6;

/// Whether [confirmations] earns a ring: one to five.
bool showsConfirmationArc(int confirmations) =>
    confirmations > 0 && confirmations < kConfirmationsSettled;

/// `3 of 6 confirmations` — what the ring says, in words.
String confirmationArcLabel(int confirmations) =>
    '$confirmations of $kConfirmationsSettled confirmations';

/// The ring. Draws nothing outside one to five confirmations.
class ConfirmationArc extends StatelessWidget {
  const ConfirmationArc({
    super.key,
    required this.confirmations,
    this.size = AppSpacing.md,
    this.tooltip = true,
  });

  /// The engine's count for the transaction.
  final int confirmations;

  /// The ring's side; 12 sits in a caption line beside its words.
  final double size;

  /// Names the count under the pointer (a row that does not write it out).
  final bool tooltip;

  @override
  Widget build(BuildContext context) {
    if (!showsConfirmationArc(confirmations)) return const SizedBox.shrink();
    final s = AppScheme.of(context);
    final label = confirmationArcLabel(confirmations);
    // A block that lands while the ring is on screen draws its sixth in; a
    // ring that is built already shows its count, never a fill from zero.
    final ring = TweenAnimationBuilder<double>(
      tween: Tween<double>(end: confirmations.toDouble()),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.settle,
      builder: (context, lit, _) => CustomPaint(
        size: Size.square(size),
        painter: _ArcPainter(lit: lit, track: s.edgeStrong, fill: s.ink),
      ),
    );
    final labelled = Semantics(
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(dimension: size, child: ring),
    );
    return tooltip ? Tooltip(message: label, child: labelled) : labelled;
  }
}

class _ArcPainter extends CustomPainter {
  const _ArcPainter({
    required this.lit,
    required this.track,
    required this.fill,
  });

  /// How many sixths are lit; fractional while a new one draws in.
  final double lit;
  final Color track;
  final Color fill;

  /// The gap between two sixths, so each block reads as one.
  static const double _gap = 0.28;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    const sixth = 2 * math.pi / kConfirmationsSettled;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt
      ..isAntiAlias = true;
    // The track is whole (a dashed ring would read as a spinner); the lit
    // sixths lie on it with a hair between them, so each block counts.
    canvas.drawOval(rect, pen..color = track);
    pen.color = fill;
    for (var i = 0; i < kConfirmationsSettled; i++) {
      // From twelve o'clock, clockwise, like a clock filling.
      final start = -math.pi / 2 + i * sixth + _gap / 2;
      const sweep = sixth - _gap;
      final share = (lit - i).clamp(0.0, 1.0);
      if (share > 0) {
        canvas.drawArc(rect, start, sweep * share, false, pen);
      }
    }
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.lit != lit || old.track != track || old.fill != fill;
}
