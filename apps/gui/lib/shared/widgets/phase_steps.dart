import 'package:flutter/material.dart';

import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'seal_mark.dart';

/// One step of a [PhaseSteps] row.
class PhaseStep {
  const PhaseStep(this.label, {this.signature = false});

  final String label;

  /// The step is a signature: once done it wears the seal, stamped, instead
  /// of the check — one stamp per signature, so a flow that signs twice
  /// shows two.
  final bool signature;
}

/// Where a signing flow is, as a row of steps: a check (or the seal, on a
/// signature) for each one done, a spinner on the current one while it
/// runs, a dot for each still to come. Wraps on a narrow sheet.
class PhaseSteps extends StatelessWidget {
  const PhaseSteps({
    super.key,
    required this.steps,
    required this.current,
    this.busy = false,
    this.dense = false,
    required this.semanticLabel,
  });

  final List<PhaseStep> steps;

  /// Index of the step under way; [steps]`.length` when every one is done.
  final int current;

  /// The current step is running.
  final bool busy;

  /// Shorter rules between the steps, for a row of four on a phone.
  final bool dense;

  /// The row in one sentence for a screen reader ("Signed; broadcast next").
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    Widget step(PhaseStep p, {required bool done, required bool now}) {
      final Widget mark;
      if (done && p.signature) {
        mark = const SealMark(stamped: true, size: AppSpacing.iconSmall);
      } else if (done) {
        // A step that landed: the check in the success green.
        mark = Icon(Icons.check, size: AppSpacing.iconSmall, color: s.success);
      } else if (now && busy) {
        mark = SizedBox(
          width: 12,
          height: 12,
          // A spinner is a small glyph: the wallet's accent (design.md, "The
          // accent"). Green is for a step that landed.
          child: CircularProgressIndicator(
            strokeWidth: 1.5,
            valueColor: AlwaysStoppedAnimation(s.accentGlyph),
          ),
        );
      } else {
        mark = Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: now ? s.ink : s.inkFaint,
            borderRadius: BorderRadius.circular(999),
          ),
        );
      }
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: AppSpacing.iconSmall,
            height: AppSpacing.iconSmall,
            child: Center(child: mark),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            p.label,
            style: AppTypography.label.copyWith(
              color: done
                  ? s.inkSecondary
                  : now
                  ? s.ink
                  : s.inkFaint,
            ),
          ),
        ],
      );
    }

    final rule = dense ? AppSpacing.md : AppSpacing.xl;
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: AppSpacing.sm,
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: dense ? AppSpacing.sm : AppSpacing.md,
                ),
                child: SizedBox(
                  width: rule,
                  child: Divider(height: 1, thickness: 1, color: s.edge),
                ),
              ),
            step(steps[i], done: i < current, now: i == current),
          ],
        ],
      ),
    );
  }
}
