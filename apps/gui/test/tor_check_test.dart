import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/features/wallet_picker/tor_check.dart';
import 'package:templar_wallet/features/wallet_picker/entry_controls.dart';
import 'package:templar_wallet/theme/app_theme.dart';
import 'test_fonts.dart';
import 'package:provider/provider.dart';
import 'package:templar_wallet/app/app_state.dart';

void main() {
  setUpAll(loadTestFonts);
  testWidgets('Bootstrap uses actual progress, a relay animation and no logo', (
    tester,
  ) async {
    await warmUpWalletFonts(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const TorProgressView(phase: TorPhase.connecting, progress: 44),
      ),
    );
    expect(find.byType(RelayAnimation), findsOneWidget);
    expect(find.byType(TorLogo), findsNothing);
    expect(find.text('44%'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 330));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const TorProgressView(phase: TorPhase.failed, progress: 44),
      ),
    );
    expect(find.text('Tor unavailable'), findsOneWidget);
    expect(find.text('Retry Tor'), findsOneWidget);
    expect(find.text('Use direct connection'), findsOneWidget);
  });
  testWidgets('Startup preference is persisted independently of live routing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await warmUpWalletFonts(tester);
    final app = AppState();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: Column(children: [TorButton(), TorSettings()]),
          ),
        ),
      ),
    );
    if (torAvailable) {
      expect(find.byTooltip('Tor disconnected'), findsOneWidget);
    }
    expect(find.text('Tor disconnected'), findsOneWidget);
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getBool('pref_start_tor'),
      isTrue,
    );
    expect(TorSession.instance.connected, isFalse);
    await app.setStartTor(false);
  });
}
