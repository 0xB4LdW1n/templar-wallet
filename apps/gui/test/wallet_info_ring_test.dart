// Wallet info's wallet ring: how the wallet holds its keys, drawn, and each
// key of a multisig reachable arc by arc — under the pointer, with a tap on a
// phone, with the keyboard — naming that key and its fingerprint.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/wallet_info/wallet_info_screen.dart';
import 'package:templar_wallet/services/cosigner_label_store.dart';
import 'package:templar_wallet/shared/models/cosigner_label.dart';
import 'package:templar_wallet/shared/widgets/cards.dart';
import 'package:templar_wallet/shared/widgets/wallet_ring.dart';
import 'package:templar_wallet/theme/app_layout.dart';

Widget _host(
  String walletId,
  String type, {
  bool reduced = false,
  Size size = const Size(1400, 2400),
}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced, size: size),
    child: ChangeNotifierProvider<AppState>(
      create: (_) =>
          AppState()..setActiveWallet(walletId, name: 'W', type: type),
      child: WalletInfoScreen(bridge: MockWalletBridge()),
    ),
  ),
);

Future<void> _pump(
  WidgetTester t,
  String walletId,
  String type, {
  bool reduced = false,
  Size size = const Size(1400, 2400),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(_host(walletId, type, reduced: reduced, size: size));
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 500));
  }
  await t.pumpAndSettle();
}

/// [f] inside the card the ring stands in (the page lists the keys again
/// further down).
Finder _card(Finder f) => find.descendant(
  of: find.ancestor(
    of: find.byType(WalletRing),
    matching: find.byType(SectionCard),
  ),
  matching: f,
);

WalletRing _ring(WidgetTester t) =>
    t.widget<WalletRing>(find.byType(WalletRing));

/// The middle of arc [i] of [n], on the ring's stroke.
Offset _arc(WidgetTester t, int i, int n) {
  final box = t.getRect(find.byType(WalletRing));
  final ring = _ring(t);
  final r = (ring.size - ring.stroke) / 2;
  final turn = (i + 0.5) / n;
  final a = -3.141592653589793 / 2 + turn * 2 * 3.141592653589793;
  return box.center + Offset(r * _cos(a), r * _sin(a));
}

double _cos(double a) => Offset.fromDirection(a).dx;
double _sin(double a) => Offset.fromDirection(a).dy;

Future<TestGesture> _mouse(WidgetTester t) async {
  final g = await t.createGesture(kind: PointerDeviceKind.mouse);
  await g.addPointer(location: Offset.zero);
  addTearDown(g.removePointer);
  return g;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CosignerLabelStore.instance.clearCache();
  });

  group('a multisig', () {
    testWidgets('one arc a key, the key on this device lit, the quorum in '
        'words', (t) async {
      await _pump(t, 'wallet-2', 'Multisig');
      final ring = _ring(t);
      expect(ring.keys, 3);
      expect(ring.lit, [true, false, false]);
      expect(find.text('2 of 3'), findsOneWidget);
      expect(find.text('Keys to spend'), findsOneWidget);
      // The lit arc said in words.
      expect(find.text('Key 1 is on this device'), findsOneWidget);
      // A semantics label per arc.
      expect(
        find.bySemanticsLabel('Key 2 of 3, fingerprint f0b68896'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'Key 1 of 3, fingerprint 73c5da0a, on this device',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the pointer on an arc names its key and fingerprint', (
      t,
    ) async {
      await CosignerLabelStore.instance.saveOne(
        'wallet-2',
        const CosignerLabel(id: 'f0b68896', name: 'Anna’s phone'),
      );
      await _pump(t, 'wallet-2', 'Multisig');
      final mouse = await _mouse(t);

      await mouse.moveTo(_arc(t, 1, 3));
      await t.pumpAndSettle();
      expect(find.text('Anna’s phone'), findsOneWidget);
      expect(find.text('Key 2 of 3'), findsOneWidget);
      expect(_card(find.text('f0b68896')), findsOneWidget);
      expect(find.text("m/48'/1'/0'/2'"), findsWidgets);

      await mouse.moveTo(_arc(t, 2, 3));
      await t.pumpAndSettle();
      expect(_card(find.text('Key 3')), findsOneWidget);
      expect(find.text('One of 3 keys'), findsOneWidget);
      expect(_card(find.text('a1b2c3d4')), findsOneWidget);
      expect(find.text('Anna’s phone'), findsNothing);

      // Off the ring: back to what the ring says.
      await mouse.moveTo(const Offset(1300, 2300));
      await t.pumpAndSettle();
      expect(find.text('Key 1 is on this device'), findsOneWidget);
    });

    testWidgets('on a phone a tap names the key, a second tap lets it go', (
      t,
    ) async {
      AppLayout.debugMobileOverride = true;
      addTearDown(() => AppLayout.debugMobileOverride = null);
      await _pump(t, 'wallet-2', 'Multisig', size: const Size(411, 1800));
      expect(find.text('Tap an arc to see whose key it is'), findsOneWidget);

      await t.tapAt(_arc(t, 0, 3));
      await t.pumpAndSettle();
      expect(_card(find.text('73c5da0a')), findsOneWidget);
      expect(find.text('This wallet'), findsOneWidget);

      await t.tapAt(_arc(t, 0, 3));
      await t.pumpAndSettle();
      expect(find.text('This wallet'), findsNothing);
      expect(find.text('Key 1 is on this device'), findsOneWidget);
    });

    testWidgets('the keyboard moves arc to arc', (t) async {
      await _pump(t, 'wallet-2', 'Multisig');
      // Tab until an arc holds the focus: the first stop on the page.
      for (var i = 0; i < 6; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
        if (find.text('One of 3 keys').evaluate().isNotEmpty) break;
      }
      expect(_card(find.text('Key 1')), findsOneWidget);
      expect(find.text('This wallet'), findsOneWidget);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(_card(find.text('Key 2')), findsOneWidget);
      expect(_card(find.text('f0b68896')), findsOneWidget);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(_card(find.text('Key 3')), findsOneWidget);
    });

    testWidgets('under reduced motion an arc stands out at once', (t) async {
      await _pump(t, 'wallet-2', 'Multisig', reduced: true);
      expect(t.hasRunningAnimations, isFalse);
      final mouse = await _mouse(t);
      await mouse.moveTo(_arc(t, 1, 3));
      await t.pump();
      expect(t.hasRunningAnimations, isFalse);
      expect(_card(find.text('f0b68896')), findsOneWidget);
    });
  });

  testWidgets('a single key is the closed circle and its fingerprint', (
    t,
  ) async {
    await _pump(t, 'wallet-1', 'Software');
    final ring = _ring(t);
    expect(ring.keys, 1);
    expect(ring.quorum, 1);
    expect(ring.arcLabels, isNull);
    expect(_card(find.text('1 key')), findsOneWidget);
    expect(_card(find.text('On this device')), findsOneWidget);
    expect(_card(find.text('Key fingerprint')), findsOneWidget);
    expect(_card(find.text('deadbeef')), findsOneWidget);
  });

  testWidgets('a watch-only wallet is the dashed track', (t) async {
    await _pump(t, 'wallet-3', 'Watch-only');
    final ring = _ring(t);
    expect(ring.keys, 0);
    expect(_card(find.text('No key')), findsOneWidget);
    expect(_card(find.text('Watches only')), findsOneWidget);
    expect(_card(find.text('Watches the key')), findsOneWidget);
    expect(_card(find.text('deadbeef')), findsOneWidget);
  });
}
