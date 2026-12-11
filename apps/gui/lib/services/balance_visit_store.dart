// What each chain of a wallet held the last time its Dashboard was looked
// at, and which transactions the engine listed then, kept on this device.
//
// It feeds two lines on the Dashboard — the hero's "Since you last opened:
// +0.00500000 BTC, 2 payments" and a chain's "+0.00100000 LBTC since your last
// visit" — and nothing else: no balance is ever read back from here, only the
// difference between what the engine says now and what it said then, and the
// payments the engine lists now that it did not list then.
//
// Same home as the other per-wallet notes of this device
// ([CosignerLabelStore], [WalletCustomizationStore]): SharedPreferences, not
// the encrypted registry. The figures are balances in sats and the txids are
// public chain data; both stay local — they are not in a backup and are
// dropped with the wallet.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class BalanceVisitStore {
  static final BalanceVisitStore instance = BalanceVisitStore._();
  BalanceVisitStore._();

  static const _prefix = 'balance_visit_v1_';
  static const _txidsPrefix = 'balance_visit_txids_v1_';

  /// The key of one chain on one network (`liquid@liquid-testnet`): a wallet
  /// joined to a test server holds other coins there, and the two must never
  /// be compared.
  static String key(String chain, String network) => '$chain@$network';

  /// Sats per [key] as of the last visit; empty for a wallet never seen.
  Future<Map<String, int>> load(String walletId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_prefix$walletId');
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in m.entries)
          if (e.value is int) e.key: e.value as int,
      };
    } catch (_) {
      // A corrupt entry costs one line of the Dashboard, once.
      return {};
    }
  }

  /// Records [balances] over what is stored: a chain that is not named (not
  /// synced, on another network) keeps the figure it had.
  Future<void> remember(String walletId, Map<String, int> balances) async {
    if (balances.isEmpty) return;
    final merged = {...await load(walletId), ...balances};
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_prefix$walletId', jsonEncode(merged));
  }

  /// Every txid the engine listed on each chain ([key]) at a visit so far.
  /// A chain with no entry was never synced at a visit — or was seen before
  /// this was kept — so how many payments are new on it cannot be worked out.
  Future<Map<String, Set<String>>> loadTxids(String walletId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_txidsPrefix$walletId');
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final e in m.entries)
          if (e.value is List)
            e.key: {
              for (final t in e.value as List)
                if (t is String) t,
            },
      };
    } catch (_) {
      // A corrupt entry costs one count, once: no chain is known.
      return {};
    }
  }

  /// Adds [txids] to what is stored, chain by chain. Never drops one: a
  /// payment replaced or evicted since must not make the set look new.
  Future<void> rememberTxids(
    String walletId,
    Map<String, Set<String>> txids,
  ) async {
    if (txids.isEmpty) return;
    final stored = await loadTxids(walletId);
    final merged = {
      ...stored,
      for (final e in txids.entries) e.key: {...?stored[e.key], ...e.value},
    };
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_txidsPrefix$walletId',
      jsonEncode({for (final e in merged.entries) e.key: e.value.toList()}),
    );
  }

  /// The figures go with the wallet: a recycled id must not inherit them.
  Future<void> delete(String walletId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_prefix$walletId');
    await prefs.remove('$_txidsPrefix$walletId');
  }
}
