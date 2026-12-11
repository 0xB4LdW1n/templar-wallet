// A pending payment the user watched confirm (design.md, "Motion"): its
// breathing orange edge closes in green, once, where the row stood, and
// then the row settles into its day group — a fade and a short rise in its
// new place, never a slide across the list.
//
// Only what the user saw: the row was on screen as pending and a sync
// brought its first confirmation. Opening the page, scrolling and rows that
// were confirmed already play nothing, and nothing is ever replayed — once
// a row has landed it is an ordinary row. Under reduced motion there is no
// landing at all: the row simply is in its day group.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../shared/widgets/live_edge.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_spacing.dart';

/// Where a landing row is in its moment.
enum LandingPhase {
  /// Held in its place in "Pending", its edge closing in green.
  closing,

  /// In its day group, fading and rising in.
  settling,
}

/// The rows landing right now, by txid, and the clock that moves each one
/// from closing to settling to done. One per Activity screen.
class ActivityLandings {
  ActivityLandings({required this.onChanged});

  /// A phase moved: the screen rebuilds.
  final VoidCallback onChanged;

  /// How long a row holds its place while its edge closes, and a beat
  /// with the edge shut before it moves.
  static final Duration hold = LiveEdge.close + AppMotion.standard;

  /// The fade and rise in the day group.
  static const Duration settle = AppMotion.emphasized;

  final Map<String, LandingPhase> _phase = {};

  /// Where each row held stood in "Pending" when it confirmed.
  final Map<String, int> _slot = {};
  final Set<Timer> _timers = {};

  LandingPhase? phaseOf(String txid) => _phase[txid];

  bool get isEmpty => _phase.isEmpty;

  /// The rows held in "Pending" while their edge closes, with the place
  /// each stood at — lowest first.
  List<(String, int)> get closing => [
    for (final e in _phase.entries)
      if (e.value == LandingPhase.closing) (e.key, _slot[e.key] ?? 0),
  ]..sort((a, b) => a.$2.compareTo(b.$2));

  /// [slots] confirmed while the user watched them pending: txid → the
  /// place the row held in "Pending". A row already landing is left alone.
  void land(Map<String, int> slots) {
    final fresh = [
      for (final id in slots.keys)
        if (!_phase.containsKey(id)) id,
    ];
    if (fresh.isEmpty) return;
    for (final id in fresh) {
      _phase[id] = LandingPhase.closing;
      _slot[id] = slots[id]!;
    }
    onChanged();
    _after(hold, () {
      for (final id in fresh) {
        if (_phase.containsKey(id)) _phase[id] = LandingPhase.settling;
      }
      onChanged();
      _after(settle, () {
        for (final id in fresh) {
          _phase.remove(id);
          _slot.remove(id);
        }
        onChanged();
      });
    });
  }

  void _after(Duration d, VoidCallback f) {
    late final Timer timer;
    timer = Timer(d, () {
      _timers.remove(timer);
      f();
    });
    _timers.add(timer);
  }

  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }
}

/// A landing row in its new place: it fades in and rises the last few
/// pixels, once, as it mounts. Opacity and a transform only — the list's
/// layout is already final.
class SettleIn extends StatelessWidget {
  const SettleIn({super.key, required this.child});

  final Widget child;

  /// The rise, from just under its place.
  static const double rise = AppSpacing.sm;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween<double>(begin: 0, end: 1),
    duration: AppMotion.of(context, ActivityLandings.settle),
    curve: AppMotion.settle,
    builder: (context, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(
        offset: Offset(0, rise * (1 - t)),
        child: child,
      ),
    ),
    child: child,
  );
}
