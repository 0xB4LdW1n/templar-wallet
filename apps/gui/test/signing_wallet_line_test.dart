// The password gate says which wallet it confirms for: the circle of the
// wallet's own colour round the glyph of its kind, its name, how its keys
// are held and its key fingerprint — the facts the entry screen prints for
// the same wallet. The wallet is the active one, the one every caller signs
// with. The gate itself is unchanged: focused and submittable from its first
// frame, and still under reduced motion.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/bridge/bridge_provider.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/settings/seed_phrase_section.dart';
import 'package:templar_wallet/features/wallet_picker/models/wallet_summary.dart';
import 'package:templar_wallet/shared/widgets/app_password_gate.dart';
import 'package:templar_wallet/shared/widgets/signing_wallet_line.dart';
import 'package:templar_wallet/shared/widgets/wallet_ring.dart';
import 'package:templar_wallet/theme/app_colors.dart';
import 'package:templar_wallet/theme/app_layout.dart';
import 'package:templar_wallet/theme/app_theme.dart';

/// The colour the multisig was given in Settings › Appearance.
const _blue = Color(0xFF3B82F6);

final _hardware = WalletSummary(
  id: 'wallet-hw',
  name: 'Jade',
  type: WalletType.singlesig,
  network: WalletNetwork.testnet,
  balanceSats: 0,
  txCount: 0,
  lastSyncAt: DateTime(2026),
  typeLabel: 'Hardware (f00dcafe)',
  deviceModel: 'Blockstream Jade',
  masterFingerprint: 'f00dcafe',
);

/// A multisig built from co-signers' keys alone: the registry gives no
/// fingerprint for it, and none is printed.
final _noFingerprint = WalletSummary(
  id: 'wallet-coord',
  name: 'Board',
  type: WalletType.multisig,
  network: WalletNetwork.testnet,
  balanceSats: 0,
  txCount: 0,
  lastSyncAt: DateTime(2026),
  typeLabel: 'Multisig 2-of-2',
  requiredSigs: 2,
  totalSigners: 2,
);

MockWalletBridge get _mock => walletBridge as MockWalletBridge;

