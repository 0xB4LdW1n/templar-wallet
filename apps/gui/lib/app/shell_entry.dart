// Entering a wallet (design.md, "Motion"): the moment the shell takes over
// from the entry screen, once per wallet entered.
//
// Two things move, each once:
//   the plate's circle — the circle the entry screen just closed on the
//                        wallet is drawn again round the wallet's plate,
//                        one stroke from the top (`WalletRing.close`);
//   the accent         — the app's marks settle from the accent the app
//                        wore before (the entry screen's) into the
//                        wallet's colour (`AppMotion.emphasized`).
// Both start once the shell's page has come in, so the stroke is seen
// whole. An entry is the shell coming up with a wallet, or the wallet in it
// changing; a page change, a sync or any other rebuild is not one. Nothing
// here waits on anything the user does: the shell takes keys and taps from
// its first frame. Under reduced motion the circle stands closed and the
// accent is the wallet's at once.

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../shared/widgets/wallet_ring.dart';
import '../theme/app_colors.dart';
import '../theme/app_layout.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import 'app_state.dart';

class ShellEntry extends StatefulWidget {
  const ShellEntry({super.key, required this.walletId, required this.child});

  /// The wallet open in the shell. A new one is a new entry.
  final String? walletId;

  final Widget child;

  /// The plate's circle on entry, 0 to 1 once per wallet entered: what
  /// [WalletPlate] closes its circle with. Null outside a shell.
  static Animation<double>? circleOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_EntryScope>()?.circle;

  @override
  State<ShellEntry> createState() => _ShellEntryState();
}

class _ShellEntryState extends State<ShellEntry> with TickerProviderStateMixin {
  late final AnimationController _circle = AnimationController(
    vsync: this,
    duration: WalletRing.close,
  );
  late final AnimationController _tint = AnimationController(
    vsync: this,
    duration: AppMotion.emphasized,
  );

  /// The [AppColors.accentApplied] count an entry last tweened from, kept
  /// across shells: an accent applied once is tweened into once, so a
  /// wallet entered without a new accent (a protocol link) does not replay
  /// the last one.
  static int? _tweened;

  bool _entered = false;

  /// Counts the entries, so a wait set up for one is dropped by the next.
  int _entries = 0;

  /// The accent the tween starts from; null when there is none to run.
  Color? _from;

  /// The shell's page while it is still coming in, or the entry screen is
  /// still leaving over it: the entry waits on it.
  ModalRoute<Object?>? _route;

  /// The theme of the frame being tweened, by the colour it was built on.
  (Color, Brightness, bool)? _themeKey;
  ThemeData? _theme;

  bool _clearScheduled = false;

  @override
  void initState() {
    super.initState();
    _tint.addListener(_tick);
    _tint.addStatusListener((status) {
      if (status == AnimationStatus.completed) setState(() => _from = null);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_entered) {
      _entered = true;
      _enter();
    }
  }

  @override
  void didUpdateWidget(ShellEntry old) {
    super.didUpdateWidget(old);
    if (old.walletId != widget.walletId) _enter();
  }

  void _enter() {
    _stopWaiting();
    _tint.stop();
    if (widget.walletId == null || AppMotion.reduced(context)) {
      _circle.value = 1;
      _from = null;
      _tweened = AppColors.accentApplied;
      return;
    }
    _circle.value = 0;
    final applied = AppColors.accentApplied;
    final from = AppColors.previousAccent;
    _from = applied != _tweened && from != _target ? from : null;
    _tweened = applied;
    _tint.value = 0;
    // Wait for the page to come in — and for the entry screen, which leaves
    // over it, to be gone — so the stroke is seen whole. A page's
    // transition is wired only once it is in the navigator, so it is asked
    // after this first frame.
    final entry = ++_entries;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || entry != _entries) return;
      final route = ModalRoute.of(context);
      if (route != null && !_settled(route)) {
        _route = route;
        route.animation?.addListener(_onRoute);
        route.secondaryAnimation?.addListener(_onRoute);
      } else {
        _start();
      }
    });
  }

  /// The shell's page stands alone: it has come in, and nothing above it
  /// is still leaving.
  static bool _settled(ModalRoute<Object?> route) =>
      (route.animation?.isCompleted ?? true) &&
      (route.secondaryAnimation?.isDismissed ?? true);

  void _onRoute() {
    final route = _route;
    if (route == null) return;
    if (!_settled(route)) {
      _tick();
      return;
    }
    _stopWaiting();
    _start();
  }

  void _stopWaiting() {
    _route?.animation?.removeListener(_onRoute);
    _route?.secondaryAnimation?.removeListener(_onRoute);
    _route = null;
  }

  void _start() {
    if (!mounted) return;
    _circle.forward(from: 0);
    if (_from != null) _tint.forward(from: 0);
  }

  /// A frame of the entry: the shell is built again on it, so every mark
  /// that reads the accent is drawn in the tween's colour.
  void _tick() {
    if (mounted && _from != null) setState(() {});
  }

  Color get _target => context.read<AppState>().accent;

  @override
  void dispose() {
    _stopWaiting();
    _circle.dispose();
    _tint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ambient = Theme.of(context);
    final target = context.select<AppState, Color>((s) => s.accent);
    var data = ambient;
    final from = _from;
    if (from != null) {
      final colour = Color.lerp(
        from,
        target,
        AppMotion.settle.transform(_tint.value),
      )!;
      // Drawn for this frame only: what is built under the shell now takes
      // it, and once the frame is out the applied accent is back.
      AppColors.drawAccent(colour);
      if (!_clearScheduled) {
        _clearScheduled = true;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          _clearScheduled = false;
          AppColors.drawAccent(null);
        });
      }
      data = _themeOf(context, colour, ambient.brightness);
    }
    return _EntryScope(
      circle: _circle,
      child: Theme(data: data, child: widget.child),
    );
  }

  ThemeData _themeOf(BuildContext context, Color colour, Brightness b) {
    final key = (colour, b, AppLayout.isPhone(context));
    final cached = _theme;
    if (cached != null && _themeKey == key) return cached;
    _themeKey = key;
    return _theme = AppTheme.resolved(context, b);
  }
}

class _EntryScope extends InheritedWidget {
  const _EntryScope({required this.circle, required super.child});

  final Animation<double> circle;

  @override
  bool updateShouldNotify(_EntryScope old) => old.circle != circle;
}
