// Offline by default. Explicit TOR_PREVIEW_LIB enables the Arti test.
// Regenerate with flutter test --no-pub tool/tor_preview_test.dart.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:templar_wallet/features/settings/settings_kit.dart';
import 'package:templar_wallet/shared/widgets/list_rows.dart';
import 'package:templar_wallet/theme/app_scheme.dart';
import 'package:templar_wallet/theme/app_theme.dart';
import 'package:templar_wallet/theme/app_typography.dart';

import '../test/test_fonts.dart';

import 'tor_preview.dart' hide main;

Widget _settings(AppScheme s, bool active, ValueChanged<bool> toggle) =>
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 72,
            child: Row(
              children: [
                Icon(Icons.arrow_back_rounded, color: s.inkSecondary, size: 20),
                const SizedBox(width: 12),
                Text('Settings', style: AppTypography.sectionTitle),
                const Spacer(),
                Icon(Icons.circle, size: 7, color: s.success),
                const SizedBox(width: 7),
                Text(
                  'Synced',
                  style: AppTypography.caption.copyWith(color: s.inkSecondary),
                ),
                const SizedBox(width: 12),
                TorButton(active: active, onTap: () => toggle(!active)),
                for (final icon in [
                  Icons.sync_outlined,
                  Icons.light_mode_outlined,
                  Icons.lock_outlined,
                ])
                  Padding(
                    padding: const EdgeInsets.only(left: 20),
                    child: Icon(icon, color: s.inkSecondary, size: 20),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: s.edge),
          const SizedBox(height: 32),
          Text('Advanced', style: AppTypography.pageTitle),
          const SizedBox(height: 26),
          SettingsGroup(
            label: 'Connection',
            children: [
              ListRow(
                glyph: (size, color) => onion(size),
                title: 'Tor',
                subtitle: active ? 'Connected' : 'Off',
                subtitleColor: active ? torViolet : s.inkSecondary,
                trailing: ListSwitch(value: active, onChanged: toggle),
              ),
              ListRow(
                icon: Icons.lock_clock_outlined,
                title: 'Always start with Tor',
                subtitle: 'Wait for Tor before opening the wallet.',
                trailing: ListSwitch(value: true, onChanged: (_) {}),
              ),
            ],
          ),
          const SettingsGap(),
          SettingsGroup(
            label: 'Bitcoin • Testnet4',
            children: [
              ListRow(
                icon: Icons.filter_alt_outlined,
                title: 'Block filters',
                subtitle: 'Scan blocks locally instead of using Electrum.',
                trailing: ListSwitch(value: false, onChanged: (_) {}),
              ),
            ],
          ),
        ],
      ),
    );

void main() {
  setUpAll(() async {
    await loadTestFonts();
    final root = Platform.environment['FLUTTER_ROOT'];
    final bytes = File(
      '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ).readAsBytesSync();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });
  testWidgets('Preview only – advanced settings and locked startup', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 520);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await warmUpWalletFonts(tester);
    final key = GlobalKey();
    final active = ValueNotifier(false);
    addTearDown(active.dispose);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        home: RepaintBoundary(
          key: key,
          child: Scaffold(
            body: Builder(
              builder: (context) {
                final s = AppScheme.of(context);
                return Row(
                  children: [
                    SizedBox(
                      width: 540,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: active,
                        builder: (_, value, _) =>
                            _settings(s, value, (v) => active.value = v),
                      ),
                    ),
                    VerticalDivider(color: s.edge, width: 1),
                    Expanded(child: startup(s, 45)),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsOneWidget);
    await tester.tap(find.byTooltip('Connect to Tor'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1800));
    expect(find.text('Connected'), findsOneWidget);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File(
        '../../docs/images/tor-preview.png',
      ).writeAsBytesSync(data!.buffer.asUint8List());
    });
    await tester.tap(find.byTooltip('Disconnect Tor'));
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsOneWidget);
  });
  testWidgets(
    'a tap starts Arti, reports real progress and disconnects',
    (tester) async {
      await warmUpWalletFonts(tester);
      final command = loadPreview();
      expect(command(0), -1);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: TorConnectionDemo(command: command),
        ),
      );
      await tester.tap(find.byTooltip('Connect to Tor'));
      await tester.pump();
      expect(find.text('Connecting to Tor'), findsOneWidget);
      final observed = <int>{};
      final elapsed = Stopwatch()..start();
      while (elapsed.elapsed < const Duration(seconds: 130)) {
        final status = command(0);
        if (observed.add(status)) debugPrint('Arti preview: $status');
        await tester.pump(const Duration(milliseconds: 260));
        if (status == 100 || status < 0) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
      }
      expect(find.text('Tor connected'), findsOneWidget);
      await tester.tap(find.byTooltip('Disconnect Tor'));
      await tester.pumpAndSettle();
      expect(command(0), -1);
      expect(find.text('Tor is off'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: previewLibrary.isEmpty,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
