import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/app/app_state.dart';

void main() {
  test(
    'Electrum default, filter selection persists separately from developer mode',
    () async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      await state.loadPrefs();
      expect(state.blockFilters, isFalse);
      final calls = <bool>[];
      state.applyBitcoinSync = (value) async {
        calls.add(value);
      };
      await state.setBlockFilters(true);
      final next = AppState();
      await next.loadPrefs();
      expect(next.blockFilters, isTrue);
      expect(next.developerMode, isFalse);
      next.applyBitcoinSync = (_) async {
        throw const FormatException('blocked');
      };
      await expectLater(next.setBlockFilters(false), throwsFormatException);
      expect(next.blockFilters, isTrue);
      next.applyBitcoinSync = state.applyBitcoinSync;
      await next.setBlockFilters(false);
      await state.loadPrefs();
      expect(state.blockFilters, isFalse);
      expect(calls, [true, false]);
    },
  );
}
