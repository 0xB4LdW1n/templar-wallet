import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/features/settings/seed_phrase_section.dart';
import 'package:templar_wallet/features/settings/backup_verify_section.dart';
import 'package:templar_wallet/theme/app_theme.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  testWidgets(
    'View and verify hides the words before checking the written copy',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      await warmUpWalletFonts(t);
      SeedRevealGate.reset();
      addTearDown(SeedRevealGate.reset);
      t.view.physicalSize = const Size(1400, 1200);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => AppState()
            ..setActiveWallet('wallet-1', name: 'Primary', type: 'Software'),
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const Scaffold(body: SeedPhraseCard(walletId: 'wallet-1')),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Backup check'), findsNothing);
      await t.tap(find.text('View and verify'));
      await t.pumpAndSettle();
      expect(find.text('Enter your app password'), findsOneWidget);
      expect(find.text('Seed phrase'), findsNothing);
      await t.enterText(find.byType(TextField).first, 'demo');
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(find.text('Seed phrase'), findsOneWidget);
      await t.tap(find.text('Verify from backup'));
      await t.pumpAndSettle();
      expect(find.text('Seed phrase'), findsNothing);
      expect(find.text('Verify your backup'), findsOneWidget);

      expect(find.byType(TextField), findsNWidgets(3));
      final fields = t.widgetList<TextField>(find.byType(TextField)).toList();
      final positions = fields
          .map((f) => int.parse(f.decoration!.labelText!.split(' ').last) - 1)
          .toList();
      expect(positions.toSet(), hasLength(3));
      expect(
        fields.every((f) => f.obscureText && f.controller!.text.isEmpty),
        isTrue,
      );
      await t.enterText(find.byType(TextField).first, 'wrong');
      await t.tap(find.text('Check backup'));
      await t.pumpAndSettle();
      expect(find.textContaining('do not match'), findsOneWidget);
      final store = BackupVerifiedStore.instance;
      expect(await store.lastVerified('wallet-1', sample: true), isNull);
      const demo = [
        'abandon',
        'ability',
        'able',
        'about',
        'above',
        'absent',
        'absorb',
        'abstract',
        'absurd',
        'abuse',
        'access',
        'accident',
      ];
      for (var i = 0; i < 3; i++) {
        await t.enterText(find.byType(TextField).at(i), demo[positions[i]]);
      }
      await t.tap(find.text('Check backup'));
      await t.pumpAndSettle();
      expect(await store.lastVerified('wallet-1', sample: true), isNotNull);
      expect(await store.lastVerified('wallet-1'), isNull);
      expect(find.text('3 words checked today'), findsOneWidget);
    },
  );
}
