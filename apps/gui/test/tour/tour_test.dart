// Headless screenshot tour — every screen of the app, desktop or phone, in
// seconds and without a device. Not a test of anything: each step is
// best-effort and logs a MISS instead of failing. Skipped unless asked for:
//
//   flutter test test/tour/tour_test.dart --dart-define=TOUR=/abs/out/dir
//     [--dart-define=TOUR_FORM=phone]      desktop (default) | phone
//     [--dart-define=TOUR_THEME=light]     dark (default) | light
//     [--dart-define=TOUR_SCENES=send,utxos]
//     [--dart-define=TOUR_TALL=true]       a tall window, to see whole pages
//     [--dart-define=TOUR_WIDTH=1024]      the desktop window's width (1280)
//
// Runs on the mock bridge (every widget test does). The phone form reaches
// the `AppLayout.isPhone` trees through `AppLayout.debugMobileOverride`.
// `integration_test/screenshots_test.dart` stays the source of the manuals'
// pictures: it drives the real desktop runner.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/router.dart';
import 'package:templar_wallet/app/routes.dart';
import 'package:templar_wallet/app/shell.dart' show syncActiveWallet;
import 'package:templar_wallet/bridge/bridge_provider.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/create_wallet/models/new_wallet_draft.dart';
import 'package:templar_wallet/features/history/models/transaction.dart';
import 'package:templar_wallet/features/receive/payjoin_receive_window.dart';
import 'package:templar_wallet/features/receive/payjoin_receiver.dart';
import 'package:templar_wallet/features/receive/receive_screen.dart';
import 'package:templar_wallet/features/send/models/payjoin.dart';
import 'package:templar_wallet/main.dart';
import 'package:templar_wallet/services/fee_bump_store.dart';
import 'package:templar_wallet/services/issued_asset_store.dart';
import 'package:templar_wallet/services/price_service.dart';
import 'package:templar_wallet/shared/widgets/app_password_gate.dart';
import 'package:templar_wallet/shared/widgets/live_edge.dart';
import 'package:templar_wallet/shared/widgets/value_chart.dart';
import 'package:templar_wallet/shared/widgets/wallet_plate.dart';
import 'package:templar_wallet/theme/app_layout.dart';
import 'package:templar_wallet/theme/app_typography.dart';

import '../test_fonts.dart';

const String _out = String.fromEnvironment('TOUR');
const String _form = String.fromEnvironment(
  'TOUR_FORM',
  defaultValue: 'desktop',
);
const String _theme = String.fromEnvironment(
  'TOUR_THEME',
  defaultValue: 'dark',
);
const String _scenes = String.fromEnvironment(
  'TOUR_SCENES',
  defaultValue: 'all',
);
const bool _tall = bool.fromEnvironment('TOUR_TALL');

/// The desktop window's width: 1280 unless `TOUR_WIDTH` says otherwise.
const int _width = int.fromEnvironment('TOUR_WIDTH', defaultValue: 1280);

bool get _phone => _form == 'phone';
bool _want(String scene) =>
    _scenes == 'all' || _scenes.split(',').contains(scene);

final GlobalKey _shotKey = GlobalKey();
const double _dpr = 2;
int _seq = 0;

/// A plausible 30-day BTC/EUR walk, seeded so every run draws the same chart.
String _priceSeries(int days) {
  final rnd = math.Random(7);
  final now = DateTime.now();
  final n = days <= 1 ? 48 : (days <= 0 ? 400 : math.min(days * 4, 360));
  final span = Duration(days: days <= 0 ? 900 : days);
  var price = 52000.0;
  final points = <List<num>>[];
  for (var i = 0; i < n; i++) {
    price *= 1 + (rnd.nextDouble() - 0.46) * 0.022;
    final t = now.subtract(span * ((n - 1 - i) / (n - 1)));
    points.add([t.millisecondsSinceEpoch, price]);
  }
  final scale = 68210.0 / price;
  return json.encode({
    'fetched_at': now.millisecondsSinceEpoch,
    'points': [
      for (final p in points) [p[0], p[1] * scale],
    ],
  });
}

Future<void> _loadIcons() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final file = File(
    '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (!file.existsSync()) return;
  final bytes = file.readAsBytesSync();
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  await loader.load();
}

