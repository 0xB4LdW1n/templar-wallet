// Share donut — how one whole splits across a few named parts (the Liquid
// page's split of its assets, design.md "The moments").
//
// Pure presentation: every number it shows comes in already formatted, and
// every share is computed from the values the caller hands it. Only what can
// be valued is a part: an asset nobody gave us a price for has no slice and
// no legend row — the caller says how many there are in one quiet line
// ([ShareDonut.footnote]) — so nothing is ever drawn as a guess.
//
// Such an asset can still be pointed at ([ShareDonut.unpriced]): it gets a
// short dashed mark on a thin orbit outside the ring, every mark the same
// length and evenly spaced, so a mark claims no share. Dashed means unknown,
// as on a wallet without its key (wallet_ring.dart).
//
// Interaction: hovering (pointer) or tapping (touch, or a click to pin) a
// slice or its legend row selects it: the other slices drain, and the middle
// of the ring names the part, its amount and its share. With nothing selected
// the middle states the whole. The legend repeats every share as a figure,
// so the chart reads without colour.
//
// A caller that draws its own rows for the parts hands in a [ShareSelection]:
// the ring and those rows then answer the same pointer and the same pin (the
// Dashboard's split of its chains, whose ledger is the legend's other half).
//
// Two things the ring can say on its own, each a fact: a part that waits on
// the network breathes ([ShareDonut.liveIds], one [LiveEdge.breath] per
// swell), and a part that has just grown draws itself again, once
// ([ShareDonut.arrivedIds] with [ShareDonut.arrivalSerial]).

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'live_edge.dart';

/// Which part of a split is under the pointer, and which one a tap pinned.
/// A [ShareDonut] keeps its own; hand one in to share the selection with
/// rows drawn outside the ring.
class ShareSelection extends ChangeNotifier {
  String? _hovered;
  String? _pinned;

  /// Under the pointer (ring, legend or a caller's row).
  String? get hovered => _hovered;

  /// Chosen by a tap; a second tap on the same part clears it.
  String? get pinned => _pinned;

  /// What the ring shows: the pointer wins over the pin while it is there.
  String? get selected => _hovered ?? _pinned;

  void hover(String? id) {
    if (id == _hovered) return;
    _hovered = id;
    notifyListeners();
  }

  /// The pointer left [id]: clears the hover only if it is still on it.
  void unhover(String id) {
    if (_hovered == id) hover(null);
  }

  void toggle(String id) => pin(_pinned == id ? null : id);

  void pin(String? id) {
    if (id == _pinned) return;
    _pinned = id;
    notifyListeners();
  }

  /// Forgets a part that is no longer drawn. Silent: it runs while the ring
  /// is being rebuilt with the new parts anyway.
  void _retain(Set<String> ids) {
    if (_pinned != null && !ids.contains(_pinned)) _pinned = null;
    if (_hovered != null && !ids.contains(_hovered)) _hovered = null;
  }
}

/// One part of the whole.
@immutable
class ShareSlice {
  const ShareSlice({
    required this.id,
    required this.label,
    required this.amount,
    required this.color,
    required this.value,
  });

  /// Stable identity (an asset id): selection follows it across rebuilds.
  final String id;

  /// The part's name, in ink.
  final String label;

  /// The part's own amount, already formatted (`0.00500000 LBTC`). Shown in
  /// the middle of the ring while the part is selected.
  final String amount;

  /// The slice's hue.
  final Color color;

  /// The part's value in the common unit the shares are measured in.
  final double value;
}

/// A part that has no price: it is named and can be selected, but it has no
/// share of the whole.
@immutable
class UnpricedShare {
  const UnpricedShare({
    required this.id,
    required this.label,
    required this.amount,
  });

  /// Stable identity (an asset id), like [ShareSlice.id].
  final String id;
  final String label;

  /// The part's own amount, already formatted (`2 GOLD`).
  final String amount;
}

