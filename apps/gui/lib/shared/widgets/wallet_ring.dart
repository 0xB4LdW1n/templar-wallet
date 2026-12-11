// The wallet ring (design.md, "The moments"): how a wallet's keys are held,
// drawn as a ring in the wallet's own colour.
//
// One arc for each key of the policy. The arcs a spend needs are in the
// wallet's colour, the others in the firm hairline. A wallet that holds no
// key at all — it only watches — has no arc: its ring is dashed.
//
// The ring moves for three reasons, each a fact:
//   it changes shape — another wallet is under the cursor: the arcs and the
//                      colour settle from one wallet's to the next's;
//   a stroke runs    — the wallet is being opened;
//   it closes        — the wallet is open: one stroke draws the whole ring
//                      in the wallet's colour, once.
// Nothing loops unless a wallet is opening, nothing here moves a layout, and
// under reduced motion each state is its still frame.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';

class WalletRing extends StatefulWidget {
  const WalletRing({
    super.key,
    required this.keys,
    required this.quorum,
    required this.color,
    this.size = 168,
    this.stroke = 5,
    this.working = false,
    this.closing,
    this.child,
  });

  /// A plain circle in [color]: the mark round a wallet's glyph in a list,
  /// where the ring says whose the row is and counts nothing.
  const WalletRing.mark({
    super.key,
    required this.color,
    this.size = 40,
    this.stroke = 1.5,
    this.working = false,
    this.closing,
    this.child,
  }) : keys = 1,
       quorum = 1;

  /// The keys of the wallet's policy, one arc each. Zero is a wallet that
  /// holds no key: a dashed ring.
  final int keys;

  /// How many of them a spend needs: the arcs drawn in [color].
  final int quorum;

  /// The wallet's own colour.
  final Color color;

  final double size;

  /// Stroke width.
  final double stroke;

  /// The wallet is being opened: a stroke runs round the ring.
  final bool working;

  /// The wallet is open: as this goes from 0 to 1 one stroke draws the ring
  /// closed in [color]. The caller owns it, so it can wait for the stroke
  /// before it leaves the page.
  final Animation<double>? closing;

  /// What stands inside the ring.
  final Widget? child;

  /// One lap of the running stroke.
  static const Duration lap = Duration(milliseconds: 1200);

  /// The closing stroke.
  static const Duration close = Duration(milliseconds: 420);

  @override
  State<WalletRing> createState() => _WalletRingState();
}

class _WalletRingState extends State<WalletRing> with TickerProviderStateMixin {
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: AppMotion.emphasized,
  );
  late final AnimationController _lap = AnimationController(
    vsync: this,
    duration: WalletRing.lap,
  );

  /// The shape the ring is leaving and the one it is settling into.
  late _Shape _from = _Shape.empty(widget.color);
  late _Shape _to = _target;
  bool _still = false;
  bool _drawn = false;

  /// The seam between two arcs, in turns: wide enough for the round caps of
  /// both to stay apart.
  double get _seam {
    final radius = (widget.size - widget.stroke) / 2;
    return radius <= 0 ? 0 : widget.stroke * 2.6 / radius / (2 * math.pi);
  }

  _Shape get _target => _Shape.of(
    keys: widget.keys,
    quorum: widget.quorum,
    color: widget.color,
    seam: _seam,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = AppMotion.reduced(context);
    if (!_drawn) {
      // The first time, the ring draws itself.
      _drawn = true;
      if (_still) {
        _morph.value = 1;
      } else {
        _morph.forward(from: 0);
      }
    }
    _syncLap();
  }

  @override
  void didUpdateWidget(WalletRing old) {
    super.didUpdateWidget(old);
    if (old.keys != widget.keys ||
        old.quorum != widget.quorum ||
        old.color != widget.color ||
        old.size != widget.size ||
        old.stroke != widget.stroke) {
      // From where the ring stands now, a change mid-way included.
      _from = _Shape.lerp(_from, _to, AppMotion.settle.transform(_morph.value));
      _to = _target;
      if (_still) {
        _morph.value = 1;
      } else {
        _morph.forward(from: 0);
      }
    }
    if (old.working != widget.working) _syncLap();
  }

  void _syncLap() {
    if (widget.working && !_still) {
      if (!_lap.isAnimating) _lap.repeat();
    } else {
      _lap.stop();
    }
  }

  @override
  void dispose() {
    _morph.dispose();
    _lap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return SizedBox.square(
      dimension: widget.size,
      child: CustomPaint(
        painter: _RingPainter(
          from: _from,
          to: _to,
          morph: _morph,
          lap: _lap,
          closing: widget.closing,
          working: widget.working,
          still: _still,
          stroke: widget.stroke,
          track: s.edge,
          unlit: s.edgeStrong,
        ),
        child: Center(child: widget.child),
      ),
    );
  }
}

/// One arc of the ring: where it starts and how far it runs, in turns from
/// the top, and how much of the wallet's colour it wears (1 a key the spend
/// needs, 0 a key it does not).
class _Arc {
  const _Arc(this.start, this.sweep, this.lit);

  final double start;
  final double sweep;
  final double lit;

  /// This arc shrunk to nothing about its middle: what it grows from, or
  /// folds into, when the other shape has no arc in its place.
  _Arc get folded => _Arc(start + sweep / 2, 0, lit);

