// The wallet ring on a multisig's signing screens: an arc a key the engine
// named, lit once that key's signature is in, the count in its middle.
//
// Asserted on the mock Treasury (wallet-2, 2-of-3) through a whole round:
// nothing signed, this wallet's signature, a co-signer's. The arcs must
// follow the engine's per-key answer, keep each key in its place while the
// engine's own list is in another order, and say in words what they draw.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/psbt/cosign_handoff.dart';
import 'package:templar_wallet/features/psbt/cosign_view.dart';
import 'package:templar_wallet/services/cosigner_label_store.dart';
import 'package:templar_wallet/shared/models/cosigner_label.dart';
import 'package:templar_wallet/shared/widgets/app_dialog.dart';
import 'package:templar_wallet/shared/widgets/cosigner_ring.dart';
import 'package:templar_wallet/shared/widgets/psbt_sign_flow.dart';
import 'package:templar_wallet/shared/widgets/seal_mark.dart';
import 'package:templar_wallet/shared/widgets/signer_donut.dart';
import 'package:templar_wallet/shared/widgets/ur_qr.dart';
import 'package:templar_wallet/shared/widgets/wallet_ring.dart';

/// The Treasury's keys, in the wallet's order: this app's key first.
const _local = '73c5da0a';
const _second = 'f0b68896';
const _third = 'a1b2c3d4';

/// A Treasury PSBT nobody has signed yet.
const _treasury =
    'cHNidP8BAH0treasury${MockWalletBridge.mockTreasuryPsbtMarker}';

Widget _host(Widget child, {bool reduced = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: ChangeNotifierProvider<AppState>(
      create: (_) => AppState()
        ..setActiveWallet(
          'wallet-2',
          name: 'Treasury 2-of-3',
          type: 'Multisig',
        ),
      child: Scaffold(body: child),
    ),
  ),
);

void _window(WidgetTester t) {
  t.view.physicalSize = const Size(1280, 2600);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

/// Let the mock engine answer: its calls wait on timers, which a frame-less
/// settle would not run.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 500));
  }
  await t.pumpAndSettle();
}