/// A ring of [slices] with its legend, beside it ([legendBeside]) or under it.
class ShareDonut extends StatefulWidget {
  const ShareDonut({
    super.key,
    required this.slices,
    this.unpriced = const [],
    required this.totalLabel,
    required this.totalValue,
    this.footnote,
    this.size = 160,
    this.thickness = 18,
    this.legendBeside = true,
    this.showLegend = true,
    this.masked = false,
    this.selection,
    this.retainedIds = const {},
    this.liveIds = const {},
    this.arrivedIds = const {},
    this.arrivalSerial = 0,
    this.semanticLabel = 'Split of assets',
  });

  final List<ShareSlice> slices;

  /// Parts with no price, one dashed mark each outside the ring (none: no
  /// orbit, and the ring keeps its full size).
  final List<UnpricedShare> unpriced;

  /// The middle of the ring with nothing selected: a short label over the
  /// whole's figure (`Valued` / `€341.05`).
  final String totalLabel;
  final String totalValue;

  /// One quiet line under the legend for what the ring leaves out
  /// (`2 assets without a price`).
  final String? footnote;

  final double size;
  final double thickness;
  final bool legendBeside;

  /// False draws the ring alone: the caller's own rows are the legend.
  final bool showLegend;

  /// The selection to share with rows drawn outside the ring; null keeps one
  /// of the ring's own.
  final ShareSelection? selection;
  final Set<String> retainedIds;

  /// Parts that wait on the network (a payment not yet confirmed): their
  /// slice breathes. Still under reduced motion.
  final Set<String> liveIds;

  /// Parts that have just grown. Each time [arrivalSerial] changes, their
  /// slices draw themselves again, once.
  final Set<String> arrivedIds;
  final int arrivalSerial;

  /// What the split is of, for a screen reader (`Split of assets`).
  final String semanticLabel;

  /// Privacy mask on: amounts and figures arrive masked; the ring is drawn
  /// without shares (its proportions would give the amounts away).
  final bool masked;

  @override
  State<ShareDonut> createState() => _ShareDonutState();
}

class _ShareDonutState extends State<ShareDonut> with TickerProviderStateMixin {
  /// The ring's own selection, used when the caller shares none.
  final ShareSelection _own = ShareSelection();

  ShareSelection get _sel => widget.selection ?? _own;

  late final AnimationController _draw = AnimationController(
    vsync: this,
    duration: AppMotion.grand,
  );