/// Hosts a button that opens the signing gate, with [id] as the open wallet.
Future<List<bool>> _host(
  WidgetTester t, {
  required String id,
  required String name,
  required String type,
  Color? accent,
  bool reduced = false,
  bool open = true,
}) async {
  final state = AppState()
    ..setActiveWallet(id, name: name, type: type)
    ..setAccent(accent);
  addTearDown(() => AppColors.applyAccent(null));
  final answers = <bool>[];
  await t.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () async => answers.add(
                    await showSpendPasswordGate(
                      context,
                      message: 'Templar is about to sign this transaction.',
                    ),
                  ),
                  child: const Text('Open gate'),
                ),
                TextButton(
                  onPressed: () => SeedRevealGate.open(context, walletId: id),
                  child: const Text('Open reveal'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  if (open) {
    await t.tap(find.text('Open gate'));
    await t.pumpAndSettle();
  }
  return answers;
}

Finder _facts(String text) => find.text(text, findRichText: true);

Color _ringColour(WidgetTester t) => t
    .widget<WalletRing>(
      find.descendant(
        of: find.byType(SigningWalletLine),
        matching: find.byType(WalletRing),
      ),
    )
    .color;

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'wallet_custom_v1_wallet-2': json.encode({'color': _blue.toARGB32()}),
    });
    KnownWallets.debugClear();
    // What the entry screen read: the gate names its wallet from it.
    KnownWallets.remember([
      ...await _mock.listWallets(),
      _hardware,
      _noFingerprint,
    ]);
  });

  tearDown(() {
    AppLayout.debugMobileOverride = null;
    KnownWallets.debugClear();
  });

  testWidgets('a single key: its circle, its name, its fingerprint', (t) async {
    await _host(t, id: 'wallet-1', name: 'Primary', type: 'Software');

    expect(find.byType(SigningWalletLine), findsOneWidget);
    expect(find.text('Primary'), findsOneWidget);
    expect(_facts('Single key · software · deadbeef'), findsOneWidget);
    expect(_ringColour(t), AppColors.accentDefault);
    expect(
      find.descendant(
        of: find.byType(WalletRing),
        matching: find.byIcon(Icons.vpn_key_outlined),
      ),
      findsOneWidget,
    );
    // One lead mark: the wallet's circle takes the lock's place.
    expect(find.byIcon(Icons.lock_outline), findsNothing);
    expect(
      find.bySemanticsLabel(
        'Confirming with Primary, Single key · software, key fingerprint '
        'deadbeef',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a multisig: its own key\'s fingerprint, in its colour', (
    t,
  ) async {
    await _host(
      t,
      id: 'wallet-2',
      name: 'Treasury 2-of-3',
      type: 'Multisig 2-of-3',
      accent: _blue,
    );

    expect(find.text('Treasury 2-of-3'), findsOneWidget);
    expect(_facts('2-of-3 multisig · 73c5da0a'), findsOneWidget);
    expect(_ringColour(t), _blue);
    expect(
      find.descendant(
        of: find.byType(WalletRing),
        matching: find.byIcon(Icons.groups_outlined),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a hardware wallet: its device\'s fingerprint', (t) async {
    await _host(t, id: 'wallet-hw', name: 'Jade', type: 'Hardware (f00dcafe)');

    expect(find.text('Jade'), findsOneWidget);
    expect(_facts('Single key · Jade USB · f00dcafe'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(WalletRing),
        matching: find.byIcon(Icons.usb_outlined),
      ),
      findsOneWidget,
    );
  });

  testWidgets('no fingerprint from the registry, none printed', (t) async {
    await _host(t, id: 'wallet-coord', name: 'Board', type: 'Multisig 2-of-2');

    expect(_facts('2-of-2 multisig'), findsOneWidget);
    expect(find.textContaining(' · ', findRichText: true), findsNothing);
  });

  testWidgets('the name the user gave the wallet wins', (t) async {
    SharedPreferences.setMockInitialValues({
      'wallet_custom_v1_wallet-1': json.encode({'name': 'Spending'}),
    });
    // The engine's name on AppState, as a switch without the record leaves
    // it (a Templar Protocol request does).
    await _host(t, id: 'wallet-1', name: 'Primary', type: 'Software');

    expect(find.text('Spending'), findsOneWidget);
    expect(find.text('Primary'), findsNothing);
  });

  testWidgets('a wallet this session never listed: the facts land in their '
      'own line, and the field does not move', (t) async {
    KnownWallets.debugClear();
    await _host(
      t,
      id: 'wallet-1',
      name: 'Primary',
      type: 'Software',
      open: false,
    );
    await t.tap(find.text('Open gate'));
    await t.pump();
    // Where the field stands in the dialog, measured from the wallet's
    // name: the dialog's own entrance moves both alike.
    double gap() =>
        t.getTopLeft(find.byType(TextField)).dy -
        t.getTopLeft(find.text('Primary')).dy;
    final before = gap();
    expect(_facts('Single key · software · deadbeef'), findsNothing);

    // The mock registry answers after 400 ms.
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    expect(_facts('Single key · software · deadbeef'), findsOneWidget);
    expect(gap(), before);
    expect(KnownWallets.of('wallet-1'), isNotNull);
  });

  testWidgets('the field is focused on the first frame and Enter submits', (
    t,
  ) async {
    final answers = await _host(
      t,
      id: 'wallet-1',
      name: 'Primary',
      type: 'Software',
      open: false,
    );
    await t.tap(find.text('Open gate'));
    await t.pump();

    final editable = t.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);

    await t.enterText(find.byType(TextField), 'app password');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('an empty field submits nothing; Cancel answers no', (t) async {
    final answers = await _host(
      t,
      id: 'wallet-1',
      name: 'Primary',
      type: 'Software',
    );
    // The mock refuses an empty passphrase; the gate does not submit one.
    await t.tap(find.text('Sign'));
    await t.pumpAndSettle();
    expect(answers, isEmpty);
    expect(find.text('Confirm with your app password'), findsOneWidget);

    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(answers, [false]);
  });

  testWidgets('reduced motion: everything is in place at once', (t) async {
    KnownWallets.debugClear();
    await _host(
      t,
      id: 'wallet-1',
      name: 'Primary',
      type: 'Software',
      reduced: true,
      open: false,
    );
    await t.tap(find.text('Open gate'));
    await t.pump();
    expect(
      t.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    await t.pump(const Duration(milliseconds: 500));
    // No fade: the facts are whole the frame they land.
    final fade = t.widget<AnimatedOpacity>(
      find.descendant(
        of: find.byType(SigningWalletLine),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    expect(fade.duration, Duration.zero);
    expect(fade.opacity, 1);
    await t.pumpAndSettle();
  });

  testWidgets('the phone sheet carries the same line', (t) async {
    AppLayout.debugMobileOverride = true;
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    await _host(t, id: 'wallet-2', name: 'Treasury 2-of-3', type: 'Multisig');

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Treasury 2-of-3'), findsOneWidget);
    expect(_facts('2-of-3 multisig · 73c5da0a'), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
  });

  testWidgets('no wallet open: no line, the lock leads as before', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showSpendPasswordGate(context, message: 'About to sign.'),
              child: const Text('Open gate'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open gate'));
    await t.pumpAndSettle();

    expect(find.byType(SigningWalletLine), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
  });

  testWidgets('the recovery phrase\'s gate names its wallet too', (t) async {
    await _host(
      t,
      id: 'wallet-1',
      name: 'Primary',
      type: 'Software',
      open: false,
    );
    await t.tap(find.text('Open reveal'));
    await t.pumpAndSettle();

    expect(find.text('Enter your app password'), findsOneWidget);
    expect(find.text('Primary'), findsOneWidget);
    expect(_facts('Single key · software · deadbeef'), findsOneWidget);
    expect(find.byIcon(Icons.shield_outlined), findsNothing);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
  });
}
