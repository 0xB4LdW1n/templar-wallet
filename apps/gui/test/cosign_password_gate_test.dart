// The co-sign page signs with the key stored here only past the app
// password (CLAUDE.md, rule 3): pressing Sign opens the confirmation, and a
// confirmation that is cancelled signs nothing.
//
// Asserted on the mock Treasury (wallet-2, 2-of-3): the engine's signing
// calls are counted, so "nothing was signed" is what the engine was asked,
// not what the page happens to draw.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/psbt/cosign_view.dart';
import 'package:templar_wallet/services/cosigner_label_store.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/shared/widgets/ur_qr.dart';

/// A Treasury PSBT nobody has signed yet.
const _treasury =
    'cHNidP8BAH0treasury${MockWalletBridge.mockTreasuryPsbtMarker}';

/// The mock engine, counting what it is asked to sign.
class _CountingBridge extends MockWalletBridge {
  int signed = 0;

  @override
  Future<String> signPsbt(String walletId, String psbtBase64) {
    signed++;
    return super.signPsbt(walletId, psbtBase64);
  }

  @override
  Future<String> signPset(String walletId, String psetBase64) {
    signed++;
    return super.signPset(walletId, psetBase64);
  }
}

Widget _host(Widget child) => MaterialApp(
  home: ChangeNotifierProvider<AppState>(
    create: (_) => AppState()
      ..setActiveWallet('wallet-2', name: 'Treasury 2-of-3', type: 'Multisig'),
    child: Scaffold(body: child),
  ),
);

/// Let the mock engine answer: its calls wait on timers, which a frame-less
/// settle would not run.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 500));
  }
  await t.pumpAndSettle();
}

Future<_CountingBridge> _load(WidgetTester t) async {
  t.view.physicalSize = const Size(1280, 2600);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final bridge = _CountingBridge();
  await t.pumpWidget(
    _host(SingleChildScrollView(child: CosignView(bridge: bridge))),
  );
  await t.pumpAndSettle();
  await t.tap(find.text('Bitcoin'));
  await t.pumpAndSettle();
  await t.tap(find.text('Paste'));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField), _treasury);
  await t.tap(find.text('Load and inspect'));
  await _settle(t);
  expect(find.text('Needs 2 more signatures'), findsOneWidget);
  return bridge;
}

Finder _inGate(Finder what) =>
    find.descendant(of: find.byType(PromptDialog), matching: what);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CosignerLabelStore.instance.clearCache();
    debugCameraScanSupportedOverride = true;
  });
  tearDown(() => debugCameraScanSupportedOverride = null);

  testWidgets('Sign asks for the app password before the engine is asked '
      'to sign', (t) async {
    final bridge = await _load(t);

    await t.tap(find.text('Sign'));
    await _settle(t);

    expect(find.text('Confirm with your app password'), findsOneWidget);
    expect(bridge.signed, 0);

    await t.enterText(_inGate(find.byType(TextField)), 'app password');
    await t.tap(_inGate(find.text('Sign')));
    await _settle(t);

    expect(find.text('Confirm with your app password'), findsNothing);
    expect(bridge.signed, 1);
    expect(find.text('Needs 1 more signature'), findsOneWidget);
  });

  testWidgets('a cancelled confirmation signs nothing', (t) async {
    final bridge = await _load(t);

    await t.tap(find.text('Sign'));
    await _settle(t);
    expect(find.text('Confirm with your app password'), findsOneWidget);

    await t.tap(_inGate(find.text('Cancel')));
    await _settle(t);

    expect(find.text('Confirm with your app password'), findsNothing);
    expect(bridge.signed, 0);
    expect(find.text('Needs 2 more signatures'), findsOneWidget);
  });
}
