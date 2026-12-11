// The privacy eye rolls an amount's characters to bullets and back instead
// of snapping — only while the eye is toggled. At rest an amount is one
// Text with one string, and under reduced motion it snaps as it always did.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';
import 'package:templar_wallet/shared/widgets/privacy.dart';

const _figure = '+0.00250000 BTC';
final _frame = GlobalKey();

Widget _host(AppState state, {bool reduced = false}) =>
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: _frame,
              child: Container(
                color: const Color(0xFF000000),
                width: 240,
                alignment: Alignment.centerRight,
                child: const Amount(
                  _figure,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(fontSize: 20, color: Color(0xFFFFFFFF)),
                ),
              ),
            ),
          ),
        ),
      ),
    );

/// The amount's pixels as they are painted now.
Future<Uint8List> _pixels(WidgetTester t) async {
  final boundary =
      _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await t.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  }))!;
}

/// The roll is painted over the resting text by a render object of its own.
final _rolling = find.byWidgetPredicate(
  (w) => w.runtimeType.toString() == '_RollBox',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('at rest an amount is one Text with one string', (t) async {
    final state = AppState();
    await t.pumpWidget(_host(state));
    final semantics = t.ensureSemantics();
    expect(find.text(_figure), findsOneWidget);
    expect(_rolling, findsNothing);
    expect(
      find.descendant(of: find.byType(Amount), matching: find.byType(Text)),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(_figure), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('toggled, it rolls through frames unlike either end, then '
      'rests as bullets', (t) async {
    final state = AppState();
    await t.pumpWidget(_host(state));
    final before = await _pixels(t);

    await state.toggleBalancesHidden();
    await t.pump();
    await t.pump(const Duration(milliseconds: 90));
    expect(_rolling, findsOneWidget);
    // Laid out and announced as the bullets from the first frame.
    expect(find.text(kMaskedAmount), findsOneWidget);
    expect(find.text(_figure), findsNothing);
    final mid = await _pixels(t);

    await t.pumpAndSettle();
    expect(_rolling, findsNothing);
    expect(find.text(kMaskedAmount), findsOneWidget);
    final after = await _pixels(t);

    expect(mid, isNot(equals(before)));
    expect(mid, isNot(equals(after)));
    expect(after, isNot(equals(before)));

    // And back: the bullets roll out, the figure in.
    await state.toggleBalancesHidden();
    await t.pump();
    await t.pump(const Duration(milliseconds: 90));
    expect(_rolling, findsOneWidget);
    expect(find.text(_figure), findsOneWidget);
    await t.pumpAndSettle();
    expect(_rolling, findsNothing);
    expect(await _pixels(t), equals(before));
  });

  testWidgets('a rebuild without a toggle rolls nothing', (t) async {
    final state = AppState();
    await t.pumpWidget(_host(state));
    t.element(find.byType(Amount)).markNeedsBuild();
    await t.pump();
    expect(_rolling, findsNothing);
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('under reduced motion it snaps', (t) async {
    final state = AppState();
    await t.pumpWidget(_host(state, reduced: true));
    await state.toggleBalancesHidden();
    await t.pump();
    expect(_rolling, findsNothing);
    expect(find.text(kMaskedAmount), findsOneWidget);
    expect(t.binding.hasScheduledFrame, isFalse);
  });
}
