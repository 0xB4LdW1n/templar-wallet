// The wallet list is where the app is entered, and almost always to get back
// into the same wallet. So the cursor starts on the wallet opened last and
// Enter opens it; the arrows move the cursor; 1–9 open a row outright. On a
// desktop the wallet under the cursor has the card's other half: its ring
// (how many keys, how many a spend needs) and Open.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/routes.dart';
import 'package:templar_wallet/bridge/bridge_provider.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/features/wallet_picker/models/wallet_summary.dart';
import 'package:templar_wallet/features/wallet_picker/wallet_picker_screen.dart';
import 'package:templar_wallet/services/wallet_customization_store.dart';
import 'package:templar_wallet/shared/widgets/wallet_ring.dart';
import 'package:templar_wallet/theme/app_layout.dart';

/// The mock bridge lists three wallets: Primary (wallet-1), Treasury 2-of-3
/// (wallet-2) and Cold Storage (wallet-3).
Future<AppState> _open(
  WidgetTester t, {
  Size? size = const Size(1280, 800),
}) async {
  if (size != null) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }
  final appState = AppState();
  final router = GoRouter(
    initialLocation: AppRoutes.walletPicker,
    routes: [
      GoRoute(
        path: AppRoutes.walletPicker,
        builder: (_, _) => const WalletPickerScreen(),
      ),
      GoRoute(
        path: AppRoutes.dashboard,
        builder: (_, _) => const Scaffold(body: Text('inside the wallet')),
      ),
      GoRoute(
        path: AppRoutes.send,
        builder: (_, s) =>
            Scaffold(body: Text('send · ${s.uri.queryParameters['payjoin']}')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: appState,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  // The mock answers after a short delay; the spinner keeps frames coming
  // until it does.
  await t.pump(const Duration(milliseconds: 600));
  await t.pumpAndSettle();
  return appState;
}

String _opened(Duration ago) => json.encode({
  'opened_at': DateTime.now().subtract(ago).millisecondsSinceEpoch,
});

/// Something in the register's half of the card: a wallet's row.
Finder _inRegister(Finder f) => find.descendant(
  of: find.byKey(WalletPickerScreen.registerKey),
  matching: f,
);

/// Something in the ring's half: the wallet under the cursor.
Finder _inDetail(Finder f) =>
    find.descendant(of: find.byKey(WalletPickerScreen.detailKey), matching: f);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the wallets are rows of one register, in a stable order', (
    t,
  ) async {
    await _open(t);
    final names = ['Primary', 'Treasury 2-of-3', 'Cold Storage'];
    for (final n in names) {
      expect(_inRegister(find.text(n)), findsOneWidget);
    }
    final tops = [
      for (final n in names) t.getTopLeft(_inRegister(find.text(n))).dy,
    ];
    expect(tops[0], lessThan(tops[1]));
    expect(tops[1], lessThan(tops[2]));
    // Names start on one line: a column to scan, not a grid to search.
    final lefts = {
      for (final n in names) t.getTopLeft(_inRegister(find.text(n))).dx,
    };
    expect(lefts, hasLength(1));
    // Each row leads with a circle round its kind's glyph; the one ring
    // beside them is the wallet under the cursor.
    expect(_inRegister(find.byType(WalletRing)), findsNWidgets(3));
    expect(_inDetail(find.byType(WalletRing)), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('the ring is the wallet under the cursor: its keys in words', (
    t,
  ) async {
    await _open(t);
    // A software wallet: one key, kept here.
    expect(_inDetail(find.text('Primary')), findsOneWidget);
    expect(find.text('1 key'), findsOneWidget);
    expect(find.text('On this device'), findsOneWidget);

    // A multisig: how many of its keys a spend needs.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(_inDetail(find.text('Treasury 2-of-3')), findsOneWidget);
    expect(_inDetail(find.text('Primary')), findsNothing);
    expect(find.text('2 of 3'), findsOneWidget);
    expect(find.text('Keys to spend'), findsOneWidget);

    // A wallet that only watches holds no key, and its ring says so.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(_inDetail(find.text('Cold Storage')), findsOneWidget);
    expect(find.text('No key'), findsOneWidget);
    expect(find.text('Watches only'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Open opens the wallet under the cursor', (t) async {
    final appState = await _open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-2');
    expect(find.text('inside the wallet'), findsOneWidget);
  });

  testWidgets('a wallet on its way open is not overtaken by another key', (
    t,
  ) async {
    final appState = await _open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyEvent(LogicalKeyboardKey.digit3);
    await t.pump(const Duration(milliseconds: 50));
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-1');
    expect(find.text('inside the wallet'), findsOneWidget);
  });

  testWidgets('with motion reduced the wallet opens with no ceremony', (
    t,
  ) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final appState = await _open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.digit2);
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-2');
    expect(find.text('inside the wallet'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('on a phone a wallet is one row, and a tap opens it', (t) async {
    AppLayout.debugMobileOverride = true;
    addTearDown(() => AppLayout.debugMobileOverride = null);
    SharedPreferences.setMockInitialValues({
      'wallet_custom_v1_wallet-2': _opened(const Duration(hours: 2)),
    });
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final appState = await _open(t, size: null);
    for (final n in ['Primary', 'Treasury 2-of-3', 'Cold Storage']) {
      expect(find.text(n), findsOneWidget);
    }
    // No card of two halves here: the row itself says when it was opened.
    expect(find.byKey(WalletPickerScreen.detailKey), findsNothing);
    expect(find.textContaining('Last opened'), findsOneWidget);
    expect(find.byType(WalletRing), findsNWidgets(3));
    await t.tap(find.text('Treasury 2-of-3'));
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-2');
    expect(t.takeException(), isNull);
  });

  testWidgets('Enter opens the wallet opened last', (t) async {
    SharedPreferences.setMockInitialValues({
      'wallet_custom_v1_wallet-1': _opened(const Duration(days: 3)),
      'wallet_custom_v1_wallet-2': _opened(const Duration(hours: 2)),
    });
    final appState = await _open(t);
    // The ring's half is that wallet's, and says it was the last one in.
    expect(_inDetail(find.text('Treasury 2-of-3')), findsOneWidget);
    expect(_inDetail(find.textContaining('Last opened')), findsOneWidget);
    expect(find.textContaining('Last opened'), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-2');
    expect(find.text('inside the wallet'), findsOneWidget);
  });

  testWidgets('with no wallet opened yet the cursor is on the first row', (
    t,
  ) async {
    final appState = await _open(t);
    expect(find.textContaining('Last opened'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-1');
  });

  testWidgets('the arrows move the cursor and stop at the ends', (t) async {
    final appState = await _open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-3');
  });

  testWidgets('a digit opens the row that carries it', (t) async {
    final appState = await _open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.digit2);
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-2');
  });

  testWidgets('a click opens the row it lands on', (t) async {
    final appState = await _open(t);
    await t.tap(find.text('Cold Storage'));
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-3');
  });

  testWidgets('a register longer than its card scrolls inside it, and the '
      'keyboard keeps its cursor in view', (t) async {
    final mock = walletBridge as MockWalletBridge;
    mock.extraWallets.addAll([
      for (var i = 4; i <= 9; i++)
        WalletSummary(
          id: 'wallet-$i',
          name: 'Savings $i',
          type: WalletType.singlesig,
          network: WalletNetwork.testnet,
          balanceSats: 0,
          txCount: 0,
          lastSyncAt: DateTime(2026),
        ),
    ]);
    addTearDown(mock.extraWallets.clear);
    final appState = await _open(t);
    final register = find.byKey(WalletPickerScreen.registerKey);
    final view = find.descendant(
      of: register,
      matching: find.byType(SingleChildScrollView),
    );
    // Nine wallets: more than the card's six rows, so the page has a search
    // field (and no digits: a digit typed there is part of a name).
    expect(find.byType(TextField), findsOneWidget);
    expect(_inRegister(find.text('1')), findsNothing);
    final card = t.getRect(register);

    for (var i = 0; i < 8; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
    }
    // The last row is the cursor's, the ring is its wallet's, and it stands
    // inside the card, which did not grow.
    final last = _inRegister(find.text('Cold Storage'));
    expect(_inDetail(find.text('Cold Storage')), findsOneWidget);
    expect(t.getRect(register), card);
    expect(t.getRect(last).bottom, lessThan(t.getRect(view).bottom));
    expect(t.getRect(last).top, greaterThan(t.getRect(view).top));
    // Back at the top the first row is in view again.
    for (var i = 0; i < 8; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pumpAndSettle();
    }
    final first = _inRegister(find.text('Primary'));
    expect(t.getRect(first).top, greaterThan(t.getRect(view).top));

    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(appState.activeWalletId, 'wallet-1');
    expect(t.takeException(), isNull);
  });

  test('stamping a wallet as opened keeps what was saved for it', () async {
    SharedPreferences.setMockInitialValues({
      'wallet_custom_v1_w': json.encode({'name': 'Vault', 'color': 0xFF3B82F6}),
    });
    final store = WalletCustomizationStore.instance;
    await store.markOpened('w');
    final c = await store.load('w');
    expect(c.nameOverride, 'Vault');
    expect(c.accentColor, 0xFF3B82F6);
    expect(c.lastOpenedAt, isNotNull);
  });

  // A payjoin left under way is where the wallet opens — except one the
  // user stopped and kept: that one waits for the user's decision in
  // Activity, and is never reopened (and so never sent) by itself.
  group('a payjoin under way', () {
    final mock = walletBridge as MockWalletBridge;
    tearDown(mock.dropPayjoinSessions);

    testWidgets('opens the wallet on it', (t) async {
      final id = mock.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
      );
      await _open(t);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(find.text('send · $id'), findsOneWidget);
    });

    testWidgets('one the user stopped and kept does not: the wallet opens '
        'as always, the dot stays', (t) async {
      mock.seedPayjoinSession(
        walletId: 'wallet-1',
        state: PayjoinState.waiting,
        cancelPending: true,
      );
      final app = await _open(t);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(find.text('inside the wallet'), findsOneWidget);
      expect(app.payjoinUnderWay, isTrue);
    });
  });
}
