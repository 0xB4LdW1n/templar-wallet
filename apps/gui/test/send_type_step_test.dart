import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/app/routes.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/bridge/wallet_bridge.dart';
import 'package:templar_wallet/features/dashboard/models/dashboard_data.dart';
import 'package:templar_wallet/features/psbt/cosign_view.dart';
import 'package:templar_wallet/features/send/send_screen.dart';
import 'package:templar_wallet/features/send/fee_selector.dart';
import 'package:templar_wallet/features/send/models/tx_preview.dart';
import 'package:templar_wallet/features/utxos/models/utxo.dart';
import 'package:templar_wallet/features/utxos/utxo_screen.dart';
import 'package:templar_wallet/services/utxo_label_store.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/shared/widgets/asset_logo.dart';
import 'package:templar_wallet/shared/widgets/buttons.dart';
import 'package:templar_wallet/shared/widgets/segmented_switch.dart';
import 'package:templar_wallet/shared/widgets/utxo_views.dart';
import 'package:templar_wallet/theme/app_layout.dart';

/// A wallet with a Bitcoin balance and nothing else. Every other call misses
/// (noSuchMethod), which the screens under test catch. Keeps the native
/// library and the user's wallet directory out of a unit test.
class _BtcOnlyBridge implements WalletBridge {
  @override
  Future<DashboardData> getWalletSummary(String walletId) async =>
      const DashboardData(
        walletId: 'w1',
        walletName: 'Test',
        totalBalanceDisplay: '0.01000000 BTC',
        assets: [
          AssetBalance(
            assetId: 'btc',
            ticker: 'BTC',
            name: 'Bitcoin',
            amount: 1000000,
            displayAmount: '0.01000000 BTC',
            isNative: true,
          ),
        ],
        recentActivity: [],
        syncState: 'synced',
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LiquidBridge extends MockWalletBridge {
  @override
  Future<List<Utxo>> listUtxos(String walletId, String chain) async {
    expect(chain, 'Liquid');
    final asset = (await getWalletSummary(
      walletId,
    )).assets.firstWhere((a) => a.ticker == 'LBTC');
    return [
      Utxo(
        outpoint: "${'a' * 64}:1",
        amount: 500000,
        displayAmount: '500000 sats',
        confirmations: 2,
        state: UtxoState.available,
        assetId: asset.assetId,
        ticker: 'LBTC',
      ),
    ];
  }
}

class _PreviewBridge extends _BtcOnlyBridge {
  List<String>? inputs;
  double? requestedRate;

  @override
  Future<List<Utxo>> listUtxos(String walletId, String chain) async => [
    for (final (id, amount) in [('a', 300000), ('b', 50000)])
      Utxo(
        outpoint: '${id * 64}:0',
        amount: amount,
        displayAmount: '$amount sats',
        confirmations: 3,
        state: UtxoState.available,
      ),
  ];

  @override
  Future<TxPreview> previewTransaction({
    required String walletId,
    required List<TxOutputSpec> outputs,
    required String assetId,
    required double feeRate,
    List<String>? utxos,
    String? payjoinUri,
  }) async {
    inputs = utxos;
    requestedRate = feeRate;
    return TxPreview(
      chain: 'bitcoin',
      recipientAddress: outputs.single.address,
      amountDisplay: '250000 sats',
      feeSats: 14,
      feeRate: feeRate,
      feeDisplay: '14 sats',
      totalDisplay: '250014 sats',
    );
  }
}

Widget _host(String walletType, {WalletBridge? bridge}) => MaterialApp(
  home: ChangeNotifierProvider<AppState>(
    create: (_) =>
        AppState()..setActiveWallet('w1', name: 'Test', type: walletType),
    child: SendScreen(bridge: bridge ?? _BtcOnlyBridge()),
  ),
);

/// A desktop window: `AppLayout.isPhone` also needs a mobile platform, so a
/// host test can only ever exercise this arm.
Future<void> _pump(WidgetTester t, String walletType) async {
  t.view.physicalSize = const Size(1280, 2000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(_host(walletType));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

PrimaryButton _continueButton(WidgetTester t) =>
    t.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Continue'));

Finder _field(String hint) =>
    find.ancestor(of: find.text(hint), matching: find.byType(TextField));

Future<_PreviewBridge> _toCoins(WidgetTester t, {bool phone = false}) async {
  SharedPreferences.setMockInitialValues({utxoViewModePref: 'list'});
  AppLayout.debugMobileOverride = phone;
  addTearDown(() => AppLayout.debugMobileOverride = null);
  t.view.physicalSize = phone ? const Size(360, 720) : const Size(1024, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final bridge = _PreviewBridge();
  await t.pumpWidget(_host('Standard', bridge: bridge));
  await t.pumpAndSettle();
  await t.tap(find.text('Bitcoin'));
  await t.pumpAndSettle();
  await t.enterText(
    _field('Paste, scan or type'),
    'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx',
  );
  await t.enterText(_field('0.00000000'), '0.0025');
  await t.pump();
  await t.tap(find.text('Continue'));
  await t.pumpAndSettle();
  return bridge;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final phone in [false, true]) {
    testWidgets(
      'summary sends exactly the picked outpoints through Review (phone = $phone)',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
        AppLayout.debugMobileOverride = phone;
        addTearDown(() => AppLayout.debugMobileOverride = null);
        t.view.physicalSize = phone
            ? const Size(360, 720)
            : const Size(1200, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final bridge = _PreviewBridge();
        final router = GoRouter(
          initialLocation: AppRoutes.utxos,
          routes: [
            GoRoute(
              path: AppRoutes.utxos,
              builder: (_, _) => UtxoScreen(bridge: bridge),
            ),
            GoRoute(
              path: AppRoutes.send,
              builder: (_, s) =>
                  SendScreen(bridge: bridge, coins: s.extra as SendCoins),
            ),
          ],
        );
        addTearDown(router.dispose);
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>(
            create: (_) =>
                AppState()
                  ..setActiveWallet('w1', name: 'Test', type: 'Standard'),
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('300000 sats'));
        await t.pumpAndSettle();
        await t.tap(find.text('Summary'));
        await t.pumpAndSettle();
        expect(find.byType(AppDialog), findsOneWidget);
        expect(find.byType(AppSheet), phone ? findsOneWidget : findsNothing);
        await t.tap(find.text('Continue to send'));
        await t.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        await t.enterText(
          _field('Paste, scan or type'),
          'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx',
        );
        await t.enterText(_field('0.00000000'), '0.0025');
        await t.pump();
        await t.tap(find.text('Continue'));
        await t.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        await t.tap(find.text('Continue'));
        await t.pumpAndSettle();
        await t.tap(find.text('Review'));
        await t.pumpAndSettle();
        expect(bridge.inputs, ['${'a' * 64}:0']);
      },
    );
  }

  testWidgets('a missing input leaves manual coin control empty', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
    t.view.physicalSize = const Size(1024, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final bridge = _PreviewBridge();
    await t.pumpWidget(
      ChangeNotifierProvider<AppState>(
        create: (_) =>
            AppState()..setActiveWallet('w1', name: 'Test', type: 'Standard'),
        child: MaterialApp(
          home: SendScreen(
            bridge: bridge,
            coins: SendCoins(
              walletId: 'w1',
              liquid: false,
              outpoints: ['${'a' * 64}:0', '${'c' * 64}:0'],
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('Selected coins unavailable'), findsOneWidget);
    await t.enterText(
      _field('Paste, scan or type'),
      'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx',
    );
    await t.enterText(_field('0.00000000'), '0.0025');
    await t.pump();
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(
      find.text('The selection has changed. Choose coins again.'),
      findsOneWidget,
    );
    expect(_continueButton(t).onPressed, isNull);
    expect(bridge.inputs, isNull);
  });

  testWidgets(
    'manual outpoints survive Back and automatic selection clears the restriction',
    (t) async {
      await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
      final bridge = await _toCoins(t);
      await t.tap(find.text('Choose coins'));
      await t.pumpAndSettle();
      expect(find.byType(CoinRow), findsNWidgets(2));
      expect(_continueButton(t).onPressed, isNull);
      await t.tap(find.text('50000 sats'));
      await t.pumpAndSettle();
      expect(_continueButton(t).onPressed, isNull);
      await t.tap(find.text('50000 sats'));
      await t.tap(find.text('300000 sats'));
      await t.pumpAndSettle();
      await t.tap(find.text('Notes'));
      await t.pumpAndSettle();
      expect(find.byType(UtxoBanknote), findsNWidgets(2));
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '0,1');
      await t.pump();
      await t.tap(find.text('Review'));
      await t.pumpAndSettle();
      expect(bridge.inputs, ['${'a' * 64}:0']);
      expect(bridge.requestedRate, 0.1);
      expect(find.text('Step 5 of 5'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await t.tap(find.text('Back'));
        await t.pumpAndSettle();
      }
      expect(find.byType(UtxoBanknote), findsNWidgets(2));
      expect(find.text('1 selected'), findsOneWidget);
      await t.tap(find.text('Back to automatic'));
      await t.pumpAndSettle();
      await t.tap(find.text('Select automatically'));
      await t.pumpAndSettle();
      await t.tap(find.text('Review'));
      await t.pumpAndSettle();
      expect(bridge.inputs, isNull);
      expect(bridge.requestedRate, 0.1);
    },
  );

  testWidgets('phone keeps presets, slider and editable fee in sync', (
    t,
  ) async {
    await _toCoins(t, phone: true);
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    final field = find.byKey(const ValueKey('send-fee-rate'));
    final slider = find.byType(Slider);
    String rate() => t.widget<TextField>(field).controller!.text;
    FeeSpeed? speed() => t
        .widget<SegmentedSwitch<FeeSpeed?>>(
          find.byType(SegmentedSwitch<FeeSpeed?>),
        )
        .selected;
    final start = t.widget<Slider>(slider).value;
    await t.tap(find.text('Fast'));
    await t.pumpAndSettle();
    expect(rate(), '8');
    expect(t.widget<Slider>(slider).value, greaterThan(start));
    await t.drag(slider, const Offset(-400, 0));
    await t.pumpAndSettle();
    expect(rate(), '0.1');
    expect(speed(), FeeSpeed.slow);
    await t.tap(field);
    await t.pump();
    t.view.viewInsets = const FakeViewPadding(bottom: 490);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('Review').hitTestable(), findsOneWidget);
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    await t.enterText(field, '3');
    await t.pumpAndSettle();
    expect(speed(), FeeSpeed.normal);
    expect(t.widget<Slider>(slider).value, start);
    for (final invalid in ['', '0', '-1', '0.09', '500.1', 'Infinity']) {
      await t.enterText(field, invalid);
      await t.pump();
      expect(
        t
            .widget<PrimaryButton>(find.widgetWithText(PrimaryButton, 'Review'))
            .onPressed,
        isNull,
      );
    }
    await t.ensureVisible(find.text('Slow'));
    await t.pumpAndSettle();
    await t.tap(find.text('Slow'));
    await t.pumpAndSettle();
    expect(rate(), '1');
  });

  test(
    'mempool only receives the network and suggestions round up to tenths',
    () async {
      final rates = await http.runWithClient(
        () => FeeRates.fetch('testnet4'),
        () => MockClient((req) async {
          expect(
            req.url.toString(),
            'https://mempool.space/testnet4/api/v1/fees/precise',
          );
          expect(req.body, isEmpty);
          return http.Response(
            '{"hourFee":0.1,"halfHourFee":0.41,"fastestFee":1}',
            200,
          );
        }),
      );
      expect([rates.slow, rates.normal, rates.fast], [0.1, 0.5, 1]);
      await expectLater(FeeRates.fetch('regtest'), throwsArgumentError);
    },
  );

  testWidgets(
    'checking the mempool updates shortcuts but keeps the typed fee',
    (t) async {
      await _toCoins(t);
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      final field = find.byKey(const ValueKey('send-fee-rate'));
      await t.enterText(field, '4.2');
      await t.pump();
      final check = t.widget<SecondaryButton>(
        find.widgetWithText(SecondaryButton, 'Check mempool.space'),
      );
      http.runWithClient(
        check.onPressed!,
        () => MockClient(
          (req) async => http.Response(
            '{"hourFee":0.1,"halfHourFee":0.5,"fastestFee":1}',
            200,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('0.5 sat/vB'), findsOneWidget);
      expect(t.widget<TextField>(field).controller!.text, '4.2');
      await t.tap(find.text('Normal'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller!.text, '0.5');
    },
  );

  testWidgets('Liquid offers coin control and skips fees in both directions', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({utxoViewModePref: 'list'});
    await t.runAsync(() => UtxoLabelStore.instance.getAllLabels());
    await t.pumpWidget(_host('Standard', bridge: _LiquidBridge()));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Liquid'));
    await t.pumpAndSettle();
    await t.enterText(_field('Paste, scan or type'), 'tlq1qrecipient');
    await t.enterText(_field('0.00000000'), '0.0025');
    await t.pump();
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(find.text('Choose coins'), findsOneWidget);
    await t.tap(find.text('Select automatically'));
    await t.pumpAndSettle();
    expect(find.text('Confidential'), findsOneWidget);
    expect(find.text('On-chain outputs'), findsOneWidget);
    expect(find.text('Step 4 of 4'), findsOneWidget);
    await t.tap(find.text('Back'));
    await t.pumpAndSettle();
    expect(find.text('Choose coins'), findsOneWidget);
    expect(find.byType(FeeSelector), findsNothing);
    await t.tap(find.text('Choose coins'));
    await t.pumpAndSettle();
    await t.tap(find.text('500000 sats'));
    await t.pumpAndSettle();
    await t.tap(find.text('Review'));
    await t.pumpAndSettle();
    expect(find.text('Step 4 of 4'), findsOneWidget);
    expect(find.text('Confidential'), findsOneWidget);
  });

  testWidgets('Send steps from network to recipients, coins, fees and back', (
    t,
  ) async {
    await _pump(t, 'Standard');
    expect(find.text('Recipient'), findsNothing);
    await t.tap(find.text('Bitcoin'));
    await t.pumpAndSettle();
    expect(find.text('Recipient'), findsOneWidget);
    expect(find.text('Fee'), findsNothing);
    await t.enterText(
      _field('Paste, scan or type'),
      'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx',
    );
    await t.enterText(_field('0.00000000'), '0.0025');
    await t.pump();
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(find.text('Coins'), findsOneWidget);
    expect(find.text('Fees'), findsNothing);
    final back = t.getCenter(find.text('Back'));
    final next = t.getCenter(find.widgetWithText(PrimaryButton, 'Continue'));
    final title = t.getTopLeft(find.text('Coins'));
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(find.text('Step 4 of 5'), findsOneWidget);
    expect(find.text('Fees'), findsOneWidget);
    expect(t.getTopLeft(find.text('Fees')), title);
    expect(t.getCenter(find.text('Back')), back);
    expect(t.getCenter(find.widgetWithText(PrimaryButton, 'Review')), next);
    await t.tap(find.text('Back'));
    await t.pumpAndSettle();
    expect(find.text('Coins'), findsOneWidget);
    await t.tap(find.text('Back'));
    await t.pumpAndSettle();
    expect(find.text('0.0025'), findsOneWidget);
  });

  testWidgets('"Cosign a transaction" still reaches the cosign view', (
    t,
  ) async {
    for (final type in const ['Standard', 'Multisig 2-of-3']) {
      await _pump(t, type);
      expect(find.byType(CosignView), findsNothing);

      final logo = t.widget<AssetLogo>(find.byType(AssetLogo));
      expect(logo.size, 40);
      await t.tap(find.text('Cosign a transaction'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(CosignView), findsOneWidget);

      final logos = t.widgetList<AssetLogo>(find.byType(AssetLogo));
      expect(logos.map((l) => l.ticker), ['BTC', 'LBTC']);
      expect(logos.map((l) => l.size), everyElement(logo.size));

      // And back out to Compose, with nothing carried across.
      await t.tap(find.text('Back to send'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(CosignView), findsNothing);
      expect(find.text('Choose a network'), findsOneWidget);
    }
  });

  testWidgets('Review is unreachable without a valid recipient and amount', (
    t,
  ) async {
    await _pump(t, 'Standard');
    await t.tap(find.text('Bitcoin'));
    await t.pumpAndSettle();
    expect(_continueButton(t).onPressed, isNull);
    expect(find.text('Add an address'), findsOneWidget);

    await t.enterText(
      _field('Paste, scan or type'),
      'tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx',
    );
    await t.pump();
    expect(_continueButton(t).onPressed, isNull);
    expect(find.text('Enter an amount'), findsOneWidget);

    // A typed amount that is not one says so under the field.
    await t.enterText(_field('0.00000000'), '0');
    await t.pump();
    expect(_continueButton(t).onPressed, isNull);
    expect(find.text('Enter an amount above zero'), findsOneWidget);

    await t.enterText(find.byType(TextField).at(1), '0.0025');
    await t.pump();
    expect(_continueButton(t).onPressed, isNotNull);

    // An emptied address closes it again.
    await t.enterText(find.byType(TextField).first, '');
    await t.pump();
    expect(_continueButton(t).onPressed, isNull);
  });

  testWidgets('no wallet is offered a verify-only mode', (t) async {
    for (final type in const ['Multisig 2-of-3', 'Standard']) {
      await _pump(t, type);
      expect(find.text('Verify a PSBT'), findsNothing);
      expect(find.textContaining('Nothing is signed'), findsNothing);
    }
  });
}
