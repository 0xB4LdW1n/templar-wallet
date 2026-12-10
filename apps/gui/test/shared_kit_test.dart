// Shared-kit leaf widgets: the width-safety guarantees every screen relies
// on. Phone-only metrics key off dart:io's Platform and cannot be exercised
// here; these cover the ungated behaviour that must hold on every platform.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/shared/widgets/badges.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';
import 'package:templar_wallet/shared/widgets/hex_text.dart';
import 'package:templar_wallet/shared/widgets/live_edge.dart';
import 'package:templar_wallet/shared/widgets/phase_steps.dart';
import 'package:templar_wallet/theme/app_colors.dart';
import 'package:templar_wallet/theme/app_layout.dart';
import 'package:templar_wallet/theme/app_scheme.dart';
import 'package:templar_wallet/theme/app_theme.dart';

Widget _host(Widget child) => MaterialApp(
  theme: AppTheme.dark(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('middle ellipsis', () {
    const txid =
        'abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890';

    test('standard form keeps 12 and 8', () {
      expect(middleEllipsis(txid), 'abcdef123456…34567890');
      expect(middleEllipsis('short'), 'short');
    });

    test('fit never exceeds the budget and keeps both ends', () {
      for (final budget in [8, 12, 21, 40, 64, 80]) {
        final out = fitMiddleEllipsis(txid, budget);
        expect(
          out.length,
          lessThanOrEqualTo(budget < 9 ? 9 : budget),
          reason: 'budget $budget',
        );
        expect(out, startsWith('abcd'));
        expect(out, endsWith('7890'));
      }
      expect(fitMiddleEllipsis(txid, 64), txid);
    });
  });

  testWidgets('StatusBadge shrinks its label instead of overflowing', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const SizedBox(
          width: 40,
          child: Row(
            children: [
              Flexible(
                child: StatusBadge(
                  label: 'A very long status label',
                  variant: BadgeVariant.success,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(StatusBadge)).width,
      lessThanOrEqualTo(40),
    );
  });

  testWidgets('PrimaryButton ellipsises an icon+label in a narrow host', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 90,
          child: PrimaryButton(
            label: 'Copy address to clipboard',
            icon: Icons.copy,
            isFullWidth: true,
            onPressed: () {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Copy address to clipboard'), findsOneWidget);
  });

  testWidgets('SecondaryButton keeps a long label inside its tile', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 100,
          child: SecondaryButton(
            label: 'Share the signed transaction file',
            icon: Icons.share,
            isFullWidth: true,
            onPressed: () {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('HexText.fit collapses to the available width', (tester) async {
    const txid =
        'abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890';
    await tester.pumpWidget(
      _host(const SizedBox(width: 120, child: HexText(txid, fit: true))),
    );
    expect(tester.takeException(), isNull);
    final rich = tester.widget<Text>(find.byType(Text));
    final shown = rich.textSpan!.toPlainText();
    expect(shown, startsWith('abcd'));
    expect(shown, endsWith('7890'));
    expect(shown, contains('…'));
    expect(shown.length, lessThan(txid.length));
  });

  // The owner's rule (design.md, "Motion"): what runs wears the wallet's
  // colour, the one chosen in Settings; green is for what landed.
  group('live edge and steps: accent while running, green once landed', () {
    const blue = Color(0xFF2563EB);
    setUp(() => AppColors.applyAccent(blue));
    tearDown(() => AppColors.applyAccent(null));

    for (final phone in [false, true]) {
      testWidgets('a dialog\'s edge, ${phone ? 'phone sheet' : 'desktop'}', (
        tester,
      ) async {
        AppLayout.debugMobileOverride = phone;
        addTearDown(() => AppLayout.debugMobileOverride = null);
        Future<LiveEdge> edgeOf(LiveEdgeMode mode, {Color? given}) async {
          await tester.pumpWidget(
            _host(
              AppDialog(
                title: const Text('Signing'),
                content: const Text('A transaction'),
                edge: mode,
                edgeColor: given,
              ),
            ),
          );
          return tester.widget<LiveEdge>(find.byType(LiveEdge));
        }

        final working = await edgeOf(LiveEdgeMode.working);
        final s = AppScheme.of(tester.element(find.byType(AppDialog)));
        expect(s.accent, blue);
        expect(working.color, s.accent);
        expect(working.color, isNot(s.success));
        expect((await edgeOf(LiveEdgeMode.done)).color, s.success);
        // A dialog that names its own hue keeps it.
        expect(
          (await edgeOf(LiveEdgeMode.done, given: s.inkSecondary)).color,
          s.inkSecondary,
        );
      });
    }

    testWidgets('the steps: a spinner in the accent, ticks in green', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const PhaseSteps(
            steps: [PhaseStep('Check'), PhaseStep('Send')],
            current: 1,
            busy: true,
            semanticLabel: 'Checked; sending',
          ),
        ),
      );
      final s = AppScheme.of(tester.element(find.byType(PhaseSteps)));
      final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );
      expect(spinner.valueColor?.value, s.accentGlyph);
      expect(spinner.valueColor?.value, isNot(s.success));
      expect(tester.widget<Icon>(find.byIcon(Icons.check)).color, s.success);
    });
  });
}
