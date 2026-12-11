import 'package:flutter/material.dart';

import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import 'wallet_ring.dart';

/// A wallet's mark in the shell — the sidebar's switcher and the phone's
/// header: the glyph of its kind inside a circle in the wallet's own colour
/// (`WalletRing.mark`), the mark its row wears on the entry screen.
///
/// The glyph says what kind of wallet it is; the name beside it says which
/// one; the circle says it is this wallet, in the colour picked for it in
/// Settings (the brand crimson until then). It is the circle the entry
/// screen closed on the wallet as it was opened, and on entry the plate
/// draws it again, once ([drawn]).
class WalletPlate extends StatelessWidget {
  const WalletPlate({
    super.key,
    required this.icon,
    this.tint,
    this.size = 56,
    this.drawn,
  });

  final IconData icon;

  /// The wallet's own colour, drawn as the circle. Null — no wallet open —
  /// draws the circle in the firm hairline.
  final Color? tint;

  final double size;

  /// The circle being drawn on entry: one stroke from the top as this runs
  /// from 0 to 1 (`ShellEntry.circleOf`). Before it starts only the faint
  /// track stands; null draws the circle at rest.
  final Animation<double>? drawn;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final glyph = size >= 44
        ? 24.0
        : size >= 36
        ? AppSpacing.navIcon
        : AppSpacing.icon;
    final colour = tint ?? s.edgeStrong;
    final child = Icon(icon, size: glyph, color: s.inkSecondary);
    final drawn = this.drawn;
    if (drawn == null) {
      return WalletRing.mark(color: colour, size: size, child: child);
    }
    return _DrawnMark(drawn: drawn, colour: colour, size: size, child: child);
  }
}

/// The plate's circle on entry. Until the stroke starts it is the bare
/// track — the ring is put down only as it is drawn, so it does not draw
/// itself a second way first.
class _DrawnMark extends StatefulWidget {
  const _DrawnMark({
    required this.drawn,
    required this.colour,
    required this.size,
    required this.child,
  });

  final Animation<double> drawn;
  final Color colour;
  final double size;
  final Widget child;

  @override
  State<_DrawnMark> createState() => _DrawnMarkState();
}

class _DrawnMarkState extends State<_DrawnMark> {
  @override
  void initState() {
    super.initState();
    widget.drawn.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(_DrawnMark old) {
    super.didUpdateWidget(old);
    if (old.drawn != widget.drawn) {
      old.drawn.removeStatusListener(_onStatus);
      widget.drawn.addStatusListener(_onStatus);
    }
  }

  @override
  void dispose() {
    widget.drawn.removeStatusListener(_onStatus);
    super.dispose();
  }

  void _onStatus(AnimationStatus _) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final drawn = widget.drawn;
    if (drawn.status == AnimationStatus.dismissed && drawn.value == 0) {
      final s = AppScheme.of(context);
      return SizedBox.square(
        dimension: widget.size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            // The ring's own track: same stroke, same place.
            border: Border.all(color: s.edge, width: _stroke),
          ),
          child: Center(child: widget.child),
        ),
      );
    }
    return WalletRing.mark(
      color: widget.colour,
      size: widget.size,
      closing: drawn,
      child: widget.child,
    );
  }
}

/// `WalletRing.mark`'s stroke.
const double _stroke = 1.5;