  static _Arc lerp(_Arc a, _Arc b, double t) => _Arc(
    a.start + (b.start - a.start) * t,
    a.sweep + (b.sweep - a.sweep) * t,
    a.lit + (b.lit - a.lit) * t,
  );
}

/// What the ring draws: its arcs, how much of the dashed ring shows, and the
/// colour of the lit arcs.
class _Shape {
  const _Shape(this.arcs, this.dash, this.color);

  /// Nothing drawn yet: the shape a ring draws itself from.
  const _Shape.empty(this.color) : arcs = const [], dash = 0;

  factory _Shape.of({
    required int keys,
    required int quorum,
    required Color color,
    required double seam,
  }) {
    if (keys <= 0) return _Shape(const [], 1, color);
    final slot = 1 / keys;
    final gap = keys == 1 ? 0.0 : math.min(seam, slot * 0.3);
    return _Shape(
      [
        for (var i = 0; i < keys; i++)
          _Arc(i * slot + gap / 2, slot - gap, i < quorum ? 1 : 0),
      ],
      0,
      color,
    );
  }

  final List<_Arc> arcs;
  final double dash;
  final Color color;

  static _Shape lerp(_Shape a, _Shape b, double t) {
    if (t <= 0) return a;
    if (t >= 1) return b;
    final n = math.max(a.arcs.length, b.arcs.length);
    return _Shape(
      [
        for (var i = 0; i < n; i++)
          _Arc.lerp(
            i < a.arcs.length ? a.arcs[i] : b.arcs[i].folded,
            i < b.arcs.length ? b.arcs[i] : a.arcs[i].folded,
            t,
          ),
      ],
      a.dash + (b.dash - a.dash) * t,
      Color.lerp(a.color, b.color, t)!,
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.from,
    required this.to,
    required this.morph,
    required this.lap,
    required this.closing,
    required this.working,
    required this.still,
    required this.stroke,
    required this.track,
    required this.unlit,
  }) : super(repaint: Listenable.merge([morph, lap, ?closing]));

  final _Shape from;
  final _Shape to;
  final Animation<double> morph;
  final Animation<double> lap;
  final Animation<double>? closing;
  final bool working;
  final bool still;
  final double stroke;

  /// The faint full circle every ring is drawn on.
  final Color track;

  /// A key the spend does not need, and the dashes of a ring with no key.
  final Color unlit;

  static const double _turn = 2 * math.pi;
  static const double _top = -math.pi / 2;

  /// The dashes of a ring with no key.
  static const int _dashes = 48;

  /// How much of the ring the running stroke covers, and the pieces it is
  /// laid in, fading toward its tail.
  static const double _strokeShare = 0.22;
  static const int _pieces = 10;

  /// While the wallet opens, its arcs step back for the stroke.
  static const double _dim = 0.3;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (size.shortestSide - stroke) / 2;
    if (radius <= 0) return;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: radius,
    );
    final shape = _Shape.lerp(
      from,
      to,
      AppMotion.settle.transform(morph.value),
    );
    final close = (closing?.value ?? 0).clamp(0.0, 1.0);
    final opening = working || close > 0;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..isAntiAlias = true;

    canvas.drawCircle(rect.center, radius, pen..color = track);

    if (shape.dash > 0) {
      pen
        ..strokeCap = StrokeCap.butt
        ..color = unlit.withValues(alpha: unlit.a * shape.dash);
      const step = _turn / _dashes;
      for (var i = 0; i < _dashes; i++) {
        canvas.drawArc(rect, _top + i * step, step * 0.4, false, pen);
      }
    }

    for (final arc in shape.arcs) {
      if (arc.sweep < 0.002) continue;
      final hue = Color.lerp(unlit, shape.color, arc.lit)!;
      pen
        // A whole circle has no ends to round.
        ..strokeCap = arc.sweep > 0.995 ? StrokeCap.butt : StrokeCap.round
        ..color = opening ? hue.withValues(alpha: hue.a * _dim) : hue;
      canvas.drawArc(
        rect,
        _top + arc.start * _turn,
        arc.sweep * _turn,
        false,
        pen,
      );
    }

    if (close > 0) {
      // One stroke from the top, all the way round.
      final t = Curves.easeOutCubic.transform(close);
      pen
        ..strokeCap = t >= 1 ? StrokeCap.butt : StrokeCap.round
        ..color = shape.color;
      canvas.drawArc(rect, _top, _turn * t, false, pen);
    } else if (working) {
      final head = (still ? 0.3 : lap.value) * _turn;
      const piece = _turn * _strokeShare / _pieces;
      pen.strokeCap = StrokeCap.butt;
      for (var i = 0; i < _pieces; i++) {
        // Piece 0 is the tail, the last one the head.
        final end = head - (_pieces - 1 - i) * piece;
        pen.color = shape.color.withValues(
          alpha: shape.color.a * (i + 1) / _pieces,
        );
        canvas.drawArc(rect, _top + end - piece, piece, false, pen);
      }
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.from != from ||
      old.to != to ||
      old.closing != closing ||
      old.working != working ||
      old.still != still ||
      old.stroke != stroke ||
      old.track != track ||
      old.unlit != unlit;
}
