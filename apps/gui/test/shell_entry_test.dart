// Entering a wallet: the plate's circle is drawn once and the accent
// settles from the one the app wore before into the wallet's colour —
// once per entry, not on a page change and not when a sync rebuilds the
// shell; a wallet changed inside the shell is an entry again; under
// reduced motion both stand at their end at once.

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
import 'package:templar_wallet/shared/widgets/wallet_plate.dart';
import 'package:templar_wallet/shared/widgets/wallet_ring.dart';
import 'package:templar_wallet/theme/app_colors.dart';
import 'package:templar_wallet/theme/app_theme.dart';

const Color _green = Color(0xFF22A06B);

/// The app's accent as the shell's pages are drawn with it: the theme over
/// the routed page.
Color _accentOnPage(WidgetTester t) =>
    Theme.of(t.element(find.byKey(const Key('page')).last)).colorScheme.primary;

WalletPlate _plate(WidgetTester t) =>
    t.widget<WalletPlate>(find.byType(WalletPlate).first);

Future<(AppState, GoRouter)> _shell(
  WidgetTester t, {
  bool reduced = false,
}) async {
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final app = AppState();
  await app.setAutoSync(false);
  // As the entry screen does: back to the brand's accent, then the
  // wallet's own, then the wallet.
  app
    ..setAccent(null)
    ..setAccent(_green)
    ..setActiveWallet('wallet-1', name: 'Primary', type: 'Standard');
  Widget page(String name) =>
      SizedBox.expand(key: const Key('page'), child: Text(name));
  final router = GoRouter(
    initialLocation: '/a',
    routes: [
      ShellRoute(
        builder: (_, state, child) =>
            AppShell(currentPath: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/a', builder: (_, _) => page('Page A')),
          GoRoute(path: '/b', builder: (_, _) => page('Page B')),
        ],
      ),
    ],
  );
  await t.pumpWidget(
    ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp.router(
        theme: AppTheme.dark(),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
      ),
    ),
  );
  // The entry starts once the shell's page stands alone (after its first
  // frame); the stroke's first frame follows.
  await t.pump();
  await t.pump();
  return (app, router);
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PriceService.instance.debugSetPrice(0);
    PayjoinReceiver.debugReset();
  });
  tearDown(() => AppColors.applyAccent(null));

  testWidgets('the plate draws its circle once on entry', (t) async {
    final (app, router) = await _shell(t);
    final circle = _plate(t).drawn!;
    // The plate wears the wallet's circle round its glyph, in its colour.
    expect(_plate(t).tint, _green);
    await t.pump(const Duration(milliseconds: 120));
    expect(circle.value, greaterThan(0));
    expect(circle.value, lessThan(1));
    final ring = t.widget<WalletRing>(
      find.descendant(
        of: find.byType(WalletPlate).first,
        matching: find.byType(WalletRing),
      ),
    );
    expect(ring.closing, same(circle));
    expect(ring.color, _green);
    await t.pump(WalletRing.close);
    expect(circle.value, 1);
    expect(circle.isCompleted, isTrue);
    await t.pumpAndSettle();

    // Another page: the same shell, the circle stays drawn.
    final seen = <double>[];
    circle.addListener(() => seen.add(circle.value));
    router.go('/b');
    await t.pump();
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Page B'), findsOneWidget);
    expect(_plate(t).drawn, same(circle));
    expect(circle.value, 1);

    // A sync rebuilds the shell: still nothing drawn again.
    app.setSyncState(SyncState.syncing);
    await t.pump(const Duration(milliseconds: 50));
    app.setSyncState(SyncState.synced);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(circle.value, 1);
    expect(seen, isEmpty);

    // Another wallet inside the shell is an entry again.
    app.setActiveWallet('wallet-2', name: 'Treasury', type: 'Multisig');
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(circle.value, greaterThan(0));
    expect(circle.value, lessThan(1));
    await t.pump(WalletRing.close);
    expect(circle.value, 1);
    await t.pumpAndSettle();
  });

  testWidgets('the accent tweens from the last one to the wallet\'s', (
    t,
  ) async {
    await _shell(t);
    // First frame: still the accent the app wore before.
    expect(_accentOnPage(t), AppColors.accentDefault);
    await t.pump(const Duration(milliseconds: 90));
    final mid = _accentOnPage(t);
    expect(mid, isNot(AppColors.accentDefault));
    expect(mid, isNot(_green));
    // Between the two, channel by channel.
    expect(mid.g, greaterThan(AppColors.accentDefault.g));
    expect(mid.g, lessThan(_green.g));
    expect(mid.r, lessThan(AppColors.accentDefault.r));
    expect(mid.r, greaterThan(_green.r));
    // Outside the frame being drawn the applied accent stands.
    expect(AppColors.accent, _green);
    await t.pumpAndSettle();
    expect(_accentOnPage(t), _green);
    expect(AppColors.accent, _green);
  });

  testWidgets('a page change does not tween the accent again', (t) async {
    final (_, router) = await _shell(t);
    await t.pumpAndSettle();
    router.go('/b');
    await t.pump();
    expect(_accentOnPage(t), _green);
    await t.pump(const Duration(milliseconds: 90));
    expect(_accentOnPage(t), _green);
    await t.pumpAndSettle();
  });

  testWidgets('reduced motion: the circle stands closed, the accent is the '
      'wallet\'s at once', (t) async {
    await _shell(t, reduced: true);
    expect(_plate(t).drawn!.value, 1);
    expect(_accentOnPage(t), _green);
    await t.pump(const Duration(milliseconds: 16));
    expect(_plate(t).drawn!.value, 1);
    expect(_accentOnPage(t), _green);
    await t.pumpAndSettle();
  });
}