  /// One breath of the live slices, looping only while there is one.
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: LiveEdge.breath,
  );

  /// The second draw of the slices that grew. At rest it is complete.
  late final AnimationController _arrive = AnimationController(
    vsync: this,
    duration: AppMotion.grand,
    value: 1,
  );

  /// The slices [_arrive] is drawing.
  Set<String> _arriving = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (AppMotion.reduced(context)) {
        _draw.value = 1;
      } else {
        _draw.forward();
      }
      _syncBreath();
    });
  }

  @override
  void didUpdateWidget(covariant ShareDonut old) {
    super.didUpdateWidget(old);
    _sel._retain({
      ...widget.retainedIds,
      for (final s in widget.slices) s.id,
      for (final u in widget.unpriced) u.id,
    });
    _syncBreath();
    if (widget.arrivalSerial != old.arrivalSerial &&
        widget.arrivedIds.isNotEmpty &&
        !AppMotion.reduced(context)) {
      _arriving = widget.arrivedIds;
      _arrive.forward(from: 0);
    }
  }

  /// Breathes while a part is live; otherwise nothing loops.
  void _syncBreath() {
    final live =
        widget.liveIds.isNotEmpty &&
        !widget.masked &&
        !LiveEdge.stillIn(context);
    if (live == _breath.isAnimating) return;
    if (live) {
      _breath.repeat();
    } else {
      _breath
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _draw.dispose();
    _breath.dispose();
    _arrive.dispose();
    _own.dispose();
    super.dispose();
  }

  String? get _selected => _sel.selected;

  double get _total => widget.slices.fold<double>(0, (sum, s) => sum + s.value);

  /// The share of [s] in percent, or null when the whole is nothing.
  double? _share(ShareSlice s) {
    final total = _total;
    if (total <= 0) return null;
    return s.value / total * 100;
  }

  static String _percent(double p) {
    if (p >= 99.95) return '100%';
    if (p > 0 && p < 0.1) return '<0.1%';
    return '${p.toStringAsFixed(p >= 10 ? 0 : 1)}%';
  }

  void _toggle(String id) => _sel.toggle(id);

  /// The slice or the unpriced mark under [local] (ring-box coordinates),
  /// or null.
  String? _hit(Offset local) {
    final r = widget.size / 2;
    final d = local - Offset(r, r);
    final dist = d.distance;
    final marks = widget.unpriced.length;
    final g = _RingGeometry(widget.size, widget.thickness, marks: marks);
    // Bands a little wider than what is drawn: a thin mark, a generous
    // target. The orbit's band starts where the ring's ends.
    final outer = r + AppSpacing.xs;
    final orbitInner = g.orbitRadius - AppSpacing.sm;
    final ringOuter = marks > 0 ? orbitInner : outer;
    final inner = g.radius - widget.thickness / 2 - AppSpacing.sm;
    if (dist > outer || dist < inner) return null;
    // Angle clockwise from twelve o'clock, 0..2π.
    var a = math.atan2(d.dy, d.dx) + math.pi / 2;
    if (a < 0) a += 2 * math.pi;
    if (dist >= ringOuter) {
      for (var i = 0; i < marks; i++) {
        final (centre, span) = _RingGeometry.mark(i, marks);
        // Half a slot either side at most, so two targets never overlap.
        final reach = math.min(span / 2 + 0.15, math.pi / marks);
        var off = (a - centre).abs();
        if (off > math.pi) off = 2 * math.pi - off;
        if (off <= reach) return widget.unpriced[i].id;
      }
      return null;
    }
    final total = _total;
    if (total <= 0) return null;
    var start = 0.0;
    for (final s in widget.slices) {
      final sweep = s.value / total * 2 * math.pi;
      if (a >= start && a < start + sweep) return s.id;
      start += sweep;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sel,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final s = AppScheme.of(context);
    final selected = widget.slices.where((x) => x.id == _selected).firstOrNull;
    final slices = widget.slices;
    final selectedIndex = slices.indexWhere((x) => x.id == _selected);
    final unpriced = widget.unpriced;
    final selectedMark = unpriced.indexWhere((x) => x.id == _selected);
    final geometry = _RingGeometry(
      widget.size,
      widget.thickness,
      marks: unpriced.length,
    );

    final ring = SizedBox.square(
      dimension: widget.size,
      child: MouseRegion(
        onHover: (e) => _sel.hover(_hit(e.localPosition)),
        onExit: (_) => _sel.hover(null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (e) {
            final id = _hit(e.localPosition);
            if (id != null) {
              _toggle(id);
            } else {
              _sel.pin(null);
            }
          },
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_draw, _breath, _arrive]),
                  builder: (context, _) => CustomPaint(
                    painter: _RingPainter(
                      values: [
                        for (final x in slices) widget.masked ? 1 : x.value,
                      ],
                      colors: [
                        for (final x in slices)
                          widget.masked ? s.edgeStrong : x.color,
                      ],
                      selectedIndex: widget.masked || selectedIndex < 0
                          ? null
                          : selectedIndex,
                      geometry: geometry,
                      marks: unpriced.length,
                      selectedMark: selectedMark < 0 ? null : selectedMark,
                      markColor: s.inkFaint,
                      markSelectedColor: s.ink,
                      thickness: widget.thickness,
                      track: s.edge,
                      progress: AppMotion.settle.transform(_draw.value),
                      // In and out on a cosine, from full: no hard turn.
                      breath: _breath.isAnimating
                          ? 0.5 - 0.5 * math.cos(2 * math.pi * _breath.value)
                          : 0,
                      live: [
                        for (final x in slices)
                          !widget.masked && widget.liveIds.contains(x.id),
                      ],
                      arrival: AppMotion.settle.transform(_arrive.value),
                      arriving: [
                        for (final x in slices)
                          _arrive.isAnimating && _arriving.contains(x.id),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(
                  widget.thickness + AppSpacing.md + geometry.orbitRoom,
                ),
                child: _Middle(
                  selected: selected,
                  unpriced: selectedMark < 0 ? null : unpriced[selectedMark],
                  share: selected == null || widget.masked
                      ? null
                      : _share(selected),
                  totalLabel: widget.totalLabel,
                  totalValue: widget.totalValue,
                  percent: _percent,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final note = widget.footnote;
    final legend = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final x in widget.slices)
          _LegendRow(
            slice: x,
            share: widget.masked ? null : _share(x),
            percent: _percent,
            selected: x.id == _selected,
            dimmed: _selected != null && x.id != _selected,
            onHover: (inside) => inside ? _sel.hover(x.id) : _sel.unhover(x.id),
            onTap: () => _toggle(x.id),
          ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.sm,
              AppSpacing.xs,
              AppSpacing.sm,
              0,
            ),
            child: Row(
              children: [
                // The marks' key: what a dashed mark on the orbit stands for.
                if (unpriced.isNotEmpty) ...[
                  CustomPaint(
                    size: const Size(AppSpacing.md, AppSpacing.sm),
                    painter: _DashSwatch(s.inkFaint),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                ],
                Expanded(
                  child: Text(
                    note,
                    style: AppTypography.caption.copyWith(color: s.inkFaint),
                  ),
                ),
              ],
            ),
          ),
      ],
    );

    final semantics = Semantics(
      container: true,
      label: _semanticSummary(),
      child: !widget.showLegend
          ? ring
          : widget.legendBeside
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                ring,
                const SizedBox(width: AppSpacing.xl),
                Expanded(child: legend),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(child: ring),
                const SizedBox(height: AppSpacing.lg),
                legend,
              ],
            ),
    );
    return semantics;
  }

  String _semanticSummary() {
    if (widget.masked) return '${widget.semanticLabel}, hidden';
    final parts = [
      for (final x in widget.slices) '${x.label} ${_percent(_share(x) ?? 0)}',
      ?widget.footnote,
    ];
    return '${widget.semanticLabel}: ${parts.join(', ')}';
  }
}

/// The middle of the ring: the selected part, or the whole.
class _Middle extends StatelessWidget {
  const _Middle({
    required this.selected,
    required this.unpriced,
    required this.share,
    required this.totalLabel,
    required this.totalValue,
    required this.percent,
  });

  final ShareSlice? selected;

  /// A part with no price, selected: its amount is the figure, and the line
  /// under it says why there is no share.
  final UnpricedShare? unpriced;
  final double? share;
  final String totalLabel;
  final String totalValue;
  final String Function(double) percent;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final sel = selected;
    final none = unpriced;
    final String top;
    final String figure;
    final String? foot;
    if (none != null) {
      top = none.label;
      figure = none.amount;
      foot = 'No price';
    } else if (sel == null) {
      top = totalLabel;
      figure = totalValue;
      foot = null;
    } else {
      top = sel.label;
      figure = share == null ? '' : percent(share!);
      foot = sel.amount;
    }
    Widget line(String text, TextStyle style) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, maxLines: 1, textAlign: TextAlign.center, style: style),
    );
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.instant),
      child: Column(
        key: ValueKey(none?.id ?? sel?.id ?? '_whole'),
        mainAxisSize: MainAxisSize.min,
        children: [
          line(top, AppTypography.caption.copyWith(color: s.inkSecondary)),
          if (figure.isNotEmpty)
            line(
              figure,
              AppTypography.numericLargeOf(context).copyWith(color: s.ink),
            ),
          if (foot != null && foot.isNotEmpty)
            line(foot, AppTypography.numericSmall.copyWith(color: s.inkFaint)),
        ],
      ),
    );
  }
}