/// The ring on screen: which of its arcs are lit, in order.
List<bool> _lit(WidgetTester t) =>
    t.widget<WalletRing>(find.byType(WalletRing)).lit!;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CosignerLabelStore.instance.clearCache();
    debugCameraScanSupportedOverride = true;
  });
  tearDown(() => debugCameraScanSupportedOverride = null);

  testWidgets('a 2-of-3 round: an arc lights for each signature, the same '
      'key on the same arc', (t) async {
    _window(t);
    final bridge = MockWalletBridge();
    await CosignerLabelStore.instance.saveOne(
      'wallet-2',
      const CosignerLabel(id: _second, name: 'Anna’s phone'),
    );

    // ── Co-sign: load it, nothing signed ──────────────────────────────────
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

    expect(_lit(t), [false, false, false]);
    expect(find.text('0 of 2'), findsOneWidget);
    expect(find.text('signed'), findsOneWidget);
    expect(find.text('Needs 2 more signatures'), findsOneWidget);
    expect(find.text('3 keys · 2 signatures needed'), findsOneWidget);
    expect(
      find.bySemanticsLabel('0 of 2 signatures collected; 3 keys'),
      findsOneWidget,
    );
    // The engine lists a1b2c3d4 first; the rows, and so the arcs, keep the
    // wallet's order: Key 1 (this wallet), Anna's phone, Key 3.
    final rows = t.widget<SignerList>(find.byType(SignerList)).slots;
    expect(rows.map((x) => x.id), [_local, _second, _third]);
    expect(rows.map((x) => x.label), ['Key 1', 'Anna’s phone', 'Key 3']);
    // The ring counts; the seals stay one a row, and no tally beside them.
    expect(find.byType(SealTally), findsNothing);
    expect(find.byType(SealMark), findsNWidgets(3));

    // ── This wallet signs, past the app password ──────────────────────────
    await t.tap(find.text('Sign'));
    await _settle(t);
    await t.enterText(
      find.descendant(
        of: find.byType(PromptDialog),
        matching: find.byType(TextField),
      ),
      'app password',
    );
    await t.tap(
      find.descendant(
        of: find.byType(PromptDialog),
        matching: find.text('Sign'),
      ),
    );
    await _settle(t);

    expect(_lit(t), [true, false, false]);
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('Needs 1 more signature'), findsOneWidget);
    final signedRows = t.widget<SignerList>(find.byType(SignerList)).slots;
    expect(signedRows.map((x) => x.id), [_local, _second, _third]);
    expect(signedRows.map((x) => x.signed), [true, false, false]);

    // ── The hand-off sheet: the third key's copy comes back ──────────────
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(
      _host(
        Center(
          child: PsbtHandoffSheet(
            unsignedPsbt: '$_treasury~sig',
            bridge: bridge,
            quorumHave: 1,
            quorumNeeded: 2,
            onBroadcast: (_) {},
          ),
        ),
        reduced: true,
      ),
    );
    await _settle(t);
    expect(_lit(t), [true, false, false]);
    expect(find.text('1 of 2'), findsOneWidget);

    await t.tap(find.text('Paste signed copy'));
    await t.pumpAndSettle();
    await t.enterText(
      find.byType(TextField),
      '$_treasury~sig${MockWalletBridge.mockCosignerSignature(_third)}',
    );
    await t.tap(find.text('Add signature'));
    await _settle(t);

    // Key 3's arc lights; Key 2's stays as it was.
    expect(_lit(t), [true, false, true]);
    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.text('Fully signed, ready to broadcast'), findsOneWidget);
    expect(
      find.bySemanticsLabel('2 of 2 signatures collected; 3 keys'),
      findsOneWidget,
    );
  });

  testWidgets('a copy that names no keys keeps the seal tally, not a ring', (
    t,
  ) async {
    _window(t);
    await t.pumpWidget(
      _host(
        const Center(
          child: SignatureHeader(
            state: 'Needs 1 more signature',
            signed: 1,
            required: 2,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(WalletRing), findsNothing);
    expect(find.byType(SealTally), findsOneWidget);
    expect(find.text('1 of 2 signatures'), findsOneWidget);
  });

  testWidgets('a single key is not a ring of one', (t) async {
    _window(t);
    await t.pumpWidget(
      _host(
        const Center(
          child: SignatureHeader(
            state: 'Signed',
            signed: 1,
            required: 1,
            keys: [true],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(WalletRing), findsNothing);
  });

  group('the review-and-sign dialog', () {
    Future<void> open(WidgetTester t, String walletId, String psbt) async {
      _window(t);
      await t.pumpWidget(
        _host(
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showPsbtSignFlow(
                  context,
                  walletId: walletId,
                  unsignedPsbt: psbt,
                  title: 'Review transaction',
                  bridge: MockWalletBridge(),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await _settle(t);
    }

    testWidgets('a transaction several keys sign draws the ring in place of '
        'the signatures line', (t) async {
      await open(t, 'wallet-2', _treasury);
      // Fingerprint order: a1b2c3d4, 73c5da0a, f0b68896 — nobody yet.
      expect(_lit(t), [false, false, false]);
      expect(find.text('Not signed yet'), findsOneWidget);
      expect(find.text('3 keys · 2 signatures needed'), findsOneWidget);
      expect(find.text('Signatures'), findsNothing);
    });

    testWidgets('a single-key transaction has no ring', (t) async {
      await open(t, 'wallet-1', 'cHNidP8BAH0single~bump-rbf');
      expect(find.byType(WalletRing), findsNothing);
      expect(find.text('Signatures'), findsOneWidget);
    });
  });

  test('signer slots come in the wallet\'s key order, unknown keys last', () {
    final entries = resolveCosigners(
      cosignerKeys: const [
        "[$_local/48'/1'/0'/2']tpubA",
        "[$_second/48'/1'/0'/2']tpubB",
      ],
      labels: const {},
    );
    // The engine lists the signers present first, as a PSET does.
    final slots = signerSlotsFor(
      entries: entries,
      signerFingerprints: const ['ffff0000', _second, 'eeee0000', _local],
      signedFingerprints: const [_second],
    );
    expect(slots.map((x) => x.id), [_local, _second, 'eeee0000', 'ffff0000']);
    expect(slots.map((x) => x.signed), [false, true, false, false]);
  });

  group('motion', () {
    Widget ring(List<bool> signed, {required bool reduced}) => _host(
      Center(child: SignatureRing(signed: signed, collected: 0, required: 2)),
      reduced: reduced,
    );

    testWidgets('a landing signature fills its arc over a moment', (t) async {
      await t.pumpWidget(ring(const [false, false, false], reduced: false));
      await t.pumpAndSettle();
      await t.pumpWidget(ring(const [true, false, false], reduced: false));
      await t.pump();
      expect(t.hasRunningAnimations, isTrue);
      await t.pumpAndSettle();
      expect(_lit(t), [true, false, false]);
    });

    testWidgets('under reduced motion it lands at once', (t) async {
      await t.pumpWidget(ring(const [false, false, false], reduced: true));
      await t.pump();
      expect(t.hasRunningAnimations, isFalse);
      await t.pumpWidget(ring(const [true, false, false], reduced: true));
      await t.pump();
      expect(t.hasRunningAnimations, isFalse);
      expect(_lit(t), [true, false, false]);
    });
  });
}
