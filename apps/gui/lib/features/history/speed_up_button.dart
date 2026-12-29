// The fee bump's own controls and glyph.
//
import 'package:flutter/material.dart';

import '../../shared/widgets/buttons.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';

/// Two lightning bolts side by side: "faster". Drawn at an icon's [size].
class DoubleBolt extends StatelessWidget {
  const DoubleBolt({super.key, this.size = AppSpacing.iconSmall, this.color});

  final double size;

  /// The bolt's ink; the scheme's bump yellow when null.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? AppScheme.of(context).boostGlyph;
    // A bolt takes the middle two fifths of its icon box: two of them, set
    // a third of a box apart, read as one double mark.
    return SizedBox(
      width: size * 1.08,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -size * 0.16,
            top: 0,
            child: Icon(Icons.bolt, size: size, color: ink),
          ),
          Positioned(
            left: size * 0.22,
            top: 0,
            child: Icon(Icons.bolt, size: size, color: ink),
          ),
        ],
      ),
    );
  }
}

/// "Speed up": the secondary button with the yellow double bolt.
class SpeedUpButton extends StatelessWidget {
  const SpeedUpButton({
    super.key,
    required this.onPressed,
    this.label = 'Speed up',
    this.isLoading = false,
    this.isFullWidth = false,
    this.dense = true,
  });

  /// Null when the transaction cannot be sped up (the reason goes in the
  /// caller's tooltip).
  final VoidCallback? onPressed;
  final String label;
  final bool isLoading;
  final bool isFullWidth;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    return SecondaryButton(
      label: label,
      leading: DoubleBolt(
        size: phone && !dense ? 20 : AppSpacing.iconSmall,
        color: onPressed == null ? s.inkFaint : s.boostGlyph,
      ),
      dense: dense,
      isLoading: isLoading,
      isFullWidth: isFullWidth,
      onPressed: onPressed,
    );
  }
}

/// A completed fee bump opens its details. The check marks the fee change,
/// while confirmation is shown separately on the transaction row.
class SpedUpButton extends StatelessWidget {
  const SpedUpButton({
    super.key,
    required this.onPressed,
    this.label = 'Sped up',
    this.isFullWidth = false,
  });

  final VoidCallback onPressed;
  final String label;
  final bool isFullWidth;

  @override
  Widget build(BuildContext context) => SecondaryButton(
    label: label,
    icon: Icons.check,
    dense: true,
    isFullWidth: isFullWidth,
    onPressed: onPressed,
  );
}
