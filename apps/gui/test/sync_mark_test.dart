// The sync state's mark: a stroke runs round it while a sync runs (in the
// accent), closes once in green when the sync went through and settles
// into the green dot; a failed or partial sync never closes and ends on
// its own dot. Under reduced motion there is no close at all. The shell's
// footer wears it in place of a spinner.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/shell.dart';
import 'package:templar_wallet/features/receive/payjoin_receiver.dart';
import 'package:templar_wallet/services/price_service.dart';
import 'package:templar_wallet/shared/widgets/live_edge.dart';
import 'package:templar_wallet/shared/widgets/sync_mark.dart';
import 'package:templar_wallet/theme/app_colors.dart';
import 'package:templar_wallet/theme/app_scheme.dart';
import 'package:templar_wallet/theme/app_theme.dart';

const AppScheme _s = AppScheme.forBrightness(Brightness.dark);

/// A [SyncMark] whose state the test moves.
class _Host extends StatefulWidget {
  const _Host({required this.reduced});
  final bool reduced;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  SyncState state = SyncState.idle;

  void set(SyncState next) => setState(() => state = next);

  @override
  Widget build(BuildContext context) {
    final (color, _) = syncStatusPresentation(_s, state, null);
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: widget.reduced),
      child: Center(
        child: SyncMark(state: state, color: color),
      ),
    );
  }
}

Future<_HostState> _host(WidgetTester t, {bool reduced = false}) async {
  await t.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: _Host(reduced: reduced),
    ),
  );
  return t.state<_HostState>(find.byType(_Host));
}

LiveEdge _edge(WidgetTester t) => t.widget<LiveEdge>(
  find.descendant(of: find.byType(SyncMark), matching: find.byType(LiveEdge)),
);

/// The dot's opacity and colour.
(double, Color) _dot(WidgetTester t) {
  final dot = find.descendant(
    of: find.byType(SyncMark),
    matching: find.byWidgetPredicate(
      (w) =>
          w is Container &&
          (w.decoration as BoxDecoration?)?.shape == BoxShape.circle,
    ),
  );
  final opacity = t
      .widget<Opacity>(
        find.ancestor(of: dot, matching: find.byType(Opacity)).first,
      )
      .opacity;
  final color = (t.widget<Container>(dot).decoration! as BoxDecoration).color!;
  return (opacity, color);
}

/// Every mode the mark's edge took over [ms] of frames.
Future<Set<LiveEdgeMode>> _modesOver(WidgetTester t, int ms) async {
  final seen = <LiveEdgeMode>{_edge(t).mode};
  for (var left = ms; left > 0; left -= 20) {
    await t.pump(const Duration(milliseconds: 20));
    seen.add(_edge(t).mode);
  }
  return seen;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  // This file is about the motion itself.
  setUp(() => LiveEdge.debugStill = false);
  tearDown(() => LiveEdge.debugStill = true);

  testWidgets('a stroke runs round the mark while a sync runs', (t) async {
    final host = await _host(t);
    expect(_edge(t).mode, LiveEdgeMode.off);
    expect(_dot(t).$1, 1);

    host.set(SyncState.syncing);
    await t.pump();
    expect(_edge(t).mode, LiveEdgeMode.working);
    // In the accent: it is the app at work, not yet a result.
    expect(_edge(t).color, _s.accentGlyph);
    expect(_dot(t).$1, 0);
    // Live: it keeps running for as long as the sync does.
    expect(await _modesOver(t, 3000), {LiveEdgeMode.working});
    expect(t.binding.hasScheduledFrame, isTrue);

    // Done: unmount, so the loop does not outlive the test.
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a sync that went through closes in green, then the dot stands', (
    t,
  ) async {
    final host = await _host(t);
    host.set(SyncState.syncing);
    await t.pump(const Duration(milliseconds: 400));

    host.set(SyncState.synced);
    await t.pump();
    expect(_edge(t).mode, LiveEdgeMode.done);
    expect(_edge(t).color, _s.success);
    // Mid-close: the circle, not yet the dot.
    await t.pump(LiveEdge.close ~/ 2);
    expect(_edge(t).mode, LiveEdgeMode.done);
    expect(_dot(t).$1, 0);

    await t.pumpAndSettle();
    expect(_edge(t).mode, LiveEdgeMode.off);
    final (opacity, color) = _dot(t);
    expect(opacity, 1);
    expect(color, _s.success);
  });

  for (final failed in const [SyncState.error, SyncState.warning]) {
    testWidgets('a ${failed.name} sync does not close: its own dot stands', (
      t,
    ) async {
      final host = await _host(t);
      host.set(SyncState.syncing);
      await t.pump(const Duration(milliseconds: 400));

      host.set(failed);
      await t.pump();
      final modes = await _modesOver(t, 1200);
      expect(modes, isNot(contains(LiveEdgeMode.done)));
      // The circle never turned green either.
      expect(_edge(t).color, isNot(_s.success));
      await t.pumpAndSettle();
      expect(_edge(t).mode, LiveEdgeMode.off);
      final (opacity, color) = _dot(t);
      expect(opacity, 1);
      expect(color, failed == SyncState.error ? _s.danger : _s.warning);
    });
  }

  testWidgets('reduced motion: a still stroke, then the dot at once', (
    t,
  ) async {
    final host = await _host(t, reduced: true);
    host.set(SyncState.syncing);
    await t.pump();
    expect(_edge(t).mode, LiveEdgeMode.working);
    // Its still frame: nothing loops.
    expect(t.binding.hasScheduledFrame, isFalse);

    host.set(SyncState.synced);
    await t.pump();
    expect(_edge(t).mode, LiveEdgeMode.off);
    expect(_dot(t), (1.0, _s.success));
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the shell footer wears the mark, not a spinner', (t) async {
    SharedPreferences.setMockInitialValues({});
    PriceService.instance.debugSetPrice(0);
    PayjoinReceiver.debugReset();
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    addTearDown(() => AppColors.applyAccent(null));
    final app = AppState()
      ..setActiveWallet('wallet-1', name: 'Primary', type: 'Standard');
    await app.setAutoSync(false);
    final router = GoRouter(
      initialLocation: '/a',
      routes: [
        ShellRoute(
          builder: (_, state, child) =>
              AppShell(currentPath: state.uri.path, child: child),
          routes: [GoRoute(path: '/a', builder: (_, _) => const Text('A'))],
        ),
      ],
    );
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp.router(theme: AppTheme.dark(), routerConfig: router),
      ),
    );
    await t.pumpAndSettle();
    app.setSyncState(SyncState.syncing);
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(SyncMark), findsOneWidget);
    expect(_edge(t).mode, LiveEdgeMode.working);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    app.setSyncState(SyncState.synced);
    await t.pump();
    expect(_edge(t).mode, LiveEdgeMode.done);
    await t.pumpAndSettle();
    expect(_edge(t).mode, LiveEdgeMode.off);
  });
}
