// The wallet ring (design.md, "The moments"): how a wallet's keys are held,
// drawn as a ring in the wallet's own colour.
//
// One arc for each key of the policy. The arcs a spend needs are in the
// wallet's colour, the others in the firm hairline. A wallet that holds no
// key at all — it only watches — has no arc: its ring is dashed.
//
// The same ring says two more things, each with an arc a key:
//   the signatures   — on a multisig's signing screens an arc is lit once
//                      the engine says its key has signed
//                      ([WalletRing.signatures], [SignatureRing]);
//   whose key it is  — on Wallet info an arc under the pointer, the focus
//                      or a tap stands out and the screen names its key
//                      ([WalletRing.arcLabels], [WalletRing.onArc]).
//
// The ring moves for these reasons, each a fact:
//   it changes shape — another wallet is under the cursor: the arcs and the
//                      colour settle from one wallet's to the next's;
//   a stroke runs    — the wallet is being opened;
//   it closes        — the wallet is open: one stroke draws the whole ring
//                      in the wallet's colour, once;
//   an arc fills     — a signature landed: its key's arc fills with the
//                      colour from its start, as its seal stamps;
//   an arc stands out — a key is being looked at: the other arcs step back.
// Nothing loops unless a wallet is opening, nothing here moves a layout, and
// under reduced motion each state is its still frame.

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_typography.dart';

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
    this.lit,
    this.arcLabels,
    this.onArc,
    this.child,
  }) : _fills = false;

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
       quorum = 1,
       lit = null,
       arcLabels = null,
       onArc = null,
       _fills = false;

  /// The signatures of a transaction: one arc a key the engine named, in the
  /// order given (the same key is the same arc before and after it signs),
  /// lit where [signed] says that key's signature is in. A signature that
  /// lands fills its arc with [color] from the arc's start.
  WalletRing.signatures({
    super.key,
    required List<bool> signed,
    required this.color,
    this.size = 88,
    this.stroke = 4,
    this.child,
  }) : keys = signed.length,
       quorum = 0,
       lit = List.unmodifiable(signed),
       working = false,
       closing = null,
       arcLabels = null,
       onArc = null,
       _fills = true;

  /// The keys of the wallet's policy, one arc each. Zero is a wallet that
  /// holds no key: a dashed ring.
  final int keys;

  /// How many of them a spend needs: the arcs drawn in [color]. Ignored
  /// when [lit] says arc by arc.
  final int quorum;

  /// Which arcs are in [color], arc by arc — for a ring whose arcs are
  /// particular keys (which have signed, which are on this device) rather
  /// than a count. Its length must be [keys].
  final List<bool>? lit;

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

  /// What a screen reader says for each arc, one per key. Given, the arcs
  /// can be looked at one by one: under the pointer, with a tap, or with the
  /// keyboard (Tab and the arrows move arc to arc). Needs [onArc].
  final List<String>? arcLabels;

  /// The arc being looked at — under the pointer, focused, or tapped — or
  /// null once none is. The ring draws it standing out; the caller says
  /// whose key it is.
  final ValueChanged<int?>? onArc;

  /// What stands inside the ring.
  final Widget? child;

  /// A lit arc fills from its start instead of taking the colour at once.
  final bool _fills;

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

  /// The arc standing out: from [_shownFrom] to [_shownTo] as this runs.
  late final AnimationController _look = AnimationController(
    vsync: this,
    duration: AppMotion.quick,
    value: 1,
  );

  /// The shape the ring is leaving and the one it is settling into.
  late _Shape _from = _Shape.empty(widget.color);
  late _Shape _to = _target;
  bool _still = false;
  bool _drawn = false;

  /// Why an arc is being looked at: the pointer, the keyboard, a tap. The
  /// pointer wins, then the focus, then the last tap.
  int? _hover;
  int? _focused;
  int? _tapped;
  int? _shownFrom;
  int? _shownTo;
  List<FocusNode> _nodes = const [];

  bool get _interactive =>
      widget.onArc != null &&
      widget.arcLabels != null &&
      widget.arcLabels!.length == widget.keys &&
      widget.keys > 0;

  int? get _current => _hover ?? _focused ?? _tapped;

  /// The seam between two arcs, in turns: wide enough for the round caps of
  /// both to stay apart — wider on a signatures ring, where two lit arcs side
  /// by side must still read as two keys.
  double get _seam {
    final radius = (widget.size - widget.stroke) / 2;
    final strokes = widget._fills ? 4.0 : 2.6;
    return radius <= 0 ? 0 : widget.stroke * strokes / radius / (2 * math.pi);
  }

  _Shape get _target => _Shape.of(
    keys: widget.keys,
    quorum: widget.quorum,
    lit: widget.lit,
    fills: widget._fills,
    color: widget.color,
    seam: _seam,
  );

  @override
  void initState() {
    super.initState();
    _syncNodes();
  }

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
        !listEquals(old.lit, widget.lit) ||
        old._fills != widget._fills ||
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
    if (old.keys != widget.keys) {
      // Other keys: nothing that was being looked at still exists.
      _hover = _focused = _tapped = null;
      _shownFrom = _shownTo = null;
      _look.value = 1;
    }
    _syncNodes();
    if (old.working != widget.working) _syncLap();
  }

  /// One focus node per arc while the arcs can be looked at.
  void _syncNodes() {
    final want = _interactive ? widget.keys : 0;
    if (_nodes.length == want) return;
    // The old nodes are still attached to this frame's arcs: let them go
    // once the new ones have taken their place.
    final old = _nodes;
    if (old.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final n in old) {
          n.dispose();
        }
      });
    }
    _nodes = [
      for (var i = 0; i < want; i++) FocusNode(debugLabel: 'WalletRing arc $i'),
    ];
  }

  void _syncLap() {
    if (widget.working && !_still) {
      if (!_lap.isAnimating) _lap.repeat();
    } else {
      _lap.stop();
    }
  }

  /// Settle the drawing on the arc now looked at, and tell the caller.
  void _changed(int? before) {
    final now = _current;
    if (now == before) return;
    setState(() {
      _shownFrom = _shownTo;
      _shownTo = now;
    });
    if (_still) {
      _look.value = 1;
    } else {
      _look.forward(from: 0);
    }
    widget.onArc?.call(now);
  }

  /// The arc at [p] (local to the ring's box), or null off the ring. Generous
  /// across the stroke, so a finger finds it, and never in the middle, where
  /// the words are.
  int? _arcAt(Offset p) {
    final c = Offset(widget.size / 2, widget.size / 2);
    final r = (widget.size - widget.stroke) / 2;
    final d = (p - c).distance;
    final reach = math.max(16.0, widget.stroke * 3);
    if (d < r - reach || d > r + reach) return null;
    // From the top, clockwise, in turns.
    var turn =
        (math.atan2(p.dy - c.dy, p.dx - c.dx) + math.pi / 2) / (2 * math.pi);
    turn = turn - turn.floorToDouble();
    return (turn * widget.keys).floor().clamp(0, widget.keys - 1);
  }

  void _hoverAt(Offset p) {
    final before = _current;
    _hover = _arcAt(p);
    _changed(before);
  }

  void _leave() {
    final before = _current;
    _hover = null;
    _changed(before);
  }

  void _tapAt(Offset p) {
    final before = _current;
    final arc = _arcAt(p);
    // A second tap on the same arc, or a tap off the arcs, lets it go.
    _tapped = arc == _tapped ? null : arc;
    _changed(before);
  }

  void _focusChanged(int i, bool focused) {
    final before = _current;
    if (focused) {
      _focused = i;
    } else if (_focused == i) {
      _focused = null;
    }
    _changed(before);
  }

  KeyEventResult _key(int i, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final n = _nodes.length;
    if (k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.arrowDown) {
      _nodes[(i + 1) % n].requestFocus();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowUp) {
      _nodes[(i - 1 + n) % n].requestFocus();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.escape) {
      _nodes[i].unfocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _morph.dispose();
    _lap.dispose();
    _look.dispose();
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final ring = CustomPaint(
      painter: _RingPainter(
        from: _from,
        to: _to,
        morph: _morph,
        lap: _lap,
        closing: widget.closing,
        look: _look,
        lookFrom: _shownFrom,
        lookTo: _shownTo,
        focused: _focused,
        working: widget.working,
        still: _still,
        stroke: widget.stroke,
        track: s.edge,
        unlit: s.edgeStrong,
        ink: s.inkSecondary,
        focus: s.focus,
      ),
      child: Center(child: widget.child),
    );
    if (!_interactive) {
      return SizedBox.square(dimension: widget.size, child: ring);
    }

    // Each arc is a stop for the keyboard and a node for a screen reader,
    // placed on the middle of its arc; the pointer and a tap find the arc
    // by its angle.
    final labels = widget.arcLabels!;
    final c = widget.size / 2;
    final r = (widget.size - widget.stroke) / 2;
    const target = 24.0;
    return SizedBox.square(
      dimension: widget.size,
      child: MouseRegion(
        onHover: (e) => _hoverAt(e.localPosition),
        onExit: (_) => _leave(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _tapAt(d.localPosition),
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: ring),
                for (var i = 0; i < widget.keys; i++)
                  () {
                    final turn = (i + 0.5) / widget.keys;
                    final a = -math.pi / 2 + turn * 2 * math.pi;
                    return Positioned(
                      left: c + r * math.cos(a) - target / 2,
                      top: c + r * math.sin(a) - target / 2,
                      width: target,
                      height: target,
                      child: FocusTraversalOrder(
                        order: NumericFocusOrder(i.toDouble()),
                        child: Focus(
                          focusNode: _nodes[i],
                          onFocusChange: (f) => _focusChanged(i, f),
                          onKeyEvent: (_, e) => _key(i, e),
                          child: Semantics(
                            label: labels[i],
                            selected: _current == i,
                            onTap: () {
                              final before = _current;
                              _tapped = _tapped == i ? null : i;
                              _changed(before);
                            },
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    );
                  }(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A transaction's signatures as the wallet ring, with the count inside:
/// "1 of 2" over "signed". One arc a key the engine named, lit where its
/// signature is in; [collected] and [required] are the engine's counts
/// (signatures present, signatures the policy needs), never worked out from
/// the arcs. In the wallet's colour — the accent, inside an open wallet.
class SignatureRing extends StatelessWidget {
  const SignatureRing({
    super.key,
    required this.signed,
    required this.collected,
    this.required,
    this.size = 88,
  });

  /// One entry a key, in a stable order: whether that key has signed.
  final List<bool> signed;
  final int collected;
  final int? required;
  final double size;

  /// The fact in words: "1 of 2 signatures collected".
  static String words(int collected, int? required) {
    if (required == null) {
      return '$collected signature${collected == 1 ? '' : 's'} collected';
    }
    return '$collected of $required signature${required == 1 ? '' : 's'} '
        'collected';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final n = signed.length;
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '${words(collected, required)}; $n key${n == 1 ? '' : 's'}',
      child: WalletRing.signatures(
        signed: signed,
        color: s.accent,
        size: size,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              required == null ? '$collected' : '$collected of $required',
              style: AppTypography.balanceMedium.copyWith(color: s.ink),
            ),
            Text(
              'signed',
              style: AppTypography.caption.copyWith(color: s.inkSecondary),
            ),
          ],
        ),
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

/// What the ring draws: its arcs, how much of the dashed ring shows, the
/// colour of the lit arcs, and whether a lit arc fills from its start (a
/// signature) or takes the colour whole (a key the spend needs).
class _Shape {
  const _Shape(this.arcs, this.dash, this.color, {this.fills = false});

  /// Nothing drawn yet: the shape a ring draws itself from.
  const _Shape.empty(this.color) : arcs = const [], dash = 0, fills = false;

  factory _Shape.of({
    required int keys,
    required int quorum,
    required List<bool>? lit,
    required bool fills,
    required Color color,
    required double seam,
  }) {
    if (keys <= 0) return _Shape(const [], 1, color, fills: fills);
    final slot = 1 / keys;
    final gap = keys == 1 ? 0.0 : math.min(seam, slot * 0.3);
    bool on(int i) => lit != null ? (i < lit.length && lit[i]) : i < quorum;
    return _Shape(
      [
        for (var i = 0; i < keys; i++)
          _Arc(i * slot + gap / 2, slot - gap, on(i) ? 1 : 0),
      ],
      0,
      color,
      fills: fills,
    );
  }

  final List<_Arc> arcs;
  final double dash;
  final Color color;
  final bool fills;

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
      fills: b.fills,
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
    required this.look,
    required this.lookFrom,
    required this.lookTo,
    required this.focused,
    required this.working,
    required this.still,
    required this.stroke,
    required this.track,
    required this.unlit,
    required this.ink,
    required this.focus,
  }) : super(repaint: Listenable.merge([morph, lap, look, ?closing]));

  final _Shape from;
  final _Shape to;
  final Animation<double> morph;
  final Animation<double> lap;
  final Animation<double>? closing;

  /// The arc being looked at settles from [lookFrom] to [lookTo] as this
  /// runs; null is no arc.
  final Animation<double> look;
  final int? lookFrom;
  final int? lookTo;

  /// The arc holding the keyboard focus: the focus ring is drawn round it.
  final int? focused;
  final bool working;
  final bool still;
  final double stroke;

  /// The faint full circle every ring is drawn on.
  final Color track;

  /// A key the spend does not need, and the dashes of a ring with no key.
  final Color unlit;

  /// An unlit arc being looked at.
  final Color ink;

  /// The keyboard's focus ring.
  final Color focus;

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

  /// While one arc is looked at, how far the others step back.
  static const double _aside = 0.45;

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

    // How much each arc stands out, and how far the rest step back.
    final t = AppMotion.settle.transform(look.value);
    double weight(int? at, int i) => at == i ? 1 : 0;
    final anyLooked =
        (lookFrom == null ? 0.0 : 1.0) +
        ((lookTo == null ? 0.0 : 1.0) - (lookFrom == null ? 0.0 : 1.0)) * t;

    for (var i = 0; i < shape.arcs.length; i++) {
      final arc = shape.arcs[i];
      if (arc.sweep < 0.002) continue;
      final looked =
          weight(lookFrom, i) + (weight(lookTo, i) - weight(lookFrom, i)) * t;
      final keep = 1 - _aside * anyLooked * (1 - looked);
      Color tone(Color c) {
        final a = c.a * keep * (opening ? _dim : 1);
        return c.withValues(alpha: a);
      }

      final start = _top + arc.start * _turn;
      final sweep = arc.sweep * _turn;
      // A whole circle has no ends to round.
      final cap = arc.sweep > 0.995 ? StrokeCap.butt : StrokeCap.round;

      if (focused == i) {
        canvas.drawArc(
          rect,
          start,
          sweep,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke + 4
            ..strokeCap = cap
            ..color = focus,
        );
      }

      // An unlit arc being looked at takes the secondary ink.
      final base = Color.lerp(unlit, ink, looked * (1 - arc.lit))!;
      pen.strokeCap = cap;
      if (shape.fills) {
        // A signature fills its key's arc from the arc's start.
        canvas.drawArc(rect, start, sweep, false, pen..color = tone(base));
        if (arc.lit > 0.001) {
          canvas.drawArc(
            rect,
            start,
            sweep * arc.lit,
            false,
            pen..color = tone(shape.color),
          );
        }
      } else {
        final hue = Color.lerp(base, shape.color, arc.lit)!;
        canvas.drawArc(rect, start, sweep, false, pen..color = tone(hue));
      }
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
      old.lookFrom != lookFrom ||
      old.lookTo != lookTo ||
      old.focused != focused ||
      old.working != working ||
      old.still != still ||
      old.stroke != stroke ||
      old.track != track ||
      old.unlit != unlit ||
      old.ink != ink ||
      old.focus != focus;
}
