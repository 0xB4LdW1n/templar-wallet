// The Settings sections as the rail names them: Network is called Network,
// Templar Protocol wears the Templar cross like any other icon, and the
// Network page no longer carries a second door to Templar Protocol.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/features/settings/settings_screen.dart';
import 'package:templar_wallet/shared/widgets/list_rows.dart';
import 'package:templar_wallet/shared/widgets/seal_mark.dart';
import 'package:templar_wallet/theme/app_theme.dart';
import 'package:templar_wallet/services/tor_transport.dart';

Future<Widget> _settings(SettingsSection section, {bool loans = false}) async {
  final state = AppState()..setActiveWallet('w1', name: 'W', type: 'Software');
  if (loans) {
    await state.setDeveloperMode(true);
    await state.setLoansEnabled(true);
  }
  return ChangeNotifierProvider<AppState>.value(
    value: state,
    child: MaterialApp(
      theme: AppTheme.dark(),
      home: SettingsScreen(section: section),
    ),
  );
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('network rows open the same inline editor and can be cancelled', (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 2600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(await _settings(SettingsSection.network));
    await t.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump(const Duration(milliseconds: 600));
    for (final key in [
      'bitcoin',
      'liquid',
      'relays',
      'btcExplorer',
      'liquidExplorer',
    ]) {
      await t.tap(find.byKey(ValueKey('edit-$key')));
      await t.pump(const Duration(milliseconds: 200));
      final field = find.byKey(ValueKey('field-$key'));
      expect(field, findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Save'), findsOneWidget);
      expect(t.widget<TextField>(field).maxLines, key == 'relays' ? 6 : 1);
      await t.enterText(field, 'invalid');
      await t.tap(find.text('Cancel'));
      await t.pump(const Duration(milliseconds: 200));
      expect(field, findsNothing);
    }
  });

  if (torAvailable) {
    testWidgets('Switch Bitcoin sync methods independently of developer mode', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final applied = <bool>[];
      final state = AppState()
        ..applyBitcoinSync = (value) async {
          applied.add(value);
        };
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const SettingsScreen(section: SettingsSection.network),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Block filters'), findsOneWidget);
      await t.tap(find.text('Block filters'));
      await t.pumpAndSettle();
      expect(state.blockFilters, isTrue);
      expect(find.textContaining('checks them locally'), findsOneWidget);
      await t.tap(find.text('Electrum'));
      await t.pumpAndSettle();
      expect(state.blockFilters, isFalse);
      expect(applied, [true, false]);
    });
  }

  test('the network section is named Network', () {
    expect(SettingsSection.network.label, 'Network');
  });

  testWidgets('Templar Protocol wears the cross, in the row\'s own ink', (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(await _settings(SettingsSection.network, loans: true));
    await t.pump(const Duration(milliseconds: 600));

    // One cross on the page: the rail's Templar Protocol row.
    final cross = t.widget<CrossGlyph>(find.byType(CrossGlyph));
    final row = find.ancestor(
      of: find.byType(CrossGlyph),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(of: row.first, matching: find.text('Templar Protocol')),
      findsOneWidget,
    );
    // Drawn like the other rows' icons: same size, same quiet ink.
    final wifi = t.widget<Icon>(find.byIcon(Icons.tune_outlined));
    expect(cross.size, wifi.size);
    expect(cross.color, wifi.color);
  });

  testWidgets('the Network page has no door to Templar Protocol', (t) async {
    t.view.physicalSize = const Size(1280, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(await _settings(SettingsSection.network));
    await t.pump(const Duration(milliseconds: 600));

    expect(find.text('Open Templar Protocol'), findsNothing);
    // What the page is for is still there.
    expect(find.text('Liquid network'), findsNothing);
    expect(find.text('Templar Protocol'), findsNothing);
    expect(find.textContaining('Order book'), findsNothing);
    expect(find.text('Edit nodes'), findsNothing);
    expect(find.text('Block explorers'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Privacy: Payjoin remains independent of Tor, with the relays the '
    'engine reports',
    (t) async {
      t.view.physicalSize = const Size(1280, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(await _settings(SettingsSection.network));
      await t.pump(const Duration(milliseconds: 600));

      final payjoin = find.byKey(const Key('settings-payjoin'));
      expect(payjoin, findsOneWidget);
      expect(
        find.text(
          'When the receiver asks for it, they can add one of their coins to '
          'your payment',
        ),
        findsOneWidget,
      );
      if (torAvailable) {
        expect(find.text('Use Tor'), findsOneWidget);
        expect(find.text('Always connect on startup'), findsOneWidget);
        expect(find.text('Not yet implemented'), findsNothing);
      }
      expect(find.text('Payjoin relays · from built-in default'), findsOne);
      expect(find.textContaining('https://pj.bobspacebkk.com'), findsOne);
      // Beside the relays, read-only: the directory a payjoin link's mailbox
      // is on.
      expect(find.text('Payjoin directory · from built-in default'), findsOne);
      expect(find.text('https://payjo.in'), findsOne);

      // Off: links are paid as normal payments, and no relay is in use.
      final app = Provider.of<AppState>(t.element(payjoin), listen: false);
      expect(app.payjoinEnabled, isTrue);
      await t.tap(
        find.descendant(of: payjoin, matching: find.byType(ListSwitch)),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(app.payjoinEnabled, isFalse);
      // Relay defaults remain editable even when outgoing Payjoin is off.
      expect(find.byKey(const ValueKey('edit-relays')), findsOneWidget);
      // Receiving uses the directory whatever this switch says.
      expect(find.text('Payjoin directory · from built-in default'), findsOne);
      expect(
        (await SharedPreferences.getInstance()).getBool('pref_payjoin_enabled'),
        isFalse,
      );
    },
  );
}
