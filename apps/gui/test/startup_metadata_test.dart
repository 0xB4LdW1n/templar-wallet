import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/welcome/welcome_screen.dart';
import 'package:templar_wallet/services/address_label_store.dart';
import 'package:templar_wallet/services/startup.dart';
import 'package:templar_wallet/services/utxo_label_store.dart';
import 'package:templar_wallet/services/wallet_customization_store.dart';
import 'package:templar_wallet/services/wallet_metadata.dart';

void main() {
  test('developer overrides inherit the startup nodes when cleared', () {
    const defaults = NodePreferences(
      'ssl://btc.example:57010',
      'ssl://liq.example:50002',
      '',
    );
    final enabled = defaults.resolve({
      'bitcoin': 'ssl://custom.example:50002',
      'liquid': '',
      'developer': 'true',
    });
    expect(enabled['bitcoin'], 'ssl://custom.example:50002');
    expect(enabled['liquid'], defaults.liquid);
    expect(
      defaults.resolve({
        'bitcoin': '',
        'liquid': '',
        'developer': 'false',
      })['bitcoin'],
      defaults.bitcoin,
    );
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('startup is opt-in and saved choices survive restart', () async {
    final app = AppState();
    await app.loadPrefs();
    expect(app.autoSync, isFalse);
    expect(app.startTor, isFalse);
    await app.setAutoSync(true);
    await app.setStartTor(true);
    final next = AppState();
    await next.loadPrefs();
    expect(next.autoSync, isTrue);
    expect(next.startTor, isTrue);
  });
  test('native launchers receive exactly three endpoint overrides', () async {
    final dir = Directory.systemTemp.createTempSync('node-preferences');
    addTearDown(() => dir.deleteSync(recursive: true));
    final location = File('${dir.path}/endpoints');
    const config = NodePreferences(
      'ssl://btc.example:50002',
      'ssl://liquid.example:60002',
      'https://a.example\nhttps://b.example',
    );
    await config.save(location: location);
    expect(await location.readAsLines(), [
      'ssl://btc.example:50002',
      'liquid.example:60002',
      'https://a.example,https://b.example',
    ]);
    expect(
      (await NodePreferences.load(location: location)).liquid,
      config.liquid,
    );
    await const NodePreferences('', '', '').save(location: location);
    expect((await NodePreferences.load(location: location)).relays, isEmpty);
  });
  test('node and relay formats', () {
    expect(
      NodePreferences.valid('ssl://node.example:50002', node: true),
      isTrue,
    );
    expect(
      NodePreferences.valid('ssl://node.example:70000', node: true),
      isFalse,
    );
    expect(NodePreferences.valid('https://relay.example/path'), isTrue);
    expect(NodePreferences.valid('https://user:pass@relay.example'), isFalse);
    expect(NodePreferences.valid('https://example.com\nssl://other'), isFalse);
  });
  testWidgets('welcome presents startup options and both ways in', (t) async {
    t.view.physicalSize = const Size(1024, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => AppState(),
        child: const MaterialApp(home: WelcomeScreen()),
      ),
    );
    await t.pumpAndSettle();
    for (final title in [
      'Welcome to Templar',
      'Create wallet',
      'Restore wallet',
      'Auto-sync on startup',
      'Start Tor on launch',
      'Connection settings',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    await t.tap(find.text('Connection settings'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(5));
  });
  test('metadata round trip is scoped and omits secrets', () async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final dir = Directory.systemTemp.createTempSync('metadata');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      dir.deleteSync(recursive: true);
    });
    final bridge = MockWalletBridge();
    const id = 'wallet-1';
    final snapshot = await WalletMetadata.read(bridge, id);
    final a = snapshot.addresses.first;
    final p = snapshot.coins['BTC']!.keys.first;
    final addresses = AddressLabelStore.instance;
    final outputs = UtxoLabelStore.instance;
    await addresses.setMark(a, label: 'Caffè', hue: 2);
    await addresses.setLabel('some-other-address', 'unrelated');
    await outputs.setLabel(p, 'Savings');
    await outputs.setLabel('different:0', 'unrelated');
    final custom = WalletCustomizationStore.instance;
    await custom.save(
      const WalletCustomization(
        walletId: id,
        passwordHash: 'secret',
        accentColor: 0xffaabbcc,
      ),
    );
    final raw = await snapshot.export();
    for (final omitted in [
      'unrelated',
      'secret',
      'tpub',
      'slip77',
      'password',
    ]) {
      expect(raw, isNot(contains(omitted)));
    }
    await addresses.setMark(a, label: '', hue: null);
    await outputs.removeLabel(p);
    final wrong = jsonDecode(raw)..['wallet'] = 'different';
    await expectLater(
      snapshot.restore(jsonEncode(wrong)),
      throwsFormatException,
    );
    expect(addresses.labelFor(a), isNull);
    final file = jsonDecode(raw);
    file['addresses']['not-in-wallet'] = {'label': 'Other', 'hue': 2};
    file['coins']['BTC'][p]['frozen'] = true;
    expect(await snapshot.restore(jsonEncode(file)), 1);
    expect(addresses.labelFor('not-in-wallet'), isNull);
    expect((await bridge.listUtxos(id, 'BTC')).first.isFrozen, isTrue);
    expect(addresses.labelFor(a), 'Caffè');
    expect(addresses.hueFor(a), 2);
    expect(await outputs.getLabel(p), 'Savings');
    expect((await custom.load(id)).passwordHash, 'secret');
  });
}
