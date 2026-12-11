// What each chain held at the last visit: kept per wallet, per chain and
// network, merged on every write, gone with the wallet.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:templar_wallet/services/balance_visit_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final store = BalanceVisitStore.instance;
  final btc = BalanceVisitStore.key('bitcoin', 'bitcoin-testnet');
  final lbtc = BalanceVisitStore.key('liquid', 'liquid-testnet');
  final lab = BalanceVisitStore.key('liquid', 'liquid-regtest');

  test('a wallet never seen has no last visit', () async {
    expect(await store.load('w1'), isEmpty);
  });

  test('a write keeps the chains it does not name', () async {
    await store.remember('w1', {btc: 100, lbtc: 200});
    // Liquid was not synced on this visit: its figure stays.
    await store.remember('w1', {btc: 150});
    expect(await store.load('w1'), {btc: 150, lbtc: 200});
  });

  test('the same chain on another network is another figure', () async {
    await store.remember('w1', {lbtc: 200});
    await store.remember('w1', {lab: 9000});
    expect(await store.load('w1'), {lbtc: 200, lab: 9000});
  });

  test('wallets do not share figures, and a deleted one leaves none', () async {
    await store.remember('w1', {btc: 100});
    await store.remember('w2', {btc: 5});
    await store.delete('w1');
    expect(await store.load('w1'), isEmpty);
    expect(await store.load('w2'), {btc: 5});
  });

  test('txids are kept per chain, merged, never dropped', () async {
    expect(await store.loadTxids('w1'), isEmpty);
    await store.rememberTxids('w1', {
      btc: {'a', 'b'},
      lbtc: <String>{},
    });
    // Liquid did not sync on this visit: it names nothing and keeps its set.
    await store.rememberTxids('w1', {
      btc: {'c'},
    });
    expect(await store.loadTxids('w1'), {
      btc: {'a', 'b', 'c'},
      lbtc: <String>{},
    });
    await store.delete('w1');
    expect(await store.loadTxids('w1'), isEmpty);
  });

  test('a corrupt entry reads as no last visit', () async {
    SharedPreferences.setMockInitialValues({
      'balance_visit_v1_w1': '{oops',
      'balance_visit_txids_v1_w1': '[oops',
    });
    expect(await store.load('w1'), isEmpty);
    expect(await store.loadTxids('w1'), isEmpty);
  });
}
