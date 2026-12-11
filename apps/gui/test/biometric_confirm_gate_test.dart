// The fingerprint at the password gates on Android (decision 0006, the
// owner's rule since 2026-12-11): a transaction can be signed with the
// fingerprint, not only with the password. Every gate goes through
// showSpendPasswordGate or BiometricGateButton, so these drive those two and
// the Settings switch, with the service built as it is on Android and a fake
// sealed-key store. No Keystore, no BiometricPrompt: mocks only.

import 'package:biometric_storage/biometric_storage.dart'
    show AuthException, AuthExceptionCode;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/bridge/mock_wallet_bridge.dart';
import 'package:templar_wallet/features/settings/biometric_unlock_tile.dart';
import 'package:templar_wallet/features/settings/settings_kit.dart';
import 'package:templar_wallet/services/biometric_unlock_service.dart';
import 'package:templar_wallet/shared/widgets/app_password_gate.dart';
import 'package:templar_wallet/theme/app_layout.dart';
import 'package:templar_wallet/theme/app_theme.dart';

import 'services/fake_biometric_key_store.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  late MockWalletBridge bridge;
  late FakeBiometricKeyStore store;
  late BiometricUnlockService android;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = MockWalletBridge();
    store = FakeBiometricKeyStore();
    android = BiometricUnlockService.forTest(store: store, bridge: bridge);
    BiometricUnlockService.debugOverride = android;
    await bridge.setupVault('correct horse battery staple');
  });

  tearDown(() {
    BiometricUnlockService.debugOverride = null;
    AppLayout.debugMobileOverride = null;
  });

  /// A phone: the gate renders as the bottom sheet Android shows.
  void phone(WidgetTester t) {
    AppLayout.debugMobileOverride = true;
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  /// Opens the signing gate from a button and records what it answered.
  Future<List<bool>> openGate(WidgetTester t) async {
    final answers = <bool>[];
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answers.add(
                await showSpendPasswordGate(
                  context,
                  message: 'Templar is about to sign this transaction.',
                ),
              ),
              child: const Text('Open gate'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open gate'));
    await t.pumpAndSettle();
    return answers;
  }

  group('the signing gate on Android', () {
    testWidgets('prompts for the fingerprint as it opens; a pass signs', (
      t,
    ) async {
      phone(t);
      await android.enable();

      final answers = await openGate(t);

      expect(store.reads, 1);
      expect(store.lastReason, 'sign', reason: 'Android: "Confirm to sign"');
      expect(answers, [true]);
      expect(find.text('Confirm with your app password'), findsNothing);
    });

    testWidgets('a dismissed prompt leaves the password in charge, and '
        '"Use fingerprint" prompts again', (t) async {
      phone(t);
      await android.enable();
      store.cancelNext = true;

      final answers = await openGate(t);

      expect(answers, isEmpty);
      expect(find.text('Confirm with your app password'), findsOneWidget);
      expect(find.text('Use fingerprint'), findsOneWidget);
      expect(find.text('Use Touch ID'), findsNothing);

      await t.tap(find.text('Use fingerprint'));
      await t.pumpAndSettle();
      expect(store.reads, 2);
      expect(answers, [true]);
    });

    testWidgets('the password still works with the fingerprint on', (t) async {
      phone(t);
      await android.enable();
      store.cancelNext = true;

      final answers = await openGate(t);
      await t.enterText(find.byType(TextField), 'app password');
      await t.tap(find.text('Sign'));
      await t.pumpAndSettle();

      expect(answers, [true]);
    });

    testWidgets('a lockout is shown under the field; the button stays', (
      t,
    ) async {
      phone(t);
      await android.enable();
      store.failNext = AuthException(
        AuthExceptionCode.unknown,
        'Too many attempts. Try again later.',
      );

      final answers = await openGate(t);

      expect(answers, isEmpty);
      expect(
        find.text(
          'Fingerprint unavailable: Too many attempts. Try again later.',
        ),
        findsOneWidget,
      );
      expect(find.text('Use fingerprint'), findsOneWidget);
    });

    testWidgets('a key from before a new enrolment turns the feature off; '
        'the button goes, the password stays', (t) async {
      phone(t);
      await android.enable();
      store.sealed = null;

      final answers = await openGate(t);

      expect(answers, isEmpty);
      expect(
        find.textContaining('fingerprints on this device changed'),
        findsOneWidget,
      );
      expect(find.text('Use fingerprint'), findsNothing);
      expect(await android.isEnabled(), isFalse);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('with "Also confirm" off it asks for the password only', (
      t,
    ) async {
      phone(t);
      await android.enable();
      await android.setConfirmEnabled(false);

      await openGate(t);

      expect(store.reads, 0);
      expect(find.text('Use fingerprint'), findsNothing);
      expect(find.text('Confirm with your app password'), findsOneWidget);
    });

    testWidgets('with fingerprint unlock off it asks for the password only', (
      t,
    ) async {
      phone(t);

      await openGate(t);

      expect(store.reads, 0);
      expect(find.text('Use fingerprint'), findsNothing);
    });
  });

  testWidgets('BiometricGateButton passes its own reason (the seed reveal)', (
    t,
  ) async {
    await android.enable();
    var confirmed = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: BiometricGateButton(
            reason: 'reveal secret key material',
            onConfirmed: () => confirmed++,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(confirmed, 1);
    expect(store.lastReason, 'reveal secret key material');
  });

  group('the Settings switch on Android', () {
    Future<void> pumpTile(WidgetTester t, {required bool compact}) async {
      t.view.physicalSize = Size(compact ? 390 : 1280, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: compact
                  ? const SettingsGroup(
                      label: 'Security',
                      children: [BiometricUnlockTile(compact: true)],
                    )
                  : const BiometricUnlockTile(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('the phone list shows "Also confirm with fingerprint", on '
        'by default; the switch turns it off', (t) async {
      await android.enable();
      await pumpTile(t, compact: true);

      expect(find.text('Biometric unlock'), findsOneWidget);
      expect(find.text('Also confirm with fingerprint'), findsOneWidget);
      final confirmSwitch = find.descendant(
        of: find
            .ancestor(
              of: find.text('Also confirm with fingerprint'),
              matching: find.byType(Row),
            )
            .first,
        matching: find.byType(Switch),
      );
      expect(t.widget<Switch>(confirmSwitch).value, isTrue);

      await t.tap(confirmSwitch);
      await t.pumpAndSettle();
      expect(await android.isConfirmEnabled(), isFalse);
      expect(await android.confirmAvailable(), isFalse);
      expect(
        find.text('Confirmations ask for the passphrase again.'),
        findsOneWidget,
      );
      // The unlock itself stays on.
      expect(await android.isEnabled(), isTrue);
    });

    testWidgets('no second switch while fingerprint unlock is off', (t) async {
      await pumpTile(t, compact: true);
      expect(find.text('Biometric unlock'), findsOneWidget);
      expect(find.textContaining('Also confirm'), findsNothing);
    });

    testWidgets('the Security card names the fingerprint, not Touch ID', (
      t,
    ) async {
      await android.enable();
      await pumpTile(t, compact: false);

      expect(find.text('Unlock with fingerprint'), findsOneWidget);
      expect(find.text('Also confirm with fingerprint'), findsOneWidget);
      expect(find.textContaining('Touch ID'), findsNothing);
      expect(
        find.textContaining(
          'revealing the seed take fingerprint in place of the app password',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('still asked'), findsNothing);
    });

    testWidgets('where the platform has no confirmation path, no switch', (
      t,
    ) async {
      BiometricUnlockService.debugOverride = BiometricUnlockService.forTest(
        store: store,
        bridge: bridge,
        confirmPlatformSupported: false,
      );
      await BiometricUnlockService.instance.enable();
      await pumpTile(t, compact: true);
      expect(find.textContaining('Also confirm'), findsNothing);
    });
  });
}