Future<void> _wait(WidgetTester tester, [int ms = 600]) async {
  for (var i = 0; i < (ms / 100).ceil(); i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  final e = tester.takeException();
  if (e != null) debugPrint('EXC ${e.toString().split('\n').first}');
}

Future<void> _shot(WidgetTester tester, String name, {int settle = 500}) async {
  await _wait(tester, settle);
  final boundary =
      _shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _dpr);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File('$_out/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
  _seq++;
  debugPrint('SHOT $name');
}

Future<bool> _tapText(
  WidgetTester tester,
  String label, {
  int ms = 800,
  bool last = false,
}) async {
  final finder = find.text(label).hitTestable();
  if (finder.evaluate().isEmpty) {
    debugPrint('MISS text "$label"');
    return false;
  }
  await tester.tap(last ? finder.last : finder.first, warnIfMissed: false);
  await _wait(tester, ms);
  return true;
}

Future<bool> _tapIcon(
  WidgetTester tester,
  IconData icon, {
  int ms = 800,
}) async {
  final finder = find.byIcon(icon).hitTestable();
  if (finder.evaluate().isEmpty) {
    debugPrint('MISS icon $icon');
    return false;
  }
  await tester.tap(finder.first, warnIfMissed: false);
  await _wait(tester, ms);
  return true;
}

/// Taps the control whose tooltip is [message] (an icon button is named by
/// its tooltip, and the same glyph can sit in the sidebar too).
Future<bool> _tapTooltip(
  WidgetTester tester,
  String message, {
  int ms = 800,
}) async {
  final finder = find.byTooltip(message).hitTestable();
  if (finder.evaluate().isEmpty) {
    debugPrint('MISS tooltip "$message"');
    return false;
  }
  await tester.tap(finder.first, warnIfMissed: false);
  await _wait(tester, ms);
  return true;
}

Future<void> _go(WidgetTester tester, String route, {int ms = 1200}) async {
  appRouter.go(route);
  await _wait(tester, ms);
}

Future<bool> _type(WidgetTester tester, String hint, String text) async {
  var field = find.ancestor(
    of: find.text(hint),
    matching: find.byType(TextField),
  );
  if (field.evaluate().isEmpty && find.text(hint).evaluate().isNotEmpty) {
    // A label above its field (design.md): the field shares its column.
    field = find.descendant(
      of: find
          .ancestor(of: find.text(hint).first, matching: find.byType(Column))
          .first,
      matching: find.byType(TextField),
    );
  }
  if (field.evaluate().isEmpty) {
    debugPrint('MISS field "$hint"');
    return false;
  }
  await tester.enterText(field.first, text);
  await _wait(tester, 400);
  return true;
}

/// Scroll the page until [label] is on screen (a form taller than the
/// window). False when it does not exist.
Future<bool> _reveal(WidgetTester tester, String label) async {
  final finder = find.text(label);
  if (finder.evaluate().isEmpty) {
    debugPrint('MISS text "$label"');
    return false;
  }
  await tester.ensureVisible(finder.first);
  await _wait(tester, 400);
  return true;
}

Future<void> _scroll(WidgetTester tester, double dy) async {
  final scrollable = find.byType(Scrollable).hitTestable();
  if (scrollable.evaluate().isEmpty) return;
  await tester.drag(scrollable.first, Offset(0, dy), warnIfMissed: false);
  await _wait(tester, 500);
}

void main() {
  testWidgets('tour', (tester) async {
    Directory(_out).createSync(recursive: true);
    final previousShadows = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = previousShadows);
    for (final channel in ['messages', 'events']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel('com.llfbandit.app_links/$channel'),
        (_) async => null,
      );
    }
    AppLayout.debugMobileOverride = _phone ? true : null;
    addTearDown(() => AppLayout.debugMobileOverride = null);

    await loadTestFonts();
    await _loadIcons();
    // google_fonts registers each vendored face on first use, off the frame.
    // Ask for every one up front, so no shot is taken with a face missing.
    final faces = [
      AppTypography.body,
      AppTypography.label,
      AppTypography.mono,
      AppTypography.monoLarge,
    ];
    await tester.runAsync(() => GoogleFonts.pendingFonts(faces));

    SharedPreferences.setMockInitialValues({
      'pref_fiat_currency': 'EUR',
      'pref_first_run_seen': true,
      'pref_theme_mode': _theme,
      'pref_developer_mode': true,
      'pref_advanced_liquiddex_enabled': true,
      'pref_advanced_peg_enabled': true,
      'pref_advanced_loans_enabled': true,
      // What this device remembers about the mock wallets: when each was
      // last opened, and the colour the multisig was given in Settings.
      'wallet_custom_v1_wallet-1': json.encode({
        'opened_at': DateTime.now()
            .subtract(const Duration(hours: 2))
            .millisecondsSinceEpoch,
      }),
      'wallet_custom_v1_wallet-2': json.encode({
        'color': 0xFF3B82F6,
        'opened_at': DateTime.now()
            .subtract(const Duration(days: 3))
            .millisecondsSinceEpoch,
      }),
      // Two of the mock wallet's addresses carry a label the user wrote
      // (Receive writes them; the coin wall and list read them).
      'address_labels_v1': json.encode({
        'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx': 'Savings',
        'tb1q9d4ywgfnd8h43da5tpcxcn6ajv590cg6d3tg6a': 'Exchange withdrawals',
      }),
      // One of them was given a colour of its own (gold); the other is
      // grey, as every address is until it is coloured.
      'address_label_hues_v1': json.encode({
        'tb1q9d4ywgfnd8h43da5tpcxcn6ajv590cg6d3tg6a': 2,
      }),
      for (final d in const [1, 7, 30, 90, 365, 0])
        'price_history_v1_EUR_${d > 0 ? d : 'max'}': _priceSeries(d),
    });
    PriceService.instance.debugSetPrice(68210, currency: 'EUR');

    final size = _phone
        ? const Size(411, 914)
        : Size(_width.toDouble(), _tall ? 2200 : 800);
    tester.view.devicePixelRatio = _dpr;
    tester.view.physicalSize = size * _dpr;
    if (_phone) {
      const insets = FakeViewPadding(top: 24 * _dpr, bottom: 24 * _dpr);
      tester.view.padding = insets;
      tester.view.viewPadding = insets;
    }
    addTearDown(tester.view.reset);

    final appState = AppState();
    await tester.runAsync(() async {
      await appState.loadPrefs();
      try {
        appState.setLiquidNetworkInfo(await walletBridge.getLiquidNetwork());
      } catch (_) {}
    });
    if ((_theme == 'light') != (appState.themeMode == ThemeMode.light)) {
      appState.toggleTheme();
    }

    await tester.pumpWidget(
      RepaintBoundary(
        key: _shotKey,
        child: ChangeNotifierProvider.value(
          value: appState,
          child: const TemplarWalletApp(),
        ),
      ),
    );
    await _wait(tester, 2500);

    if (_want('welcome')) {
      await _go(tester, AppRoutes.welcome, ms: 1500);
      // The brand mark is the first image the app decodes, and a decode
      // needs real time, which pumping does not give it.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await _shot(tester, 'welcome');
      await _go(tester, AppRoutes.walletPicker, ms: 1500);
    }
    if (_want('picker')) {
      await _shot(tester, 'picker');
      if (!_phone) {
        // The ring follows the cursor: a multisig, then a wallet that only
        // watches, then back to the first row.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await _shot(tester, 'picker-multisig');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await _shot(tester, 'picker-watch-only');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await _wait(tester);
      }
    }

    // "Primary" is the mock wallet with Bitcoin and Liquid: the cursor is on
    // it, so on a desktop Open opens it; on a phone its row does.
    if (_phone) {
      await _tapText(tester, 'Primary', ms: 2500);
    } else {
      if (_want('picker')) {
        // The ring half-way closed on the wallet being opened.
        await tester.tap(find.text('Open'), warnIfMissed: false);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 40));
          if (find.text('Open').evaluate().isEmpty) break;
        }
        await _shot(tester, 'picker-opening', settle: 0);
        await _wait(tester, 2500);
      } else {
        await _tapText(tester, 'Open', ms: 2500);
      }
    }

    if (_want('entry') || _want('sync')) {
      // Entering a wallet: its plate draws the circle the entry screen closed
      // on it, and the accent settles from the entry screen's crimson into
      // the wallet's colour (the multisig wears blue). Then the sync's mark:
      // a stroke running round it, closing once the sync went through.
      if (_want('entry')) {
        await _go(tester, AppRoutes.walletPicker, ms: 1500);
        await tester.tap(
          find.text('Treasury 2-of-3').first,
          warnIfMissed: false,
        );
        // Until the plate's stroke is a quarter of the way round.
        for (var i = 0; i < 400; i++) {
          await tester.pump(const Duration(milliseconds: 10));
          final plates = find.byType(WalletPlate);
          final drawn = plates.evaluate().isEmpty
              ? null
              : tester.widget<WalletPlate>(plates.first).drawn;
          if (drawn != null && drawn.value >= 0.22) break;
        }
        await _shot(tester, 'entry-drawing', settle: 0);
        await _shot(tester, 'entry', settle: 1500);
      }
      if (_want('sync')) {
        // The tour draws live edges still; a shell opened after this is
        // drawn moving. Its own first sync ends first, then one more.
        LiveEdge.debugStill = false;
        await _go(tester, AppRoutes.walletPicker, ms: 1500);
        await _tapText(tester, 'Primary', ms: 2500);
        await _wait(tester, 3000);
        final synced = syncActiveWallet(appState, walletBridge);
        await _wait(tester, 700);
        await _shot(tester, 'sync-running', settle: 0);
        for (var i = 0; i < 400; i++) {
          if (appState.syncState != SyncState.syncing) break;
          await tester.pump(const Duration(milliseconds: 10));
        }
        // A sixth of the way into the close: the green stroke part round.
        await tester.pump(const Duration(milliseconds: 60));
        await _shot(tester, 'sync-closing', settle: 0);
        await _shot(tester, 'sync-done', settle: 1500);
        await synced;
        LiveEdge.debugStill = true;
      }
      if (!_want('sync')) {
        // Back on the wallet the rest of the tour is about.
        await _go(tester, AppRoutes.walletPicker, ms: 1500);
        await _tapText(tester, 'Primary', ms: 2500);
      }
    }

    if (_want('dashboard')) {
      await _shot(tester, 'dashboard', settle: 1500);
      // The chain switch narrows the whole hero: figure, label and chart.
      if (await _tapText(tester, _phone ? 'BTC' : 'Bitcoin', ms: 900)) {
        await _shot(tester, 'dashboard-btc');
        await _tapText(tester, 'All', ms: 900);
      }
      if (!_tall) {
        await _scroll(tester, -520);
        await _shot(tester, 'dashboard-2');
        await _scroll(tester, -520);
        await _shot(tester, 'dashboard-3');
      }
      // A token opens in the detail dialog, the one a transaction opens in.
      if (await _reveal(tester, 'Tether USD (Liquid)') &&
          await _tapText(tester, 'Tether USD (Liquid)', ms: 1200)) {
        await _shot(tester, 'dashboard-token');
        await _tapText(tester, 'Close', ms: 800);
      }
    }

    // ── The Dashboard's moments: since the last visit, the count, the scrub ──
    // Scenes `moments` (the hero's line, a scrubbed chart, a mid-count frame)
    // and `moments-liquid` (Liquid's ring with a row lit, the dashed marks).
    if (_want('moments')) {
      // The last visit as this device would have kept it: Bitcoin held
      // 0.005 BTC less and two of its payments were not listed yet.
      String key(String chain, String net) => '$chain@$net';
      await tester.runAsync(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'balance_visit_v1_wallet-1',
          json.encode({
            key('bitcoin', 'bitcoin-testnet4'): 734567,
            key('liquid', 'liquid-testnet'): 500000,
          }),
        );
        await prefs.setString(
          'balance_visit_txids_v1_wallet-1',
          json.encode({
            key('bitcoin', 'bitcoin-testnet4'): ['1234567890abcdef' * 4],
            key('liquid', 'liquid-testnet'): [
              'fedcba0987654321' * 4,
              '775407c2d1e0f9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a0b9c8d70a4a7d',
            ],
          }),
        );
      });
      await _go(tester, AppRoutes.liquid, ms: 600);
      await _go(tester, AppRoutes.dashboard, ms: 2500);
      await _shot(tester, 'moments-since', settle: 1500);

      // The chart scrubbed: the hairline, the dot, the figure then.
      final chart = find.byType(ValueChart);
      if (chart.evaluate().isNotEmpty) {
        final r = tester.getRect(chart);
        final at = Offset(r.left + r.width * 0.35, r.center.dy);
        if (_phone) {
          final finger = await tester.startGesture(at + const Offset(80, 0));
          await finger.moveBy(const Offset(-40, 0));
          await finger.moveBy(const Offset(-40, 0));
          await _shot(tester, 'moments-scrub', settle: 300);
          await finger.up();
        } else {
          final mouse = await tester.createGesture(
            kind: ui.PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(at);
          await _shot(tester, 'moments-scrub', settle: 300);
          await mouse.removePointer();
        }
        await _wait(tester, 400);
      } else {
        debugPrint('MISS chart');
      }

      // A sync brings 0.0025 BTC while the page is open: the figure counts.
      Set<String> texts() => {
        for (final e in find.byType(Text).evaluate()) ?(e.widget as Text).data,
      };
      final before = texts();
      MockWalletBridge.debugExtraBtcSats = 250000;
      appState.bumpSync();
      var moved = false;
      for (var i = 0; i < 80 && !moved; i++) {
        await tester.pump(const Duration(milliseconds: 25));
        moved = texts().difference(before).any((t) => t.startsWith('€'));
      }
      await tester.pump(const Duration(milliseconds: 40));
      await _shot(tester, 'moments-count', settle: 0);
      await _wait(tester, 1200);
      await _shot(tester, 'moments-counted');
      MockWalletBridge.debugExtraBtcSats = 0;
    }

    if (_want('moments-liquid')) {
      // Liquid's ring: a row and its part light together; what has no price
      // is a dashed mark outside the ring.
      await _go(tester, AppRoutes.liquid, ms: 2500);
      final ring = find.byWidgetPredicate(
        (w) => w is CustomPaint && '${w.painter.runtimeType}' == '_RingPainter',
      );
      final tether = find.text('Tether USD (Liquid)');
      if (ring.evaluate().isEmpty) {
        debugPrint('MISS liquid ring');
      } else if (_phone) {
        // A finger pins a mark on the ring; its row is lit further down.
        final box = tester.getRect(ring.first);
        final marks =
            (tester.widget<CustomPaint>(ring.first).painter as dynamic).marks
                as int;
        final a = 0.5 * 2 * math.pi / marks;
        final r = box.width / 2 - 3;
        await tester.tapAt(
          box.center + Offset(math.sin(a) * r, -math.cos(a) * r),
        );
        await _shot(tester, 'moments-liquid-ring', settle: 400);
        await tester.dragUntilVisible(
          tether,
          find.byType(ListView).first,
          const Offset(0, -200),
        );
        await _shot(tester, 'moments-liquid-row', settle: 400);
      } else if (tether.evaluate().isEmpty) {
        debugPrint('MISS liquid row');
      } else {
        // The pointer on a row lights its mark; both in one frame.
        await Scrollable.ensureVisible(
          tester.element(tether.last),
          alignment: 0.95,
        );
        await _wait(tester, 300);
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        final mouse = await tester.createGesture(
          kind: ui.PointerDeviceKind.mouse,
        );
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(tether.last));
        await _shot(tester, 'moments-liquid-ring', settle: 400);
        await mouse.removePointer();
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic;
      }
    }

    if (_want('receive')) {
      await _go(tester, AppRoutes.receive, ms: 1600);
      await _shot(tester, 'receive');
      // The label prompt: the tag as it will be drawn, the field, the hues.
      if (await _tapText(tester, 'Add label', ms: 1000)) {
        await _type(tester, 'Rent, exchange, a name', 'Rent');
        await _shot(tester, 'receive-label');
        await _tapText(tester, 'Cancel', ms: 600);
      }
      await _go(tester, AppRoutes.receiveAddresses, ms: 1400);
      await _shot(tester, 'receive-addresses');
    }

    if (_want('payjoin-receive')) {
      // "Receive with Payjoin": the link being made (the code's loading,
      // two moments of it), the code and its mark arriving, the link ready.
      // The window is opened on a link held back, so the loading lasts as
      // long as the shots need; then the mock makes it, with a long note
      // so the code is as dense as a real v2 link's. Its link is printed,
      // so a decoder can be checked against the shot.
      final mock = walletBridge as MockWalletBridge;
      final payer = mock.payjoinReceivePayerAfterRounds;
      mock.payjoinReceivePayerAfterRounds = null;
      await tester.runAsync(() => appState.setPayjoinReceiveEnabled(true));
      await _go(tester, AppRoutes.receive, ms: 1600);
      const amount = 40000;
      const note = 'December rent, flat 4B, Via Roma 12 Milano';
      final held = Completer<PayjoinReceiveSession>();
      final context = tester.element(find.byType(ReceiveScreen));
      unawaited(
        showPayjoinReceiveWindow(
          context,
          bridge: walletBridge,
          walletId: appState.activeWalletId!,
          making: held.future,
          amountSats: amount,
          label: note,
        ),
      );
      await _wait(tester, 900);
      await _shot(tester, 'payjoin-1-making', settle: 0);
      await _wait(tester, 800);
      await _shot(tester, 'payjoin-2-making-later', settle: 0);
      final made = PayjoinReceiver.instance.start(
        bridge: walletBridge,
        app: appState,
        walletId: appState.activeWalletId!,
        amountSats: amount,
        label: note,
      );
      held.complete(made);
      final codes = find.descendant(
        of: find.byType(PayjoinQr),
        matching: find.byType(QrImageView),
      );
      for (var i = 0; i < 40 && codes.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      // A third of the way into the code's arrival (its curve is fast).
      await tester.pump(const Duration(milliseconds: 40));
      await _shot(tester, 'payjoin-3-arriving', settle: 0);
      await _shot(tester, 'payjoin-4-link');
      final link = PayjoinReceiver.instance
          .sessionsOf(appState.activeWalletId!)
          .first
          .uri;
      debugPrint('PAYJOIN LINK (${link.length}) $link');
      await _tapText(tester, 'Cancel link', ms: 1200, last: true);
      mock.payjoinReceivePayerAfterRounds = payer;
      await tester.runAsync(() => appState.setPayjoinReceiveEnabled(false));
    }

    if (_want('send')) {
      await _go(tester, AppRoutes.send, ms: 1600);
      await _shot(tester, 'send-0-network');
      await _tapText(tester, 'Bitcoin', ms: 800);
      await _shot(tester, 'send-1-compose');
      // "Use my own address": one window, the addresses under their labels.
      if (await _tapTooltip(tester, 'Use my own address', ms: 1500) ||
          await _tapText(tester, 'My address', ms: 1500)) {
        await _shot(tester, 'send-1b-own-address');
        await _tapText(tester, 'Close', ms: 600);
      }
      await _type(
        tester,
        'Paste, scan or type',
        'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx',
      );
      await _type(tester, '0.00000000', '0.0025');
      await _shot(tester, 'send-2-compose-filled');
      await _reveal(tester, 'Continue');
      await _tapText(tester, 'Continue', ms: 800);
      // The coin picker opens inline in the Coins card.
      if (await _reveal(tester, 'Choose coins') &&
          await _tapText(tester, 'Choose coins', ms: 1600)) {
        await _reveal(tester, 'Back to automatic');
        await _shot(tester, 'send-2a-coins');
        // The same coins as notes, in the trays of their addresses.
        if (await _tapText(tester, 'Notes', ms: 800)) {
          await _shot(tester, 'send-2a-coins-notes');
          await _tapText(tester, 'List', ms: 600);
        }
        await _tapText(tester, 'Back to automatic', ms: 800);
      }
      // A custom rate reveals its field inline in the Fee card.
      if (await _reveal(tester, 'Custom') &&
          await _tapText(tester, 'Custom', ms: 800)) {
        await _shot(tester, 'send-2b-fee-custom');
        await _tapText(tester, 'Normal', ms: 600);
      }
      await _reveal(tester, 'Review');
      await _tapText(tester, 'Review', ms: 2500);
      await _shot(tester, 'send-3-review');
      // Sign and send: the PSBT's review, its signed copy, the receipt.
      if (await _reveal(tester, 'Sign and send') &&
          await _tapText(tester, 'Sign and send', ms: 1800)) {
        await _shot(tester, 'send-4-sign');
        // Signing asks for the app password first (the mock takes any).
        if (await _tapText(tester, 'Sign', ms: 1200, last: true) &&
            await _type(tester, 'Password', 'correct horse') &&
            await _tapText(tester, 'Sign', ms: 2200, last: true)) {
          await _shot(tester, 'send-5-signed');
          if (await _tapText(tester, 'Broadcast', ms: 2200, last: true)) {
            await _shot(tester, 'send-6-sent');
            await _tapText(tester, 'Done', ms: 800);
          } else {
            await _tapText(tester, 'Cancel', ms: 600);
          }
        } else {
          await _tapText(tester, 'Cancel', ms: 600);
        }
      }
    }

    if (_want('gate')) {
      // The password gate names the wallet it confirms for: the circle of
      // its colour round the glyph of its kind, its name, how its keys are
      // held and its fingerprint. Primary (one key), its recovery phrase's
      // gate, then the 2-of-3 multisig; then back to Primary.
      Future<void> gate(String name) async {
        final context = tester.element(find.byType(Scaffold).first);
        unawaited(
          showSpendPasswordGate(
            context,
            message:
                'Templar is about to sign this transaction with the key '
                'stored on this ${_phone ? 'device' : 'computer'}.',
          ),
        );
        await _shot(tester, name, settle: 900);
        await _tapText(tester, 'Cancel', ms: 600, last: true);
      }

      await _go(tester, AppRoutes.dashboard, ms: 1200);
      await gate('gate-single');
      await _go(tester, AppRoutes.settingsSecurity, ms: 1600);
      if (await _reveal(tester, 'Shows the words') &&
          await _tapText(tester, 'Shows the words', ms: 900)) {
        await _shot(tester, 'gate-seed');
        await _tapText(tester, 'Cancel', ms: 600, last: true);
      }
      await _go(tester, AppRoutes.walletPicker, ms: 1200);
      if (await _tapText(tester, 'Treasury 2-of-3', ms: 2500)) {
        await gate('gate-multisig');
        await _go(tester, AppRoutes.walletPicker, ms: 1200);
        await _tapText(tester, 'Primary', ms: 2500);
      }
    }

    for (final scene in const <List<String>>[
      ['activity', AppRoutes.history],
      ['utxos', AppRoutes.utxos],
      ['liquid', AppRoutes.liquid],
      ['liquidex', AppRoutes.swap],
      ['peg', AppRoutes.peg],
      ['loans', AppRoutes.loans],
      // The templar:// request screen with no link: its paste phase.
      ['protocol', AppRoutes.protocol],
      ['asset-ops', AppRoutes.assetOperations],
      ['issue', AppRoutes.issueAsset],
      ['wallet-info', AppRoutes.walletInfo],
      ['cosign', AppRoutes.cosign],
      ['settings', AppRoutes.settings],
      ['settings-network', AppRoutes.settingsNetwork],
      ['settings-security', AppRoutes.settingsSecurity],
      ['settings-appearance', AppRoutes.settingsAppearance],
      ['settings-advanced', AppRoutes.settingsAdvanced],
      ['settings-protocol', AppRoutes.settingsProtocol],
      ['settings-about', AppRoutes.settingsAbout],
    ]) {
      if (!_want(scene[0].split('-').first)) continue;
      await _go(tester, scene[1], ms: 1800);
      await _shot(tester, scene[0]);
      if (scene[0] == 'activity') {
        // A swap, a peg and a loan from the list, then the kind filter.
        for (final (row, name) in const [
          ('LiquiDEX swap', 'activity-swap'),
          ('Peg-in', 'activity-peg'),
          ('Loan SQ-42', 'activity-loan'),
        ]) {
          if (await _reveal(tester, row) && await _tapText(tester, row)) {
            await _shot(tester, name);
            await _tapText(tester, 'Close', last: true);
          }
        }
        // Back to the top of the page (the content column, not the
        // sidebar), where the filters are.
        await tester.dragFrom(
          Offset(_phone ? 200 : 900, 400),
          const Offset(0, 4000),
        );
        await _wait(tester, 600);
        if (await _tapText(tester, 'Pegs')) {
          await _shot(tester, 'activity-kind-pegs');
          await _tapText(tester, 'All', last: true);
        }
      }
      if (scene[0] == 'utxos') {
        if (await _tapText(tester, 'List') ||
            await _tapIcon(tester, Icons.view_list_outlined)) {
          await _shot(tester, 'utxos-list');
        }
        if (await _tapText(tester, 'Notes')) await _shot(tester, 'utxos-notes');
        // Desktop: a tray under the pointer shows its two controls, and so
        // does the note the pointer is on.
        final savings = find.text('Savings');
        if (!_phone && savings.evaluate().isNotEmpty) {
          final mouse = await tester.createGesture(
            kind: ui.PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(tester.getCenter(savings.first));
          await _shot(tester, 'utxos-tray-hover');
          // The tour taps like a finger, which turns hover highlights off:
          // a note only lights under a pointer in the mouse's own mode.
          FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.alwaysTraditional;
          await mouse.moveTo(
            tester.getCenter(savings.first) + const Offset(260, 0),
          );
          await _shot(tester, 'utxos-note-hover');
          await mouse.removePointer();
          FocusManager.instance.highlightStrategy =
              FocusHighlightStrategy.automatic;
          // The other chain's coins on the same wall (the switch is the
          // last "Liquid" on the page; the first is the sidebar's group).
          if (await _tapText(tester, 'Liquid', ms: 1500, last: true)) {
            await _shot(tester, 'utxos-notes-liquid');
            await _tapText(tester, 'Bitcoin', ms: 1500, last: true);
          }
        }
        // Desktop: selects the coin (the bar rises); phone: opens its sheet.
        await _wait(tester, 1500);
        // The label prompt, from a coin's own tag button (a note on the
        // desktop wall, a row on the phone).
        if (await _tapIcon(tester, Icons.sell_outlined)) {
          await _shot(tester, 'utxos-label');
          await _tapText(tester, 'Cancel');
        }
        if (await _tapText(tester, '0.00600000 BTC')) {
          await _shot(tester, 'utxos-coin');
          await _tapText(tester, _phone ? 'Close' : 'Clear');
        }
        // Phone: the checkbox selects and the bar rises over the list.
        final check = find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == 'Select',
        );
        if (_phone && check.evaluate().isNotEmpty) {
          await tester.tap(check.first, warnIfMissed: false);
          await _shot(tester, 'utxos-selected');
          await _tapText(tester, 'Clear');
        }
      }
      if (scene[0] == 'liquid') {
        // Record the mock wallet's issued token on this "device", so the
        // Issued assets block has a row, then come back to the page.
        await tester.runAsync(
          () => IssuedAssetStore.instance.saveIssuedAsset(
            'wallet-1',
            const IssuedAssetEntry(
              assetId: MockWalletBridge.mockIssuedAssetId,
              name: 'Templar test note',
              ticker: 'TMPL',
              tokenId: MockWalletBridge.mockIssuedTokenId,
              domain: 'templarwallet.dev',
            ),
          ),
        );
        await _go(tester, AppRoutes.dashboard, ms: 600);
        await _go(tester, AppRoutes.liquid, ms: 1800);
        await _shot(tester, 'liquid-issued');
        // Hover-free selection: tap a legend row of the split.
        await _reveal(tester, '100%');
        // The share is printed only in the legend, so it is a safe target.
        if (await _tapText(tester, '100%', ms: 600)) {
          await _shot(tester, 'liquid-split-selected');
          await _tapText(tester, '100%', ms: 400, last: true);
        }
        // The Issued assets block, then a token row opens the detail
        // dialog (a sheet on a phone).
        if (await _reveal(tester, 'Reissue')) {
          if (_phone) await _shot(tester, 'liquid-issued-block');
        }
        if (await _tapText(tester, 'Templar test note', last: true)) {
          await _shot(tester, 'liquid-detail');
          await _tapText(tester, 'Close', last: true);
        }
        await _reveal(tester, 'Tether USD (Liquid)');
        if (await _tapText(tester, 'Tether USD (Liquid)', last: true)) {
          await _shot(tester, 'liquid-detail-usdt');
          await _tapText(tester, 'Close', last: true);
        }
      }
      if (!_tall && !scene[0].startsWith('settings-')) {
        await _scroll(tester, -520);
        await _shot(tester, '${scene[0]}-2');
      }
    }

    // The coin screen in use: a selection across addresses (the counter at
    // the foot), the keys on the wall, a consolidation's review drawn as a
    // flow. Asked for by name only: `--dart-define=TOUR_SCENES=utxo-use`.
    if (_scenes.split(',').contains('utxo-use')) {
      await _go(tester, AppRoutes.utxos, ms: 1800);
      // The coin labels are read from a real file: give it real time.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await _wait(tester, 1200);
      if (!_phone) await _tapText(tester, 'Notes', ms: 800);
      // Three coins on three addresses.
      if (_phone) {
        // Only the checks on screen: a tap past the list's foot would land
        // on the tab bar.
        final checks = find
            .byWidgetPredicate(
              (w) => w is Semantics && w.properties.label == 'Select',
            )
            .hitTestable();
        for (final i in const [0, 1, 2]) {
          if (checks.evaluate().length <= i) break;
          await tester.tap(checks.at(i), warnIfMissed: false);
          await _wait(tester, 400);
        }
      } else {
        for (final amount in const [
          '0.00600000 BTC',
          '0.00334567 BTC',
          '0.00200000 BTC',
        ]) {
          // The note, not its card's head (the last match on the page),
          // scrolled into view first.
          final note = find.text(amount);
          if (note.evaluate().isNotEmpty) {
            await tester.ensureVisible(note.last);
            await _wait(tester, 300);
          }
          await _tapText(tester, amount, ms: 400, last: true);
        }
      }
      await _shot(tester, 'utxo-use-counter');
      // The consolidation: its bar (fee, the privacy line), then its review
      // with the coins drawn into one.
      if (await _tapText(tester, 'Consolidate', ms: 800, last: true)) {
        await _shot(tester, 'utxo-use-consolidate');
        if (await _tapText(
          tester,
          _phone ? 'Review' : 'Review & consolidate',
          ms: 2500,
          last: true,
        )) {
          await _shot(tester, 'utxo-use-flow', settle: 1200);
          if (_phone) {
            await _scroll(tester, -400);
            await _shot(tester, 'utxo-use-flow-2');
          }
          await _tapText(tester, 'Cancel', ms: 800, last: true);
        }
        await _tapText(tester, 'Cancel', ms: 800, last: true);
      }
      // Desktop: the keys printed at the foot, the cursor on a coin.
      if (!_phone) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await _shot(tester, 'utxo-use-keys');
      }
    }

    if (_want('cosign')) {
      // The co-sign flow, state by state. The mock reads one signature per
      // `~sig` mark in the blob, so a copy carrying one mark opens as
      // "Needs 1 more signature" and signing it completes the 2-of-2.
      await _go(tester, AppRoutes.cosign, ms: 1800);
      await _tapText(tester, 'Bitcoin', ms: 1200);
      await _shot(tester, 'cosign-load');
      await _tapText(tester, 'Paste', ms: 800);
      await _type(tester, 'Base64 PSBT', 'cHNidP8BAH0CAAAAAcosigntour~sig');
      await _shot(tester, 'cosign-paste');
      await _tapText(tester, 'Load and inspect', ms: 1800);
      await _shot(tester, 'cosign-inspect');
      if (!_tall) {
        await _scroll(tester, -520);
        await _shot(tester, 'cosign-inspect-2');
      }
      // Signing asks for the app password first (the mock takes any).
      if (await _tapText(tester, 'Sign', ms: 1200) &&
          await _type(tester, 'Password', 'correct horse')) {
        await _tapText(tester, 'Sign', ms: 1800, last: true);
      }
      await _shot(tester, 'cosign-signed');
      if (!_tall) {
        await _scroll(tester, -520);
        await _shot(tester, 'cosign-signed-2');
      }
      // The multisig mock wallet: its keys on the dashboard and wallet info.
      await _go(tester, AppRoutes.walletPicker, ms: 1200);
      if (await _tapText(tester, 'Treasury 2-of-3', ms: 2500)) {
        await _shot(tester, 'cosign-treasury-dashboard', settle: 1500);
        await _go(tester, AppRoutes.walletInfo, ms: 1800);
        await _shot(tester, 'cosign-treasury-info');
      }
    }

    if (_want('ring')) {
      // The wallet ring on the Treasury's (2-of-3) signing screen: nothing
      // signed, this wallet's signature, then a copy Key 3 signed that this
      // wallet completes — an arc lit per signature, each on its key.
      const treasury =
          'cHNidP8BAH0ringtour${MockWalletBridge.mockTreasuryPsbtMarker}';
      await _go(tester, AppRoutes.walletPicker, ms: 1200);
      await _tapText(tester, 'Treasury 2-of-3', ms: 2500);
      if (find.text('Open').hitTestable().evaluate().isNotEmpty) {
        await _tapText(tester, 'Open', ms: 2500);
      }
      Future<void> load(String psbt) async {
        await _tapText(tester, 'Bitcoin', ms: 1200);
        await _tapText(tester, 'Paste', ms: 800);
        await _type(tester, 'Base64 PSBT', psbt);
        await _tapText(tester, 'Load and inspect', ms: 1800);
      }

      await _go(tester, AppRoutes.cosign, ms: 1800);
      await load(treasury);
      await _shot(tester, 'ring-sign-0');
      Future<void> sign() async {
        await _reveal(tester, 'Decline');
        // Signing asks for the app password first (the mock takes any).
        if (await _tapText(tester, 'Sign', ms: 1200) &&
            await _type(tester, 'Password', 'correct horse')) {
          await _tapText(tester, 'Sign', ms: 1800, last: true);
        }
        // Back to the top, where the ring is.
        await _scroll(tester, 2000);
      }

      await sign();
      await _shot(tester, 'ring-sign-1');
      await _go(tester, AppRoutes.dashboard, ms: 600);
      await _go(tester, AppRoutes.cosign, ms: 1800);
      await load(
        '$treasury${MockWalletBridge.mockCosignerSignature('a1b2c3d4')}',
      );
      await sign();
      await _shot(tester, 'ring-sign-2');

      // Wallet info: the Treasury's ring, then Key 2's arc (the bottom one)
      // under the pointer — tapped on a phone.
      await _go(tester, AppRoutes.walletInfo, ms: 1800);
      await _shot(tester, 'ring-info');
      final rings = find
          .byWidgetPredicate((w) => w.runtimeType.toString() == 'WalletRing')
          .hitTestable();
      if (rings.evaluate().isNotEmpty) {
        final box = tester.getRect(rings.first);
        final arc = Offset(box.center.dx, box.bottom - 4);
        if (_phone) {
          await tester.tapAt(arc);
        } else {
          final mouse = await tester.createGesture(
            kind: ui.PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(arc);
          await _shot(tester, 'ring-info-arc');
          await mouse.removePointer();
        }
        if (_phone) await _shot(tester, 'ring-info-arc');
      } else {
        debugPrint('MISS WalletRing');
      }
    }

    if (_want('rbf')) {
      // The fee-bump dialog on the mock's pending payment: the form, then
      // the priced bump with its before and after.
      await _go(tester, AppRoutes.walletPicker, ms: 1200);
      await _tapText(tester, 'Primary', ms: 2500);
      await _go(tester, AppRoutes.history, ms: 1800);
      if (await _tapText(tester, 'Speed up', ms: 1200)) {
        await _shot(tester, 'rbf-1-form');
        await _tapText(tester, 'Preview fee bump', ms: 1800);
        await _shot(tester, 'rbf-2-before-after');
        await tester.drag(
          find.byType(Scrollable).hitTestable().last,
          const Offset(0, -400),
          warnIfMissed: false,
        );
        await _shot(tester, 'rbf-3-fees');
        await _tapText(tester, 'Back', ms: 800);
      }
      // The same payment sped up by a child: the pair again.
      if (await _tapText(tester, 'Speed up', ms: 1200)) {
        await _tapText(tester, 'CPFP', ms: 600);
        await _tapText(tester, 'Preview fee bump', ms: 1800);
        await _shot(tester, 'rbf-5-cpfp');
        await _tapText(tester, 'Back', ms: 800);
      }
      if (await _tapText(tester, 'Cancel', ms: 1200)) {
        await _tapText(tester, 'Preview fee bump', ms: 1800);
        await _shot(tester, 'rbf-4-cancel');
        await _tapText(tester, 'Back', ms: 800);
      }
    }

    if (_want('rbf')) {
      // A payment whose fee was raised by a child: one row, the filled
      // yellow "Sped up", and the one window that spells the bump out.
      await tester.runAsync(
        () => FeeBumpStore.instance.add(
          FeeBumpRecord(
            walletId: 'wallet-1',
            originalTxid: '9' * 64,
            replacementTxid: '95b0fa${'c' * 52}8b5fa2',
            method: 'cpfp',
            targetFeeRate: 8,
            newFeeSats: 1000,
            newFeeRate: 8,
            createdAt: DateTime.now(),
          ),
        ),
      );
      await _go(tester, AppRoutes.dashboard, ms: 600);
      await _go(tester, AppRoutes.history, ms: 1800);
      await _shot(tester, 'activity-sped-up');
      if (await _tapText(tester, 'Sped up', ms: 1000)) {
        await _shot(tester, 'activity-sped-up-detail');
        await _tapText(tester, 'Close', last: true);
      }
    }

    if (_want('landing')) {
      // How deep a payment sits (a ring of six, one sixth a block), then a
      // pending payment confirming in front of the user: its edge closing
      // green where it stood, then the row settling into its day group.
      final mock = walletBridge as MockWalletBridge;
      final now = DateTime.now();
      Transaction depth(String txid, int confirmations, String note) =>
          Transaction(
            txid: txid * 32,
            direction: TxDirection.incoming,
            chain: TxChain.bitcoin,
            amount: '+0.00250000 BTC',
            ticker: 'BTC',
            timestamp: confirmations == 0
                ? DateTime.fromMillisecondsSinceEpoch(0)
                : now.subtract(Duration(minutes: 10 * confirmations)),
            confirmations: confirmations,
            note: note,
          );
      mock.debugExtraActivity = [
        depth('d0', 0, 'Rent'),
        depth('d1', 1, 'Invoice 112'),
        depth('d3', 3, 'Exchange withdrawal'),
        depth('d6', 6, 'Salary'),
      ];
      // The edges move for real here (the suite draws them still).
      LiveEdge.debugStill = false;
      await _go(tester, AppRoutes.walletPicker, ms: 1200);
      if (_phone) {
        await _tapText(tester, 'Primary', ms: 2500);
      } else {
        await _tapText(tester, 'Open', ms: 2500);
      }
      await _go(tester, AppRoutes.history, ms: 1800);
      await _shot(tester, 'landing-depth');
      if (!_tall) {
        // The confirmed rows under "Pending": one, three and six blocks.
        await tester.dragFrom(
          Offset(_phone ? 200 : 900, 600),
          Offset(0, _phone ? -560 : -460),
        );
        await _shot(tester, 'landing-depth-2');
      }
      if (await _reveal(tester, 'Exchange withdrawal') &&
          await _tapText(tester, 'Exchange withdrawal', ms: 1000)) {
        await _shot(tester, 'landing-depth-detail');
        await _tapText(tester, 'Close', last: true);
      }
      // Back to the top, where Rent waits in "Pending".
      await tester.dragFrom(
        Offset(_phone ? 200 : 900, 400),
        const Offset(0, 4000),
      );
      await _wait(tester, 600);
      // A sync brings Rent its first block.
      mock.debugExtraActivity = [
        depth('d0', 1, 'Rent'),
        ...mock.debugExtraActivity.skip(1),
      ];
      appState.bumpSync();
      final closing = find.byWidgetPredicate(
        (w) => w is LiveEdge && w.mode == LiveEdgeMode.done,
      );
      for (var i = 0; i < 40 && closing.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(milliseconds: 160));
      await _shot(tester, 'landing-closing', settle: 0);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 90));
      await _shot(tester, 'landing-settling', settle: 0);
      await _shot(tester, 'landing-landed', settle: 1200);
      mock.debugExtraActivity = const [];
      LiveEdge.debugStill = true;
    }

    if (_want('eye')) {
      // The privacy eye rolls the figures to bullets: the list mid-roll,
      // then a payment's figure in its detail mid-roll back.
      Future<void> midRoll(String tooltip, String name) async {
        final eye = find.byTooltip(tooltip).hitTestable();
        if (eye.evaluate().isEmpty) {
          debugPrint('MISS tooltip "$tooltip"');
          return;
        }
        await tester.tap(eye.last, warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        await _shot(tester, name, settle: 0);
        await _wait(tester, 600);
      }

      await _go(tester, AppRoutes.history, ms: 1800);
      await midRoll('Hide amounts', 'eye-activity-rolling');
      await _shot(tester, 'eye-activity-hidden');
      if (await _reveal(tester, 'Received') &&
          await _tapText(tester, 'Received', ms: 1000)) {
        await midRoll('Show amounts', 'eye-detail-rolling');
        await _shot(tester, 'eye-detail-shown');
        await _tapText(tester, 'Close', last: true);
      }
    }

    if (_want('wizard')) {
      await _go(tester, AppRoutes.walletType, ms: 1500);
      await _shot(tester, 'wizard-1');
      await _tapText(tester, 'One key');
      await _tapText(tester, 'Continue');
      await _shot(tester, 'wizard-2');
      await _tapText(tester, _phone ? 'On this phone' : 'On this computer');
      await _tapText(tester, 'Continue');
      await _shot(tester, 'wizard-3');
      await _tapText(tester, 'Bitcoin + Liquid');
      await _tapText(tester, 'Continue');
      await _shot(tester, 'wizard-4');
      await _type(tester, 'App password', 'correct horse battery staple');
      await _type(tester, 'Confirm password', 'correct horse battery staple');
      for (var i = 5; i <= 8; i++) {
        if (find.text('Continue').hitTestable().evaluate().isEmpty) break;
        await _tapText(tester, 'Continue', ms: 1400);
        await _shot(tester, 'wizard-$i');
      }
    }

    if (_want('create')) {
      await _tapText(tester, 'Start setup', ms: 2200);
      await _shot(tester, 'create-1');
      await _type(tester, 'Wallet name', 'Savings');
      await _tapText(tester, 'Continue', ms: 3000);
      await _shot(tester, 'create-2');
      await _tapText(tester, 'Continue', ms: 1800);
      await _shot(tester, 'create-3');
    }

    if (_want('multisig')) {
      newWalletDraft.liquidEnabled = false;
      newWalletDraft.path = WalletPath.multisig;
      newWalletDraft.watchOnlyFromCosigners = false;
      await _go(tester, AppRoutes.walletPicker, ms: 600);
      await _go(tester, AppRoutes.multisigSetup, ms: 1600);
      await _shot(tester, 'multisig-1');
      await _tapText(tester, 'Continue', ms: 1600);
      await _shot(tester, 'multisig-2');
      // Every key pasted and checked: the next one opens on its own.
      for (final fp in const ['a1b2c3d4', 'b2c3d4e5', 'c3d4e5f6']) {
        await _type(tester, 'Cosigner xpub', "[$fp/48'/1'/0'/2']tpubDMock$fp");
        await _reveal(tester, 'Done with this key');
        await _tapText(tester, 'Done with this key');
        if (fp == 'a1b2c3d4') await _shot(tester, 'multisig-3-one-imported');
      }
      await _shot(tester, 'multisig-4-all-imported');
      await _tapText(tester, 'Continue', ms: 1600);
      await _shot(tester, 'multisig-5-review');
      await _tapText(tester, 'Create wallet', ms: 2500);
      await _shot(tester, 'multisig-6-created');
      // The co-signer role: Key 1 is created and backed up here first.
      await _go(tester, AppRoutes.walletPicker, ms: 600);
      await _go(tester, AppRoutes.multisigSetup, ms: 1600);
      final holds = find.byType(Switch).hitTestable();
      if (holds.evaluate().isNotEmpty) {
        await tester.tap(holds.first, warnIfMissed: false);
        await _wait(tester, 400);
      }
      await _shot(tester, 'multisig-7-holds-key');
      await _tapText(tester, 'Continue', ms: 1600);
      await _shot(tester, 'multisig-8-seed-length');
      await _tapText(tester, 'Continue', ms: 2000);
      await _shot(tester, 'multisig-9-backup');
      await _tapText(tester, 'Continue', ms: 1400);
      await _shot(tester, 'multisig-10-verify');
    }

    for (final scene in const <List<String>>[
      ['import', AppRoutes.importWallet],
      ['watchonly', AppRoutes.watchOnlySetup],
      ['hardware', AppRoutes.hardwareSetup],
      ['airgap', AppRoutes.airgapSetup],
      ['design', AppRoutes.designSystem],
    ]) {
      if (!_want(scene[0])) continue;
      await _go(tester, AppRoutes.walletPicker, ms: 600);
      await _go(tester, scene[1], ms: 1600);
      await _shot(tester, scene[0]);
      if (scene[0] == 'hardware') {
        await _tapText(tester, 'Identify', ms: 2800);
        await _shot(tester, 'hardware-1-identified');
        await _tapText(tester, 'Continue', ms: 1200);
        await _shot(tester, 'hardware-2');
        await _tapText(tester, 'Continue', ms: 1200);
        await _shot(tester, 'hardware-3');
        await _tapText(tester, 'Pair device', ms: 3500);
        await _shot(tester, 'hardware-4');
      }
      if (scene[0] == 'airgap') {
        await _tapText(tester, 'SeedSigner');
        await _shot(tester, 'airgap-1-chosen');
        await _tapText(tester, 'Continue', ms: 1200);
        await _shot(tester, 'airgap-2');
        await _tapText(tester, 'Continue', ms: 1200);
        await _type(
          tester,
          "wpkh([fingerprint/84'/1'/0']tpub…/0/*)",
          "wpkh([a1b2c3d4/84'/1'/0']tpubDMockAirgap/0/*)",
        );
        await _shot(tester, 'airgap-3');
        await _tapText(tester, 'Create wallet', ms: 2500);
        await _shot(tester, 'airgap-4');
      }
    }

    debugDisableShadows = previousShadows;
    debugPrint('TOUR DONE — $_seq shots in $_out');
    // Unmount so no timer outlives the test.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 30));
    tester.takeException();
  }, skip: _out.isEmpty);
}
