// The sync state's mark (design.md, "Motion"): the 6 px dot of the state,
// and while a sync runs the live edge's language at the size of an icon.
//
//   running — a stroke runs round a faint circle, in the accent's glyph: the
//             app is syncing now (it loops for as long as that lasts);
//   synced  — the stroke draws the circle shut, in `success`, once, and the
//             circle settles into the green dot that stands after it;
//   failed  — a partial or failed sync does not close: the circle fades and
//             the state's own dot (warning, danger) stands, as it always has.
//
// The circle is painted by [LiveEdge] round the mark's own box, so nothing
// moves a layout. Under reduced motion the running stroke is its still
// frame and a finished sync is its dot at once.

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import 'live_edge.dart';

class SyncMark extends StatefulWidget {
  const SyncMark({super.key, required this.state, required this.color});

  final SyncState state;

  /// The colour of the state's dot (`syncStatusPresentation`).
  final Color color;

  /// The side of the mark: the circle's diameter, the dot's slot.
  static const double size = AppSpacing.md;

  /// The circle settling into the dot once it has closed.
  static const Duration settle = AppMotion.standard;

  @override
  State<SyncMark> createState() => _SyncMarkState();
}

enum _Phase { rest, running, closing, fading }

class _SyncMarkState extends State<SyncMark> with TickerProviderStateMixin {
  /// The end of a sync: the close (a success only) then the settle.
  late final AnimationController _end = AnimationController(vsync: this)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _phase = _Phase.rest);
      }
    });

  late _Phase _phase = widget.state == SyncState.syncing
      ? _Phase.running
      : _Phase.rest;

  @override
  void didUpdateWidget(SyncMark old) {
    super.didUpdateWidget(old);
    final was = old.state == SyncState.syncing;
    final now = widget.state == SyncState.syncing;
    if (now && !was) {
      _end.stop();
      _phase = _Phase.running;
    } else if (was && !now) {
      _finish();
    }
  }

  void _finish() {
    if (AppMotion.reduced(context)) {
      _end.stop();
      _phase = _Phase.rest;
      return;
    }
    if (widget.state == SyncState.synced) {
      // It landed: the circle closes, then settles into the dot.
      _phase = _Phase.closing;
      _end.duration = LiveEdge.close + SyncMark.settle;
    } else {
      // It did not: no close, the circle gives way to the state's dot.
      _phase = _Phase.fading;
      _end.duration = AppMotion.quick;
    }
    _end.forward(from: 0);
  }

  @override
  void dispose() {
    _end.dispose();
    super.dispose();
  }

  /// Where the closing circle hands over to the dot.
  double get _handOver =>
      LiveEdge.close.inMicroseconds /
      (LiveEdge.close + SyncMark.settle).inMicroseconds;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final mode = switch (_phase) {
      _Phase.rest => LiveEdgeMode.off,
      _Phase.running || _Phase.fading => LiveEdgeMode.working,
      _Phase.closing => LiveEdgeMode.done,
    };
    // The running stroke wears the accent; it turns green only as a sync
    // that went through closes.
    final edge = mode == LiveEdgeMode.done ? s.success : s.accentGlyph;
    return SizedBox.square(
      dimension: SyncMark.size,
      child: AnimatedBuilder(
        animation: _end,
        builder: (context, _) {
          final (ring, dot) = _weights();
          return Stack(
            alignment: Alignment.center,
            children: [
              Opacity(
                opacity: dot,
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: widget.color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Opacity(
                opacity: ring,
                child: Transform.scale(
                  // The closed circle draws in to the dot it leaves.
                  scale: _phase == _Phase.closing ? 1 - 0.5 * (1 - ring) : 1,
                  child: LiveEdge(
                    mode: mode,
                    color: edge,
                    borderRadius: BorderRadius.circular(SyncMark.size / 2),
                    child: const SizedBox.square(dimension: SyncMark.size),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// How much of the circle and of the dot shows now.
  (double, double) _weights() {
    final t = _end.value;
    switch (_phase) {
      case _Phase.rest:
        return (0, 1);
      case _Phase.running:
        return (1, 0);
      case _Phase.fading:
        final k = AppMotion.settle.transform(t);
        return (1 - k, k);
      case _Phase.closing:
        if (t <= _handOver) return (1, 0);
        final k = AppMotion.settle.transform((t - _handOver) / (1 - _handOver));
        return (1 - k, k);
    }
  }
}