/// One legend row: swatch, name, share — one line. 32 tall on desktop, the
/// touch floor on a phone. Selected is a surface step, like any selection.
class _LegendRow extends StatelessWidget {
  const _LegendRow({
    required this.slice,
    required this.share,
    required this.percent,
    required this.selected,
    required this.dimmed,
    required this.onHover,
    required this.onTap,
  });

  final ShareSlice slice;

  /// Null under the privacy mask: the share would give the amount away.
  final double? share;
  final String Function(double) percent;
  final bool selected;
  final bool dimmed;
  final ValueChanged<bool> onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    const swatch = AppSpacing.sm;
    return Semantics(
      button: true,
      selected: selected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => onHover(true),
        onExit: (_) => onHover(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.instant),
            curve: AppMotion.settle,
            constraints: BoxConstraints(
              minHeight: phone ? AppLayout.minTouchTarget : AppSpacing.xxl,
            ),
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            decoration: BoxDecoration(
              color: selected ? s.selected : Colors.transparent,
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            ),
            child: AnimatedOpacity(
              duration: AppMotion.of(context, AppMotion.instant),
              opacity: dimmed ? 0.55 : 1,
              child: Row(
                children: [
                  Container(
                    width: swatch,
                    height: swatch,
                    decoration: BoxDecoration(
                      color: slice.color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      slice.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.body.copyWith(color: s.ink),
                    ),
                  ),
                  if (share != null) ...[
                    const SizedBox(width: AppSpacing.md),
                    Text(
                      percent(share!),
                      maxLines: 1,
                      textAlign: TextAlign.end,
                      style: AppTypography.numeric.copyWith(color: s.ink),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.values,
    required this.colors,
    required this.selectedIndex,
    required this.geometry,
    required this.marks,
    required this.selectedMark,
    required this.markColor,
    required this.markSelectedColor,
    required this.thickness,
    required this.track,
    required this.progress,
    required this.breath,
    required this.live,
    required this.arrival,
    required this.arriving,
  });

  final List<double> values;
  final List<Color> colors;
  final int? selectedIndex;
  final _RingGeometry geometry;

  /// How many unpriced marks the orbit carries, and which one is selected.
  final int marks;
  final int? selectedMark;
  final Color markColor;
  final Color markSelectedColor;
  final double thickness;
  final Color track;
  final double progress;

  /// 0..1, how far out the live slices are in their breath.
  final double breath;
  final List<bool> live;

  /// 0..1, how much of an arriving slice is drawn.
  final double arrival;
  final List<bool> arriving;

  /// A live slice at the far end of its breath.
  static const double _breathFloor = 0.45;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = geometry.radius;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final anySelected = selectedIndex != null || selectedMark != null;
    _paintMarks(canvas, center, anySelected);

    final total = values.fold<double>(0, (a, b) => a + b);
    if (total <= 0) {
      // Nothing to split: the empty track, so the ring's place still reads.
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = thickness
          ..color = track,
      );
      return;
    }
    if (progress <= 0) return;

    // A 2 px surface gap between neighbours, as an angle at this radius.
    final gap = values.length > 1 ? 2 / radius : 0.0;
    var start = -math.pi / 2;
    final full = 2 * math.pi * progress;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * full;
      final whole = math.max(0.0, sweep - gap);
      final drawn = arriving[i] ? whole * arrival : whole;
      if (drawn > 0) {
        final isSel = selectedIndex == i;
        final dim = anySelected && !isSel;
        final alpha =
            (dim ? 0.3 : 1.0) *
            (live[i] ? 1 - (1 - _breathFloor) * breath : 1.0);
        canvas.drawArc(
          rect,
          start + gap / 2,
          drawn,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSel ? thickness + AppSpacing.xs : thickness
            ..strokeCap = StrokeCap.butt
            ..color = alpha >= 1
                ? colors[i]
                : colors[i].withValues(alpha: colors[i].a * alpha),
        );
      }
      start += sweep;
    }
  }

  /// The unpriced marks: a few short dashes each, all the same length, on
  /// the orbit outside the ring. Not proportional, so not part of the draw.
  void _paintMarks(Canvas canvas, Offset center, bool anySelected) {
    if (marks == 0) return;
    final orbit = Rect.fromCircle(center: center, radius: geometry.orbitRadius);
    for (var i = 0; i < marks; i++) {
      final isSel = selectedMark == i;
      final dim = anySelected && !isSel;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSel
            ? _RingGeometry.markStroke + 1.5
            : _RingGeometry.markStroke
        ..strokeCap = StrokeCap.butt
        ..color = isSel
            ? markSelectedColor
            : dim
            ? markColor.withValues(alpha: markColor.a * 0.4)
            : markColor;
      final (centre, span) = _RingGeometry.mark(i, marks);
      final dashes = _RingGeometry.dashesIn(span);
      var at = centre - span / 2 - math.pi / 2;
      for (var k = 0; k < dashes; k++) {
        canvas.drawArc(orbit, at, _RingGeometry.dash, false, paint);
        at += _RingGeometry.period;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.marks != marks ||
      old.selectedMark != selectedMark ||
      old.markColor != markColor ||
      old.markSelectedColor != markSelectedColor ||
      old.geometry != geometry ||
      old.progress != progress ||
      old.breath != breath ||
      old.arrival != arrival ||
      !_listEq(old.live, live) ||
      !_listEq(old.arriving, arriving) ||
      old.selectedIndex != selectedIndex ||
      old.track != track ||
      old.thickness != thickness ||
      !_listEq(old.values, values) ||
      !_listEq(old.colors, colors);

  static bool _listEq<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Where the ring and its orbit sit in a box of [size]: shared by the
/// painter and the hit test, so a target is where its mark is drawn.
@immutable
class _RingGeometry {
  const _RingGeometry(this.size, this.thickness, {required this.marks});

  final double size;
  final double thickness;
  final int marks;

  /// The dash rhythm of a wallet without its key (wallet_ring.dart): 48 to
  /// the turn, each dash 0.4 of its step.
  static const double period = 2 * math.pi / 48;
  static const double dash = period * 0.4;

  /// A mark is at most three dashes.
  static const double markSpan = 2 * period + dash;
  static const double markStroke = 3;

  /// What the orbit takes from the ring's radius: nothing without marks.
  double get orbitRoom => marks > 0 ? AppSpacing.sm : 0;

  /// The proportional ring's centre line; room for the selected slice to
  /// grow by a nudge without clipping, and for the orbit when there is one.
  double get radius => size / 2 - thickness / 2 - 2 - orbitRoom;

  double get orbitRadius => size / 2 - markStroke;

  /// Mark [i] of [n]: its centre (clockwise from twelve o'clock) and span.
  /// Every mark the same length, evenly spaced; never more than half its
  /// slot, so many marks stay apart.
  static (double, double) mark(int i, int n) {
    final slot = 2 * math.pi / n;
    final dashes = dashesIn(math.min(markSpan, slot / 2));
    final span = (dashes - 1) * period + dash;
    return ((i + 0.5) * slot, span);
  }

  /// How many whole dashes fit in [span] (at least one).
  static int dashesIn(double span) =>
      (((span - dash) / period).floor() + 1).clamp(1, 3);

  @override
  bool operator ==(Object other) =>
      other is _RingGeometry &&
      other.size == size &&
      other.thickness == thickness &&
      other.marks == marks;

  @override
  int get hashCode => Object.hash(size, thickness, marks);
}

/// The footnote's key: three short dashes, the marks' own look.
class _DashSwatch extends CustomPainter {
  const _DashSwatch(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = _RingGeometry.markStroke
      ..strokeCap = StrokeCap.butt;
    final y = size.height / 2;
    final step = size.width / 3;
    for (var i = 0; i < 3; i++) {
      final x = i * step;
      canvas.drawLine(Offset(x, y), Offset(x + step * 0.6, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DashSwatch old) => old.color != color;
}
