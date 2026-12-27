import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/features/settings/settings_screen.dart';
import 'package:templar_wallet/theme/app_layout.dart';
import 'package:templar_wallet/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Developer mode reveals three gates independently of Payjoin', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = AppState();
    await state.loadPrefs();
    expect(state.liquidDexEnabled, isFalse);
    expect(state.pegEnabled, isFalse);
    expect(state.loansEnabled, isFalse);
    expect(state.payjoinReceiveEnabled, isFalse);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const SettingsScreen(section: SettingsSection.advanced),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Features'), findsOneWidget);
    expect(find.byType(Switch), findsNWidgets(2));
    expect(find.text('Developer mode'), findsOneWidget);
    expect(find.text('Templar Protocol'), findsNothing);
    expect(find.text('LiquiDEX'), findsNothing);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(find.byType(Switch), findsNWidgets(5));
    expect(find.text('Payjoin receive'), findsOneWidget);
    expect(find.text('Receive with a payjoin link'), findsOneWidget);

    for (var index = 1; index < 5; index++) {
      await tester.tap(find.byType(Switch).at(index));
      await tester.pumpAndSettle();
    }
    expect(state.liquidDexEnabled, isTrue);
    expect(state.pegEnabled, isTrue);
    expect(state.loansEnabled, isTrue);
    expect(state.payjoinReceiveEnabled, isTrue);

    expect(find.text('Templar Protocol'), findsOneWidget);
    final restored = AppState();
    await restored.loadPrefs();
    expect(restored.liquidDexEnabled, isTrue);
    expect(restored.pegEnabled, isTrue);
    expect(restored.loansEnabled, isTrue);
    expect(restored.payjoinReceiveEnabled, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('pref_advanced_payjoin_receive_enabled'), isTrue);
    await state.setDeveloperMode(false);
    await tester.pumpAndSettle();
    expect(find.text('Templar Protocol'), findsNothing);
    expect(state.loansEnabled, isFalse);
    expect(state.pegEnabled, isFalse);
    expect(state.liquidDexEnabled, isFalse);
    expect(state.payjoinReceiveEnabled, isTrue);
  });

  testWidgets('the Advanced row names Payjoin receive once it is on', (
    tester,
  ) async {
    // The settings list with its summaries is the phone's.
    AppLayout.debugMobileOverride = true;
    addTearDown(() => AppLayout.debugMobileOverride = null);
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState();
    await state.loadPrefs();
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.dark(),
          // The phone shell gives the list its Scaffold.
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('All optional features are off'), findsOneWidget);
    await state.setPayjoinReceiveEnabled(true);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Payjoin receive'), findsOneWidget);
  });
}
