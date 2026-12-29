import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../test_coins/test_coins.dart';
import '../test_coins/test_coins_card.dart';
import '../../app/routes.dart';
import '../../app/shell.dart' show syncActiveWallet;
import '../../app/app_state.dart';
import '../../bridge/bridge_provider.dart';
import '../../bridge/wallet_bridge.dart';
import '../../services/asset_registry_service.dart';
import '../../services/balance_visit_store.dart';
import '../../services/cosigner_label_store.dart';
import '../../services/fee_bump_store.dart';
import '../../services/issued_asset_store.dart';
import '../../services/price_history_service.dart';
import '../../services/price_service.dart';
import '../../shared/models/cosigner_label.dart';
import '../../shared/widgets/asset_card.dart';
import '../../shared/widgets/asset_logo.dart';
import '../../shared/widgets/badges.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/chain_switch.dart';
import '../../shared/widgets/cosigner_label_editor.dart';
import '../../shared/widgets/cosigner_ring.dart';
import '../../shared/widgets/plain_card.dart';
import '../../shared/widgets/hybrid_kit.dart';
import '../../shared/widgets/list_rows.dart';
import '../../shared/widgets/privacy.dart';
import '../../shared/widgets/segmented_switch.dart';
import '../../shared/widgets/share_donut.dart';
import '../../shared/widgets/value_chart.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../history/fee_bump_fold.dart';
import '../history/models/transaction.dart';
import '../liquid/asset_detail_dialog.dart';
import '../wallet_info/models/wallet_info.dart';
import 'models/balance_history.dart';
import '../utxos/models/pending_consolidation.dart';
import '../../services/pending_consolidation_store.dart';
import 'models/dashboard_data.dart';

// The Dashboard — the app's first moment (design.md, "The moments").
//
// The balance and its chart are the one rich thing on the page; everything
// around them is quiet. Top to bottom: the wallet's name and identity, the
// hero (figure, its other denomination and its change, Send and Receive, the
// chart and its two controls), the keys of a shared wallet, then one card for
// the chains: the ring that splits the balance between them and the ledger
// they share. Send is the screen's one filled accent control.

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.bridge});

  /// Test seam: the engine to ask. The app leaves it null and gets the
  /// process-wide [walletBridge]; a widget test hands in a stand-in so the
  /// page can be driven with the balances the test is about.
  final WalletBridge? bridge;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final WalletBridge _bridge = widget.bridge ?? walletBridge;
  DashboardData? _data;
  WalletInfo? _walletInfo;
  BalanceHistory? _history;
  bool _historyFailed = false;
  List<String> _hiddenAssets = [];
  Map<String, IssuedAssetEntry> _issuedAssets = {};
  bool _showHidden = false;
  bool _loading = true;
  String? _error;

  /// A rebuild is in flight from the open-failure card.
  bool _repairing = false;

  /// The last visit ([BalanceVisitStore]), read once for the wallet the page
  /// shows and kept for as long as the page stays up: what each chain held
  /// then, and the txids the engine listed on each chain then. Null until
  /// read; nothing is recorded before it is.
  Map<String, int>? _seenBalances;
  Map<String, Set<String>> _seenTxids = const {};
  String? _visitWallet;

  /// Everything the engine lists, both chains (`list_activity`); null when
  /// the call failed, and then no payment is counted.
  List<Transaction>? _activity;

  /// This wallet's fee bumps: the second transaction of one is not a payment
  /// of its own.
  List<FeeBumpRecord> _feeBumps = const [];
  int _lastSyncVersion = 0;
  AppState? _appState;

  @override
  void initState() {
    super.initState();
    final appState = context.read<AppState>();
    if (appState.cachedDashboard != null) {
      _data = appState.cachedDashboard;
      _loading = false;
    }
    _load();
    _loadHistory();
    // Refresh price on dashboard open
    PriceService.instance.fetch();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _appState = context.read<AppState>();
        _lastSyncVersion = _appState!.syncVersion;
        _appState!.addListener(_onAppStateChanged);
      }
    });
  }

  @override
  void dispose() {
    _appState?.removeListener(_onAppStateChanged);
    super.dispose();
  }

  void _onAppStateChanged() {
    final newVersion = _appState?.syncVersion ?? 0;
    if (newVersion != _lastSyncVersion && mounted) {
      _lastSyncVersion = newVersion;
      _load();
      _loadHistory();
    }
  }

  /// Balance history feeds the hero chart only — it loads on its own so a slow
  /// or failing call never holds up the first paint of the dashboard.
  Future<void> _loadHistory() async {
    if (!mounted) return;
    if (context.read<AppState>().syncState == SyncState.syncing) return;
    final walletId = context.read<AppState>().activeWalletId ?? 'wallet-1';
    try {
      final history = await _bridge.getBalanceHistory(walletId);
      if (mounted) {
        setState(() {
          _history = history;
          _historyFailed = false;
        });
      }
    } catch (_) {
      // The chart shows its own empty state; nothing else on Home depends on it.
      if (mounted) setState(() => _historyFailed = true);
    }
  }

  /// Prepends rows for consolidations the wallet engine has not caught up
  /// with. Dropped automatically once a sync returns the real transaction,
  /// since the txid is then already in the summary.
  Future<DashboardData> _withPendingConsolidations(
    String walletId,
    DashboardData data,
  ) async {
    final List<PendingConsolidation> pending;
    try {
      pending = await PendingConsolidationStore.instance.listAllFor(walletId);
    } catch (_) {
      return data;
    }
    if (pending.isEmpty) return data;
    final known = data.recentActivity.map((t) => t.txid).toSet();
    final extra =
        pending
            .where((p) => !known.contains(p.txid))
            .map(
              (p) => RecentActivityItem(
                txid: p.txid,
                direction: 'self',
                chain: p.chainKey,
                // Approximate: the real output is the inputs minus the fee.
                amount: '~${p.displayAmount}',
                ticker: p.ticker ?? 'BTC',
                timestamp: p.startedAt,
                confirmations: 0,
                note: p.activityNote,
              ),
            )
            .toList()
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    if (extra.isEmpty) return data;
    return data.withActivity([...extra, ...data.recentActivity]);
  }

  /// Drops the second transaction of a fee bump — a CPFP child, a replaced
  /// original — from the recent activity, as Activity folds it into the
  /// payment it belongs to: here it would read as a payment of its own.
  DashboardData _withoutBumpTwins(
    DashboardData data,
    List<FeeBumpRecord> records,
  ) {
    final gone = feeBumpHiddenTxids({
      for (final t in data.recentActivity) t.txid: t.confirmations > 0,
    }, records);
    if (gone.isEmpty) return data;
    return data.withActivity([
      for (final t in data.recentActivity)
        if (!gone.contains(t.txid)) t,
    ]);
  }

  Future<void> _load() async {
    if (!mounted) return;
    if (context.read<AppState>().syncState == SyncState.syncing) return;
    final walletId = context.read<AppState>().activeWalletId ?? 'wallet-1';
    // Never let a bridge failure strand the shimmer: an uncaught error here
    // would skip the setState below and leave Home permanently blank.
    DashboardData data;
    try {
      data = await _bridge.getWalletSummary(walletId);
    } catch (e) {
      if (mounted && _data == null) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
      return;
    }
    final liquidIds = data.assets
        .where((a) => a.ticker != 'BTC' && a.ticker != 'LBTC')
        .map((a) => a.assetId)
        .toList();
    // Blockstream's registry is Liquid testnet's: a regtest's asset ids
    // are never sent there (the engine names them from the lab's book).
    if (liquidIds.isNotEmpty && mounted && !data.isLiquidRegtest) {
      AssetRegistryService.instance.prefetchAll(liquidIds);
    }
    // A consolidation broadcast a minute ago is in no engine's history yet —
    // BDK picks it up on the next sync. Home would otherwise show the coins
    // gone from UTXOs and nothing at all here.
    data = await _withPendingConsolidations(walletId, data);
    var bumps = const <FeeBumpRecord>[];
    try {
      bumps = await FeeBumpStore.instance.listFor(data.walletId);
    } catch (_) {}
    data = _withoutBumpTwins(data, bumps);
    // The whole list, not the summary's few recent rows: the payments since
    // the last visit are counted from it, or not at all.
    List<Transaction>? activity;
    try {
      activity = await _bridge.listActivity(data.walletId);
    } catch (_) {}
    // The last visit is read before this one is written over it.
    Map<String, int>? seenBalances;
    var seenTxids = const <String, Set<String>>{};
    final firstForWallet = _visitWallet != data.walletId;
    if (firstForWallet) {
      _visitWallet = data.walletId;
      try {
        seenBalances = await BalanceVisitStore.instance.load(data.walletId);
        seenTxids = await BalanceVisitStore.instance.loadTxids(data.walletId);
      } catch (_) {
        seenBalances = const {};
      }
    }
    final hidden = await IssuedAssetStore.instance.getHiddenAssets();
    final issued = await IssuedAssetStore.instance.getIssuedAssets(walletId);
    // Fingerprint + xpub for the header's identity line — non-fatal if
    // unavailable.
    WalletInfo? info;
    try {
      info = await _bridge.getWalletInfo(walletId);
    } catch (_) {}
    if (mounted) {
      context.read<AppState>().cachedDashboard = data;
      setState(() {
        _data = data;
        _walletInfo = info;
        _hiddenAssets = hidden;
        _issuedAssets = issued;
        _loading = false;
        _error = null;
        _activity = activity;
        _feeBumps = bumps;
        if (firstForWallet) {
          _seenBalances = seenBalances;
          _seenTxids = seenTxids;
        }
      });
      _rememberVisit(data, activity);
    }
  }

  /// Makes what is on screen now the next "last visit": the figures of the
  /// chains that are synced, and the txids listed on them. The lines it
  /// feeds keep comparing with the visit read when the page opened.
  void _rememberVisit(DashboardData data, List<Transaction>? activity) {
    if (_seenBalances == null || _visitWallet != data.walletId) return;
    final holdings = _visitHoldings(data);
    final store = BalanceVisitStore.instance;
    store.remember(data.walletId, holdings);
    if (activity == null) return;
    store.rememberTxids(data.walletId, {
      for (final key in holdings.keys)
        key: {
          for (final t in activity)
            if (_visitKey(data, t.chain) == key) t.txid,
        },
    });
  }

  /// Per chain key ([BalanceVisitStore.key]): how many payments the engine
  /// lists now that it did not list at the last visit. A chain the last
  /// visit did not cover is absent: its count cannot be worked out.
  Map<String, int> get _paymentsSince {
    final data = _data;
    final activity = _activity;
    if (data == null || activity == null || _seenTxids.isEmpty) return const {};
    return _newPaymentsSince(
      activity: activity,
      seen: _seenTxids,
      bumps: _feeBumps,
      keyOf: (chain) => _visitKey(data, chain),
    );
  }

  void _reload() {
    setState(() {
      _loading = true;
      _error = null;
    });
    _load();
  }

  /// A multisig whose stored descriptor cannot be parsed is the one open
  /// failure the app can fix by itself: the cosigner keys are still in the
  /// registry, so the descriptor can be rebuilt from them. Every other
  /// failure here (a locked vault, a missing file) needs something else.
  bool get _canRepair {
    final state = context.read<AppState>();
    final multisig = (state.activeWalletType ?? '').toLowerCase().contains(
      'multisig',
    );
    final error = (_error ?? '').toLowerCase();
    // "Descriptor checksum mismatch" is BDK refusing a database that holds
    // another wallet's descriptor — the descriptor itself is fine, and a
    // rebuild would produce the same one.
    return multisig &&
        error.contains('descriptor') &&
        !error.contains('checksum');
  }

  Future<void> _repairWallet() async {
    final state = context.read<AppState>();
    final id = state.activeWalletId;
    if (id == null) return;
    setState(() => _repairing = true);
    try {
      await _bridge.repairMultisigWallet(id);
      if (!mounted) return;
      setState(() => _repairing = false);
      _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() => _repairing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not repair: ${e.toString().replaceFirst('Exception: wallet-ffi: ', '')}',
          ),
          backgroundColor: AppScheme.of(context).danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PageBackground.flat(
        child: _loading
            ? const _DashboardSkeleton()
            : _data == null
            ? _DashboardError(
                message: _error ?? 'Could not load the wallet',
                onRetry: _reload,
                onRepair: _canRepair ? _repairWallet : null,
                repairing: _repairing,
              )
            : ChangeNotifierProvider(
                key: ValueKey(_data!.walletId),
                create: (_) => ShareSelection(),
                child: RefreshIndicator(
                  notificationPredicate: (n) =>
                      Theme.of(context).platform == TargetPlatform.android &&
                      n.depth == 0,
                  onRefresh: () async {
                    final state = context.read<AppState>();
                    if (state.syncState != SyncState.syncing) {
                      await syncActiveWallet(state, _bridge);
                    }
                  },
                  child: _DashboardContent(
                    data: _data!,
                    lastVisit: _visitWallet == _data!.walletId
                        ? _seenBalances
                        : null,
                    paymentsSince: _paymentsSince,
                    walletInfo: _walletInfo,
                    history: _history,
                    historyFailed: _historyFailed,
                    hiddenAssets: _hiddenAssets,
                    issuedAssets: _issuedAssets,
                    showHidden: _showHidden,
                    onToggleShowHidden: () =>
                        setState(() => _showHidden = !_showHidden),
                  ),
                ),
              ),
      ),
    );
  }
}

// ── The last visit ───────────────────────────────────────────────────────────

/// The key of [chain] on the network [data] says it runs on.
String _visitKey(DashboardData data, TxChain chain) => switch (chain) {
  TxChain.bitcoin => BalanceVisitStore.key(_kBitcoin, data.bitcoinNetwork),
  TxChain.liquid => BalanceVisitStore.key(_kLiquid, data.liquidNetwork),
};

/// What each synced chain holds, by [BalanceVisitStore.key]. A chain that is
/// not synced has no figure worth comparing or keeping.
Map<String, int> _visitHoldings(DashboardData d) => {
  for (final (chain, ticker, network) in [
    (_kBitcoin, 'BTC', d.bitcoinNetwork),
    (_kLiquid, 'LBTC', d.liquidNetwork),
  ])
    if (_assetWithTicker(d.assets, ticker) case final a?
        when a.status == 'synced')
      BalanceVisitStore.key(chain, network): a.amount,
};

/// Per chain ([_kBitcoin], [_kLiquid]) that is synced and was at the last
/// visit: the sats it gained (or lost) since, when that is not nothing.
Map<String, int> _sinceVisit(DashboardData d, Map<String, int>? lastVisit) {
  if (lastVisit == null) return const {};
  return {
    for (final (chain, ticker, network) in [
      (_kBitcoin, 'BTC', d.bitcoinNetwork),
      (_kLiquid, 'LBTC', d.liquidNetwork),
    ])
      if (_assetWithTicker(d.assets, ticker) case final a?
          when a.status == 'synced')
        if (lastVisit[BalanceVisitStore.key(chain, network)] case final seen?
            when seen != a.amount)
          chain: a.amount - seen,
  };
}

/// Every chain the wallet has is synced and was seen at the last visit, so
/// the change of the whole since then can be stated.
bool _wholeKnown(DashboardData d, Map<String, int>? lastVisit) {
  if (lastVisit == null) return false;
  for (final (chain, ticker, network) in [
    (_kBitcoin, 'BTC', d.bitcoinNetwork),
    (_kLiquid, 'LBTC', d.liquidNetwork),
  ]) {
    final a = _assetWithTicker(d.assets, ticker);
    if (a == null) continue;
    if (a.status != 'synced') return false;
    if (!lastVisit.containsKey(BalanceVisitStore.key(chain, network))) {
      return false;
    }
  }
  return true;
}

/// Per chain key in [seen]: the payments in [activity] whose txid the last
/// visit did not list. Display arithmetic on the engine's own list — a set
/// difference, never an estimate. A transfer to the wallet itself is not a
/// payment, and the second transaction of a fee bump (a CPFP child, an RBF
/// replacement) is the payment it bumps, already counted or already known.
Map<String, int> _newPaymentsSince({
  required List<Transaction> activity,
  required Map<String, Set<String>> seen,
  required List<FeeBumpRecord> bumps,
  required String Function(TxChain) keyOf,
}) {
  final listed = {for (final t in activity) t.txid};
  final known = {for (final ids in seen.values) ...ids};
  final twins = {
    for (final b in bumps)
      if (known.contains(b.originalTxid) || listed.contains(b.originalTxid))
        b.replacementTxid,
  };
  final out = {for (final k in seen.keys) k: 0};
  final counted = <String>{};
  for (final t in activity) {
    final key = keyOf(t.chain);
    final before = seen[key];
    if (before == null || t.direction == TxDirection.self) continue;
    if (before.contains(t.txid) || twins.contains(t.txid)) continue;
    // A Liquid transaction may be listed once per asset it moved.
    if (!counted.add(t.txid)) continue;
    out[key] = out[key]! + 1;
  }
  return out;
}

// ── Page frame ────────────────────────────────────────────────────────────────

/// The page's gutter and its capped content column, shared by the content,
/// the skeleton and the error so the three line up exactly.
class _PageColumn extends StatelessWidget {
  const _PageColumn({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.all(AppSpacing.pagePadding(context)),
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppSpacing.contentMaxWidth,
            ),
            child: child,
          ),
        ),
      ],
    );
  }
}

// ── Load failure ──────────────────────────────────────────────────────────────
// Shown only when the very first load fails (no cached data to fall back on),
// e.g. the wallet could not be opened. Offline is NOT such a case — opening and
// address derivation work without a network.

class _DashboardError extends StatelessWidget {
  const _DashboardError({
    required this.message,
    required this.onRetry,
    this.onRepair,
    this.repairing = false,
  });
  final String message;
  final VoidCallback onRetry;

  /// Offered only for the failure it actually fixes: a multisig whose stored
  /// descriptor does not parse. Null otherwise — a button that cannot help is
  /// worse than no button on a screen where nothing else works.
  final VoidCallback? onRepair;
  final bool repairing;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    return Center(
      child: Padding(
        padding: EdgeInsets.all(AppSpacing.pagePadding(context)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: PlainCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Could not open this wallet',
                  style: AppTypography.sectionTitle.copyWith(color: s.ink),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  message,
                  style: AppTypography.bodySmall.copyWith(
                    color: s.inkSecondary,
                  ),
                ),
                if (onRepair != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'This wallet\'s descriptor was built from a key that could '
                    'not be used as it was written. The cosigner keys are still '
                    'here, so it can be rebuilt from them — same wallet, same '
                    'addresses, nothing to collect from your devices again.',
                    style: AppTypography.caption.copyWith(
                      color: s.inkSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xl),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    SecondaryButton(
                      label: 'Try again',
                      icon: Icons.refresh_outlined,
                      onPressed: onRetry,
                      isFullWidth: phone,
                    ),
                    if (onRepair != null)
                      SecondaryButton(
                        label: repairing
                            ? 'Repairing…'
                            : 'Rebuild from the keys',
                        icon: Icons.healing_outlined,
                        isLoading: repairing,
                        isFullWidth: phone,
                        onPressed: repairing ? null : onRepair,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Loading ───────────────────────────────────────────────────────────────────

/// The page during the first load: the same blocks in the same places, their
/// figures replaced by placeholders, so nothing jumps when the data lands.
class _DashboardSkeleton extends StatelessWidget {
  const _DashboardSkeleton();

  @override
  Widget build(BuildContext context) {
    if (AppLayout.isPhone(context)) {
      return _PageColumn(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HeroPanel(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: AppSpacing.lg),
                  const ShimmerBox(width: 96, height: 12),
                  const SizedBox(height: AppSpacing.lg),
                  const ShimmerBox(width: 200, height: 36),
                  const SizedBox(height: AppSpacing.sm),
                  const ShimmerBox(width: 240, height: 16),
                  const SizedBox(height: AppSpacing.lg),
                  const ShimmerBox(width: double.infinity, height: 160),
                  const SizedBox(height: AppSpacing.xxxl + AppSpacing.lg),
                  Row(
                    children: const [
                      Expanded(
                        child: ShimmerBox(
                          width: double.infinity,
                          height: AppSpacing.phoneControlHeight,
                          borderRadius: AppSpacing.radiusPhoneControl,
                        ),
                      ),
                      SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: ShimmerBox(
                          width: double.infinity,
                          height: AppSpacing.phoneControlHeight,
                          borderRadius: AppSpacing.radiusPhoneControl,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            const ShimmerBox(width: 64, height: 12),
            const SizedBox(height: AppSpacing.md),
            _skeletonCard(3),
          ],
        ),
      );
    }

    return _PageColumn(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ShimmerBox(width: 200, height: 32),
          const SizedBox(height: AppSpacing.sm),
          const ShimmerBox(width: 160, height: 16),
          const SizedBox(height: AppSpacing.xl),
          HeroPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _DesktopBalanceHeader(
                  balance: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(height: AppSpacing.sm),
                      ShimmerBox(width: 96, height: 12),
                      SizedBox(height: AppSpacing.md),
                      ShimmerBox(width: 280, height: 44),
                      SizedBox(height: AppSpacing.sm),
                      ShimmerBox(width: 320, height: 16),
                    ],
                  ),
                  send: ShimmerBox(
                    width: double.infinity,
                    height: AppSpacing.controlHeightLarge,
                  ),
                  receive: ShimmerBox(
                    width: double.infinity,
                    height: AppSpacing.controlHeightLarge,
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                const Wrap(
                  alignment: WrapAlignment.end,
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.sm,
                  children: [
                    ShimmerBox(width: 180, height: 32),
                    ShimmerBox(width: 280, height: 32),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                const ShimmerBox(width: double.infinity, height: 280),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _skeletonCard(3)),
              const SizedBox(width: AppSpacing.xl),
              Expanded(child: _skeletonCard(3)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _skeletonCard(int rows) => PlainCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            ShimmerBox(width: 24, height: 24, borderRadius: 999),
            SizedBox(width: AppSpacing.md),
            ShimmerBox(width: 96, height: 16),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        const ShimmerBox(width: 200, height: 28),
        for (var i = 0; i < rows; i++) ...[
          const SizedBox(height: AppSpacing.lg),
          const Row(
            children: [
              ShimmerBox(width: kListTile, height: kListTile),
              SizedBox(width: AppSpacing.md),
              Expanded(child: ShimmerBox(width: double.infinity, height: 16)),
            ],
          ),
        ],
      ],
    ),
  );
}

// ── Content ───────────────────────────────────────────────────────────────────

class _DashboardContent extends StatelessWidget {
  const _DashboardContent({
    required this.data,
    required this.lastVisit,
    required this.paymentsSince,
    required this.walletInfo,
    required this.history,
    required this.historyFailed,
    required this.hiddenAssets,
    required this.issuedAssets,
    required this.showHidden,
    required this.onToggleShowHidden,
  });
  final DashboardData data;

  /// Sats per chain key at the last visit; null until read.
  final Map<String, int>? lastVisit;

  /// New payments per chain key since the last visit ([_newPaymentsSince]).
  final Map<String, int> paymentsSince;
  final WalletInfo? walletInfo;
  final BalanceHistory? history;
  final bool historyFailed;
  final List<String> hiddenAssets;
  final Map<String, IssuedAssetEntry> issuedAssets;
  final bool showHidden;
  final VoidCallback onToggleShowHidden;

  @override
  Widget build(BuildContext context) {
    final phone = AppLayout.isPhone(context);
    return _PageColumn(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The mobile shell's own header already names the wallet directly
          // above; a phone opens on the balance.
          if (!phone)
            Reveal(
              child: _WalletHeader(name: data.walletName, info: walletInfo),
            ),
          Reveal(
            delay: 1,
            child: _Hero(
              data: data,
              lastVisit: lastVisit,
              paymentsSince: paymentsSince,
              history: history,
              historyFailed: historyFailed,
            ),
          ),
          // Joined to a test server with a faucet: the coins it pays, one
          // action each, where the balance they land in is.
          if (context.select<AppState, bool>(
            (st) => st.developerMode && testCoinsFor(st).isNotEmpty,
          )) ...[
            const SizedBox(height: AppSpacing.xl),
            const Reveal(delay: 2, child: TestCoinsCard()),
          ],
          // A shared wallet's keys, on the screen people actually open.
          if ((walletInfo?.cosignerKeys.length ?? 0) > 1) ...[
            const SizedBox(height: AppSpacing.xl),
            Reveal(delay: 2, child: _CosignerCard(info: walletInfo!)),
          ],
          // The split of the chains and their one ledger; on a phone, the
          // ring over one assets list and one activity list.
          const SizedBox(height: AppSpacing.xl),
          Reveal(
            delay: 2,
            child: _Chains(
              data: data,
              lastVisit: lastVisit,
              issuedAssets: issuedAssets,
              hiddenAssets: hiddenAssets,
              showHidden: showHidden,
              onToggleShowHidden: onToggleShowHidden,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Header (desktop) ──────────────────────────────────────────────────────────
// The wallet's name as the page title, and under it the one line of identity:
// what kind of wallet, and the master fingerprint that tells it apart from
// every other wallet built on another seed. The network sits on the right.
//
// Same metrics as `PageHeader`, which takes its meta as a plain string; this
// line carries a mono fingerprint and a copy button.

class _WalletHeader extends StatelessWidget {
  const _WalletHeader({required this.name, required this.info});

  final String name;
  final WalletInfo? info;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final type = context.select<AppState, String?>((st) => st.activeWalletType);
    final fp = info?.masterFingerprint ?? '';
    // A hardware wallet's label already carries its fingerprint.
    final typeLabel = type == null || type.isEmpty
        ? null
        : (fp.isNotEmpty && type.contains(fp)
              ? type.replaceAll(' ($fp)', '')
              : type);
    final hasMeta = typeLabel != null || fp.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.pageTitle.copyWith(color: s.ink),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              TestnetBadge(label: networkBadgeLabel(context)),
            ],
          ),
          if (hasMeta)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Row(
                children: [
                  if (typeLabel != null)
                    Text(
                      typeLabel,
                      style: AppTypography.caption.copyWith(
                        color: s.inkSecondary,
                      ),
                    ),
                  if (typeLabel != null && fp.isNotEmpty)
                    Text(
                      '  ·  ',
                      style: AppTypography.caption.copyWith(color: s.inkFaint),
                    ),
                  if (fp.isNotEmpty) ...[
                    Text(
                      fp,
                      style: AppTypography.monoSmall.copyWith(
                        color: s.inkSecondary,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    _CopyKeyButton(info: info!),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Copies the wallet's xpub — the fingerprint alone is not enough to
/// reconstruct it — or the fingerprint when there is no single xpub
/// (multisig). The glyph turns into a check for a moment.
class _CopyKeyButton extends StatefulWidget {
  const _CopyKeyButton({required this.info});
  final WalletInfo info;

  @override
  State<_CopyKeyButton> createState() => _CopyKeyButtonState();
}

class _CopyKeyButtonState extends State<_CopyKeyButton> {
  bool _copied = false;
  Timer? _reset;

  bool get _hasXpub => widget.info.xpub.isNotEmpty;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    final text = _hasXpub ? widget.info.xpub : widget.info.masterFingerprint;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final what = _hasXpub ? 'xpub' : 'fingerprint';
    return IconButton(
      tooltip: _copied ? 'Copied' : 'Copy $what',
      onPressed: _copy,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: AppSpacing.xl,
        height: AppSpacing.xl,
      ),
      iconSize: AppSpacing.iconSmall,
      color: s.inkSecondary,
      icon: AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        switchInCurve: AppMotion.settle,
        transitionBuilder: (child, anim) =>
            FadeTransition(opacity: anim, child: child),
        child: Icon(
          _copied ? Icons.check_outlined : Icons.content_copy_outlined,
          key: ValueKey(_copied),
        ),
      ),
    );
  }
}

// ── Keys ────────────────────────────────────────────────────────────────────
// Who can sign for this wallet, in the place people look first. It is the
// roster, not a count of signatures on a transaction, so no seal here.

class _CosignerCard extends StatefulWidget {
  const _CosignerCard({required this.info});

  final WalletInfo info;

  @override
  State<_CosignerCard> createState() => _CosignerCardState();
}

class _CosignerCardState extends State<_CosignerCard> {
  Map<String, CosignerLabel> _labels = const {};

  @override
  void initState() {
    super.initState();
    _loadLabels();
  }

  @override
  void didUpdateWidget(_CosignerCard old) {
    super.didUpdateWidget(old);
    if (old.info.id != widget.info.id) _loadLabels();
  }

  Future<void> _loadLabels() async {
    final labels = await CosignerLabelStore.instance.load(widget.info.id);
    if (mounted) setState(() => _labels = labels);
  }

  List<CosignerEntry> get _entries => resolveCosigners(
    cosignerKeys: widget.info.cosignerKeys,
    labels: _labels,
    localFingerprints: widget.info.localFingerprints,
  );

  Future<void> _openRoster([int? index]) async {
    await showCosignerRoster(
      context,
      entries: _entries,
      requiredSigs: widget.info.requiredSigs,
      initialIndex: index,
      onEdit: (entry) async {
        final edited = await showCosignerLabelEditor(
          context,
          label: entry.label,
          index: entry.index,
          subtitle: entry.fingerprint.isEmpty
              ? null
              : '${entry.fingerprint} · m/${entry.path}',
        );
        if (edited == null) return null;
        await CosignerLabelStore.instance.saveOne(widget.info.id, edited);
        await _loadLabels();
        // Hand the sheet the refreshed roster: it renders its own copy, and
        // the card behind it is not the thing the user is looking at.
        return _entries;
      },
    );
    // The roster edits labels in place, so the card behind it has to catch up
    // whether or not anything was changed.
    await _loadLabels();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final entries = _entries;
    final phone = AppLayout.isPhone(context);
    final shown = math.min(entries.length, maxRingIcons);
    final m = widget.info.requiredSigs;

    return PlainCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Keys',
                  style: AppTypography.sectionTitle.copyWith(color: s.ink),
                ),
              ),
              GhostButton(
                label: entries.length > shown ? 'See all' : 'Details',
                onPressed: () => _openRoster(),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CosignerRing(
                entries: entries,
                requiredSigs: m,
                size: phone ? 124 : 136,
                onTapEntry: (e) => _openRoster(e.index),
                onTapMore: () => _openRoster(),
              ),
              const SizedBox(width: AppSpacing.xl),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      m == null
                          ? '${entries.length} keys'
                          : 'Any $m of ${entries.length} keys can sign',
                      style: AppTypography.body.copyWith(color: s.ink),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    // The names, in order, so the ring's glyphs mean
                    // something without hovering every one of them.
                    for (final e in entries.take(maxRingIcons))
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                        child: Row(
                          children: [
                            Icon(
                              e.label.icon,
                              size: AppSpacing.iconSmall,
                              color: s.inkSecondary,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Text(
                                e.isLocal ? '${e.name} · this wallet' : e.name,
                                style: AppTypography.caption.copyWith(
                                  color: s.inkSecondary,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (entries.length > shown)
                      Text(
                        '+${entries.length - shown} more',
                        style: AppTypography.caption.copyWith(
                          color: s.inkFaint,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Hero ──────────────────────────────────────────────────────────────────────
// The figure, its other denomination and its change, the two verbs, and the
// chart. The figure is the whole-portfolio value of the native coins (BTC +
// LBTC); tokens without a price feed are listed below but not valued here.
//
// Tapping the figure swaps fiat for coin, and the chart follows: one unit for
// the whole hero, one way to change it. Fiat is an estimate from a third-party
// feed and the coin balance is the fact, so getting to the fact never costs
// more than one tap. The choice is per-visit state, not a preference — the
// settings toggle (BTC/sats) still decides *which* coin unit this shows.
//
// The chart is native-coin balance over time, valued in fiat (or shown as the
// raw coin balance). Everything is derived from two inputs: the wallet's
// balance history (a step function) and the BTC price series — neither of
// which is required for the hero to render.

enum _ChartRange {
  h24('24H', '1D', 'in 24 hours', Duration(hours: 24), 1),
  d7('7D', '1W', 'in 7 days', Duration(days: 7), 7),
  d30('30D', '1M', 'in 30 days', Duration(days: 30), 30),
  d90('90D', '3M', 'in 90 days', Duration(days: 90), 90),
  y1('1Y', '1Y', 'in 1 year', Duration(days: 365), 365),
  all('All', 'All', 'all time', null, 365);

  const _ChartRange(
    this.label,
    this.shortLabel,
    this.period,
    this.window,
    this.priceDays,
  );

  final String label;

  /// The phone's word for the range: six of them share one row there.
  final String shortLabel;

  /// What a change over this range is compared to: "+3.1% in 30 days".
  final String period;

  /// null = the whole history.
  final Duration? window;
  final int priceDays;
}

enum _ChainFilter { all, btc, liquid }

class _Hero extends StatefulWidget {
  const _Hero({
    required this.data,
    required this.lastVisit,
    required this.paymentsSince,
    required this.history,
    required this.historyFailed,
  });
  final DashboardData data;

  /// Sats per chain key at the last visit; null until read.
  final Map<String, int>? lastVisit;

  /// New payments per chain key since the last visit; a chain the last
  /// visit did not cover is absent.
  final Map<String, int> paymentsSince;
  final BalanceHistory? history;

  /// The history call failed — say so instead of loading forever.
  final bool historyFailed;

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> with SingleTickerProviderStateMixin {
  /// The figure (and the chart) shows the coin balance instead of fiat.
  bool _coinFirst = false;

  /// The figure counting from the balance it showed to the one a sync
  /// brought (design.md, "Motion": a changed figure tweens). At rest it is
  /// complete and the figure is the engine's.
  late final AnimationController _count = AnimationController(
    vsync: this,
    duration: AppMotion.grand,
    value: 1,
  );

  /// Where the count starts, per chain: (BTC sats, LBTC sats).
  (int, int) _countFrom = (0, 0);

  _ChartRange _range = _ChartRange.d30;
  _ChainFilter _chain = _ChainFilter.all;
  static _ChainFilter _filter(String? pinned) => switch (pinned) {
    _kBitcoin => _ChainFilter.btc,
    _kLiquid => _ChainFilter.liquid,
    _ => _ChainFilter.all,
  };

  List<PricePoint> _prices = const [];
  bool _pricesLoaded = false;
  bool _fetchingPrices = false;
  String _pricesKey = '';

  List<ChartPoint>? _series;
  String _seriesKey = '';
  Timer? _edgeTimer;

  /// The chart's own sample under the pointer, the finger or the arrow keys:
  /// while it is set the figure is the balance at that date.
  ChartPoint? _hover;

  @override
  void initState() {
    super.initState();
    _syncEdgeTimer();
    _loadPrices();
    // The currency lives on PriceService; switching it invalidates the series.
    PriceService.instance.addListener(_onPriceServiceChanged);
  }

  @override
  void dispose() {
    _edgeTimer?.cancel();
    _count.dispose();
    PriceService.instance.removeListener(_onPriceServiceChanged);
    super.dispose();
  }

  /// What the engine says each chain holds: (BTC sats, LBTC sats).
  static (int, int) _held(DashboardData d) {
    int sum(String ticker) => d.assets
        .where((a) => a.ticker == ticker)
        .fold<int>(0, (n, a) => n + a.amount);
    return (sum('BTC'), sum('LBTC'));
  }

  /// What the figure shows of each chain at this frame: the engine's
  /// figure, or a whole number of sats on the way to it.
  (int, int) _shown((int, int) to) {
    if (!_count.isAnimating) return to;
    final t = AppMotion.settle.transform(_count.value);
    int at(int from, int end) => (from + (end - from) * t).round();
    return (at(_countFrom.$1, to.$1), at(_countFrom.$2, to.$2));
  }

  /// "Now" quantised so the memo key is stable between ticks. Short ranges
  /// advance by the minute; long ones by the hour, where a minute is invisible.
  DateTime _nowBucket() {
    final now = DateTime.now();
    final step =
        _range.window != null && _range.window! <= const Duration(days: 7)
        ? const Duration(minutes: 1)
        : const Duration(hours: 1);
    return DateTime.fromMillisecondsSinceEpoch(
      (now.millisecondsSinceEpoch ~/ step.inMilliseconds) * step.inMilliseconds,
    );
  }

  /// Keeps the right edge of a short-range chart current while Home stays open;
  /// longer ranges ride on the sync/price rebuilds already happening.
  void _syncEdgeTimer() {
    final live =
        _range.window != null && _range.window! <= const Duration(days: 7);
    if (live == (_edgeTimer != null)) return;
    _edgeTimer?.cancel();
    _edgeTimer = live
        ? Timer.periodic(const Duration(minutes: 1), (_) {
            if (mounted) setState(() {});
          })
        : null;
  }

  @override
  void didUpdateWidget(covariant _Hero old) {
    super.didUpdateWidget(old);
    // The "All" range asks for as many days of price as the history spans.
    if (old.history != widget.history) _loadPrices();
    // A sync changed what the wallet holds: the figure counts there from
    // what it showed. Never on a plain rebuild, never across wallets, never
    // under the privacy eye (a masked figure has nothing to count) and
    // never under reduced motion.
    final before = _held(old.data);
    final now = _held(widget.data);
    if (before == now || old.data.walletId != widget.data.walletId) return;
    final masked = context.read<AppState>().balancesHidden;
    if (masked || AppMotion.reduced(context)) {
      _count.value = 1;
      return;
    }
    _countFrom = _shown(before);
    _count.forward(from: 0);
  }

  void _onPriceServiceChanged() => _loadPrices();

  /// Price days for the selected range. "All" walks up a ladder to the
  /// shortest series that still covers the wallet's history, so a young wallet
  /// does not download (and cache) a decade of prices it cannot use.
  int get _priceDays {
    if (_range.window != null) return _range.priceDays;
    final points = widget.history?.points ?? const <BalanceHistoryPoint>[];
    if (points.isEmpty) return 30;
    final span = DateTime.now().difference(points.first.time).inDays;
    for (final d in const [1, 7, 30, 90, 365]) {
      if (span <= d) return d;
    }
    return PriceHistoryService.allDays;
  }

  Future<void> _loadPrices() async {
    final currency = PriceService.instance.currency;
    final days = _priceDays;
    final key = '$currency|$days';
    // An empty series means offline/rate-limited, so a later price tick is
    // worth another try even though the key has not changed.
    final retryable = _pricesLoaded && _prices.isEmpty;
    if (_fetchingPrices || (key == _pricesKey && !retryable)) return;
    _fetchingPrices = true;
    _pricesKey = key;
    final series = await PriceHistoryService.instance.series(
      currency: currency,
      days: days,
    );
    _fetchingPrices = false;
    if (!mounted) return;
    setState(() {
      _prices = series;
      _pricesLoaded = true;
    });
  }

  void _selectRange(_ChartRange r) {
    if (r == _range) return;
    setState(() {
      _range = r;
      _hover = null;
    });
    _syncEdgeTimer();
    _loadPrices();
  }

  void _selectChain(_ChainFilter c) {
    context.read<ShareSelection>().pin(switch (c) {
      _ChainFilter.all => null,
      _ChainFilter.btc => _kBitcoin,
      _ChainFilter.liquid => _kLiquid,
    });
  }

  void _swapUnit() => setState(() {
    _coinFirst = !_coinFirst;
    _hover = null;
  });

  int _chainSats(BalanceHistoryPoint p) => switch (_chain) {
    _ChainFilter.all => p.btcSats + p.lbtcSats,
    _ChainFilter.btc => p.btcSats,
    _ChainFilter.liquid => p.lbtcSats,
  };

  int _currentSats(BalanceHistory h) => switch (_chain) {
    _ChainFilter.all => h.btcSats + h.lbtcSats,
    _ChainFilter.btc => h.btcSats,
    _ChainFilter.liquid => h.lbtcSats,
  };

  /// The balance step function clipped to the selected window, as
  /// (time, sats) pairs — always at least two samples.
  List<(DateTime, int)> _windowSamples(BalanceHistory h, DateTime now) {
    final points = h.points;
    final start = _range.window != null
        ? now.subtract(_range.window!)
        : (points.isNotEmpty
              ? points.first.time
              : now.subtract(const Duration(days: 30)));

    final out = <(DateTime, int)>[];
    int? carried;
    for (final p in points) {
      if (p.time.isBefore(start)) {
        carried = _chainSats(p);
        continue;
      }
      if (p.time.isAfter(now)) continue;
      out.add((p.time, _chainSats(p)));
    }
    // Balance before the window opened is the window's opening value —
    // without it a wallet that has not moved in 24h draws nothing at all.
    if (carried != null) out.insert(0, (start, carried));
    if (out.isEmpty) out.add((start, _currentSats(h)));
    out.add((now, _currentSats(h)));
    return out;
  }

  /// Fiat series: the balance is a step function, so resample onto an even
  /// grid — that is what makes the line move with price between transactions.
  List<ChartPoint> _fiatSeries(List<(DateTime, int)> samples, DateTime now) {
    final start = samples.first.$1;
    final spanMs = now.difference(start).inMilliseconds;
    final price = PriceHistoryService.instance;
    if (spanMs <= 0) {
      final sats = samples.last.$2;
      return [ChartPoint(now, sats / 1e8 * price.priceAt(now, _prices))];
    }
    const buckets = 120;
    final out = <ChartPoint>[];
    var index = 0;
    var held = samples.first.$2;
    for (var i = 0; i <= buckets; i++) {
      final t = start.add(Duration(milliseconds: spanMs * i ~/ buckets));
      while (index < samples.length && !samples[index].$1.isAfter(t)) {
        held = samples[index].$2;
        index++;
      }
      out.add(ChartPoint(t, held / 1e8 * price.priceAt(t, _prices)));
    }
    return out;
  }

  /// Built series, memoized on its inputs. [ValueChart] draws itself again
  /// whenever the list identity changes, so an unrelated rebuild (a price
  /// tick, a sync notification, the pointer moving) must hand back the very
  /// same list.
  List<ChartPoint> _seriesPoints(BalanceHistory? history, bool fiat) {
    // Keyed on content, not identity: a hash collision here would serve a
    // stale line for a different range or balance.
    final h = history;
    final hKey = h == null
        ? 'none'
        : '${h.points.length}.${h.btcSats}.${h.lbtcSats}.'
              '${h.points.isEmpty ? 0 : h.points.last.time.millisecondsSinceEpoch}';
    final pKey = _prices.isEmpty
        ? '0'
        : '${_prices.length}.${_prices.last.price}';
    final key =
        '$hKey|${_range.name}|${_chain.name}|$fiat|$pKey'
        '|${_nowBucket().millisecondsSinceEpoch}';
    final cached = _series;
    if (cached != null && key == _seriesKey) return cached;

    final List<ChartPoint> built;
    if (history == null) {
      built = const [];
    } else {
      final now = _nowBucket();
      final samples = _windowSamples(history, now);
      built = fiat
          ? _fiatSeries(samples, now)
          : [
              for (final (time, sats) in samples)
                ChartPoint(time, sats.toDouble()),
            ];
    }
    _series = built;
    _seriesKey = key;
    return built;
  }

  /// Percent change across the rendered series; null when it cannot be stated
  /// honestly (no history, or a zero opening value).
  double? _delta(List<ChartPoint> points) {
    if (points.length < 2) return null;
    final first = points.first.value;
    if (first <= 0) return null;
    return (points.last.value - first) / first * 100;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final useSats = context.select<AppState, bool>((st) => st.useSats);
    // Depend on the currency too, so the figure rebuilds when it changes.
    context.select<AppState, String>((st) => st.fiatCurrency);
    final hidden = balancesHidden(context);
    // Pure watch-only wallets cannot sign — no Send anywhere.
    final watchOnly = context.select<AppState, bool>(
      (st) => st.isActiveWalletWatchOnly,
    );
    final chain = context.select<ShareSelection, _ChainFilter>(
      (s) => _filter(s.pinned),
    );
    if (chain != _chain) {
      _hover = null;
      _chain = chain;
    }
    final history = widget.history;
    final bothChains =
        history != null && history.hasBitcoin && history.hasLiquid;
    final incoming = widget.data.recentActivity.where(
      (t) =>
          !t.isConfirmed &&
          t.direction == 'incoming' &&
          (chain == _ChainFilter.all ||
              t.chain == (chain == _ChainFilter.btc ? _kBitcoin : _kLiquid)) &&
          (t.ticker == 'BTC' || t.ticker == 'LBTC' || t.ticker == 'L-BTC'),
    );
    int satsOf((int, int) held) => switch (chain) {
      _ChainFilter.all => held.$1 + held.$2,
      _ChainFilter.btc => held.$1,
      _ChainFilter.liquid => held.$2,
    };
    final coin = chain == _ChainFilter.liquid ? 'LBTC' : 'BTC';
    final balanceLabel = switch (chain) {
      _ChainFilter.all => 'Total balance',
      _ChainFilter.btc => 'Bitcoin balance',
      _ChainFilter.liquid => 'Liquid balance',
    };
    final since = _heroSince(chain);

    return AnimatedBuilder(
      animation: PriceService.instance,
      builder: (context, _) {
        final price = PriceService.instance;
        // With no price feed there is only one number to show, so the swap
        // has nothing to swap to and the figure stays plain text.
        final swappable = price.hasPrice;
        final showCoin = _coinFirst || !swappable;

        // Offline (or rate-limited): coin balance is still the truth, so the
        // chart shows that rather than nothing. Until the series lands,
        // priceAt falls back to the spot price; with neither, every balance
        // would be multiplied by zero into a flat line, so stay on coin.
        final priceUnavailable = _pricesLoaded && _prices.isEmpty;
        final hasAnyPrice = _prices.isNotEmpty || price.btcPrice > 0;
        final fiat = !showCoin && !priceUnavailable && hasAnyPrice;
        final points = _seriesPoints(history, fiat);
        final symbol = price.symbol;
        String chartValue(double v) => hidden
            ? kMaskedAmount
            : fiat
            ? PriceService.formatFiat(v, symbol)
            : PriceService.formatUnit(v.round(), sat: useSats, coin: coin);

        // The figure and the line under it. While a sync's new balance
        // counts in, every frame is a whole figure (tabular, never cut);
        // while the chart is scrubbed, the figure is the chart's own sample
        // and the line under it is that sample's date.
        final past = _hover;
        final figure = AnimatedBuilder(
          animation: _count,
          builder: (context, _) {
            final sats = satsOf(_shown(_held(widget.data)));
            final coinStr = PriceService.formatUnit(
              sats,
              sat: useSats,
              coin: coin,
            );
            final fiatStr = price.totalFiatDisplay(sats);
            return _Figure(
              value: hidden
                  ? kMaskedAmount
                  : past != null
                  ? chartValue(past.value)
                  : (showCoin ? coinStr : fiatStr),
              splitUnit: !hidden && (past != null ? !fiat : showCoin),
              swapTo: swappable
                  ? (showCoin ? price.currency : (useSats ? 'sats' : 'BTC'))
                  : null,
              onSwap: swappable ? _swapUnit : null,
            );
          },
        );
        final now = AnimatedBuilder(
          animation: _count,
          builder: (context, _) {
            final sats = satsOf(_shown(_held(widget.data)));
            final coinStr = PriceService.formatUnit(
              sats,
              sat: useSats,
              coin: coin,
            );
            final fiatStr = price.totalFiatDisplay(sats);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _QuietLine(
                  other: swappable && !hidden
                      ? (showCoin ? fiatStr : coinStr)
                      : null,
                  delta: _delta(points),
                  period: _range.period,
                ),
                if (!hidden && incoming.isNotEmpty)
                  Text.rich(
                    TextSpan(
                      style: AppTypography.label.copyWith(
                        color: s.inkSecondary,
                      ),
                      children: [
                        TextSpan(
                          text: 'Incoming · ',
                          style: TextStyle(color: s.success),
                        ),
                        TextSpan(
                          text: _activityAmount(incoming.first),
                          style: AppTypography.numericSmall.copyWith(
                            color: s.inkSecondary,
                          ),
                        ),
                        TextSpan(
                          text:
                              ' · Pending${incoming.length > 1 ? ' · ${incoming.length - 1} more' : ''}',
                        ),
                      ],
                    ),
                  ),
                if (!hidden && since != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: _SinceLine(
                      sats: since.sats,
                      payments: since.payments,
                      coin: coin,
                      useSats: useSats,
                    ),
                  ),
              ],
            );
          },
        );
        final quiet = ScrubCaption(
          now: now,
          past: past == null
              ? null
              : Text(
                  scrubStamp(past.time),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyOf(
                    context,
                  ).copyWith(color: s.inkSecondary),
                ),
        );

        final chart = ValueChart(
          height: phone ? 160 : 280,
          points: points,
          axes: true,
          markLatest: true,
          // The figure is the read-out: the date under it, the value in it.
          showReadout: false,
          onCursor: (p) => setState(() => _hover = p),
          semanticLabel: '$balanceLabel over time',
          formatValue: chartValue,
          formatAxis: (v, step) => hidden
              ? ''
              : fiat
              ? _axisLabel(v, step, prefix: symbol)
              : useSats
              ? _axisLabel(v, step)
              : _axisLabel(v / 1e8, step / 1e8),
          emptyMessage: history != null
              ? 'No history yet'
              : widget.historyFailed
              ? 'Balance history unavailable'
              : 'Loading history…',
          // Draw again only when the user changes the view, not on the
          // per-minute edge refresh.
          animationKey: '${_range.name}|${_chain.name}|$fiat',
        );
        final priceNote = !showCoin && priceUnavailable
            ? Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  'No price history yet — the chart shows the coin balance',
                  style: AppTypography.caption.copyWith(color: s.inkFaint),
                ),
              )
            : null;

        if (phone) {
          return _phoneHero(
            context,
            balanceLabel: balanceLabel,
            figure: figure,
            quiet: quiet,
            chart: chart,
            priceNote: priceNote,
            bothChains: bothChains,
            watchOnly: watchOnly,
          );
        }
        return _desktopHero(
          context,
          balanceLabel: balanceLabel,
          figure: figure,
          quiet: quiet,
          chart: chart,
          priceNote: priceNote,
          bothChains: bothChains,
          watchOnly: watchOnly,
        );
      },
    );
  }

  /// What changed since the last visit for the chains the figure counts:
  /// the difference in sats, and the payments the engine lists that it did
  /// not then. A part is null when it cannot be worked out exactly — a chain
  /// not synced now, or not seen at the last visit — and the whole is null
  /// when neither part has anything to say (nothing changed, a first visit).
  ({int? sats, int? payments})? _heroSince(_ChainFilter chain) {
    final d = widget.data;
    final seen = widget.lastVisit;
    if (seen == null) return null;
    final scope = [
      if (chain != _ChainFilter.liquid) (_kBitcoin, 'BTC', d.bitcoinNetwork),
      if (chain != _ChainFilter.btc) (_kLiquid, 'LBTC', d.liquidNetwork),
    ];
    int? sats = 0;
    int? payments = 0;
    var any = false;
    for (final (id, ticker, network) in scope) {
      final a = _assetWithTicker(d.assets, ticker);
      if (a == null) continue;
      any = true;
      final key = BalanceVisitStore.key(id, network);
      final then = seen[key];
      sats = sats == null || then == null || a.status != 'synced'
          ? null
          : sats + a.amount - then;
      final n = widget.paymentsSince[key];
      payments = payments == null || n == null ? null : payments + n;
    }
    if (!any) return null;
    final moved = sats != null && sats != 0;
    final paid = payments != null && payments > 0;
    if (!moved && !paid) return null;
    return (sats: moved ? sats : null, payments: paid ? payments : null);
  }

  Widget _desktopHero(
    BuildContext context, {
    required String balanceLabel,
    required Widget figure,
    required Widget quiet,
    required Widget chart,
    required Widget? priceNote,
    required bool bothChains,
    required bool watchOnly,
  }) {
    return HeroPanel(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DesktopBalanceHeader(
            balance: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _BalanceLabel(label: balanceLabel),
                const SizedBox(height: AppSpacing.xs),
                figure,
                const SizedBox(height: AppSpacing.xs),
                quiet,
              ],
            ),
            send: watchOnly
                ? null
                : PrimaryButton(
                    label: 'Send',
                    icon: Icons.arrow_outward_outlined,
                    isFullWidth: true,
                    large: true,
                    onPressed: () => context.go(AppRoutes.send),
                  ),
            receive: SecondaryButton(
              label: 'Receive',
              icon: Icons.call_received_outlined,
              isFullWidth: true,
              large: true,
              onPressed: () => context.go(AppRoutes.receive),
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          LayoutBuilder(
            builder: (context, constraints) {
              // Give each switch a complete row in a narrow card. Wrap
              // also handles wider labels at larger text scales.
              final expand = constraints.maxWidth < 560;
              return Wrap(
                alignment: WrapAlignment.end,
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.sm,
                children: [
                  if (bothChains)
                    ChainSwitch<_ChainFilter>(
                      expand: expand,
                      iconOnly: constraints.maxWidth < 320,
                      selected: _chain,
                      onChanged: _selectChain,
                      all: _ChainFilter.all,
                      bitcoin: _ChainFilter.btc,
                      liquid: _ChainFilter.liquid,
                    ),
                  SegmentedSwitch<_ChartRange>(
                    dense: true,
                    expand: expand,
                    selected: _range,
                    onChanged: _selectRange,
                    options: [
                      for (final r in _ChartRange.values)
                        SegOption(value: r, label: r.label),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: AppSpacing.lg),
          chart,
          ?priceNote,
        ],
      ),
    );
  }

  Widget _phoneHero(
    BuildContext context, {
    required String balanceLabel,
    required Widget figure,
    required Widget quiet,
    required Widget chart,
    required Widget? priceNote,
    required bool bothChains,
    required bool watchOnly,
  }) {
    final s = AppScheme.of(context);
    final receive = SecondaryButton(
      label: 'Receive',
      icon: Icons.call_received_outlined,
      isFullWidth: true,
      onPressed: () => context.go(AppRoutes.receive),
    );
    return HeroPanel(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The network is stated once on a phone, here, where the number
          // is read.
          Row(
            children: [
              Expanded(
                child: _BalanceLabel(label: balanceLabel, withToggle: false),
              ),
              TestnetBadge(label: networkBadgeLabel(context)),
              const SizedBox(width: AppSpacing.xs),
              const PrivacyToggle(),
            ],
          ),
          figure,
          const SizedBox(height: AppSpacing.xs),
          quiet,
          const SizedBox(height: AppSpacing.lg),
          chart,
          ?priceNote,
          const SizedBox(height: AppSpacing.sm),
          _TextChips<_ChartRange>(
            selected: _range,
            onChanged: _selectRange,
            spread: true,
            options: [
              for (final r in _ChartRange.values) (r, r.shortLabel, null),
            ],
          ),
          if (bothChains)
            _TextChips<_ChainFilter>(
              selected: _chain,
              onChanged: _selectChain,
              options: [
                (_ChainFilter.all, 'All', null),
                (_ChainFilter.btc, 'BTC', s.bitcoin),
                (_ChainFilter.liquid, 'Liquid', s.liquid),
              ],
            ),
          const SizedBox(height: AppSpacing.lg),
          if (watchOnly)
            receive
          else
            Row(
              children: [
                Expanded(
                  child: PrimaryButton(
                    label: 'Send',
                    icon: Icons.arrow_outward_outlined,
                    isFullWidth: true,
                    onPressed: () => context.go(AppRoutes.send),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: receive),
              ],
            ),
        ],
      ),
    );
  }
}

/// A y-axis tick, compact enough to sit at the chart's edge. Only here may a
/// figure be shortened (`€1.25M`, `€850k`): a tick is a gridline's name, not
/// a balance. [step] is the gap between ticks, so the label carries exactly
/// the decimals that tell two ticks apart.
String _axisLabel(double v, double step, {String prefix = ''}) {
  int decimalsFor(double st) {
    var d = 0;
    var x = st.abs();
    while (d < 8 && (x - x.roundToDouble()).abs() > 1e-6 * math.max(1, x)) {
      x *= 10;
      d++;
    }
    return d;
  }

  String trim(String s) =>
      s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;

  String grouped(int n) {
    final digits = n.abs().toString();
    final b = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) b.write(',');
      b.write(digits[i]);
    }
    return (n < 0 ? '-' : '') + b.toString();
  }

  final a = v.abs();
  if (a >= 1e6 && step >= 1e4) {
    return '$prefix${trim((v / 1e6).toStringAsFixed(decimalsFor(step / 1e6)))}M';
  }
  if (a >= 1e4 && step >= 100) {
    return '$prefix${trim((v / 1e3).toStringAsFixed(decimalsFor(step / 1e3)))}k';
  }
  final d = decimalsFor(step);
  if (d == 0) return '$prefix${grouped(v.round())}';
  final fixed = v.toStringAsFixed(d);
  final dot = fixed.indexOf('.');
  return '$prefix${grouped(int.parse(fixed.substring(0, dot)))}'
      '${fixed.substring(dot)}';
}

/// The balance needs room for a full BTC figure even when the sidebar
/// is expanded. Measure inside the card so resizing and toggling the
/// sidebar use the same layout, including during loading.
class _DesktopBalanceHeader extends StatelessWidget {
  const _DesktopBalanceHeader({
    required this.balance,
    required this.send,
    required this.receive,
  });

  final Widget balance;
  final Widget? send;
  final Widget receive;

  @override
  Widget build(BuildContext context) {
    const buttonWidth = 152.0;
    final actionWidth = send == null
        ? buttonWidth
        : 2 * buttonWidth + AppSpacing.md;
    final actions = Row(
      children: [
        if (send != null) ...[
          Expanded(child: send!),
          const SizedBox(width: AppSpacing.md),
        ],
        Expanded(child: receive),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 300 + AppSpacing.lg + actionWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              balance,
              const SizedBox(height: AppSpacing.lg),
              actions,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: balance),
            const SizedBox(width: AppSpacing.lg),
            SizedBox(width: actionWidth, child: actions),
          ],
        );
      },
    );
  }
}

/// What the figure counts — "Total balance", or one chain's when the chain
/// switch narrows the hero — and on desktop the eye beside it.
class _BalanceLabel extends StatelessWidget {
  const _BalanceLabel({required this.label, this.withToggle = true});

  final String label;
  final bool withToggle;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final text = Text(
      label,
      style: AppTypography.eyebrow.copyWith(color: s.inkFaint),
    );
    if (!withToggle) return text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: text),
        const SizedBox(width: AppSpacing.xs),
        const PrivacyToggle(),
      ],
    );
  }
}

/// The figure: exact, never abbreviated. A coin figure splits into the number
/// in ink and its unit one size down in the faint ink; a fiat figure carries
/// its symbol in front and has nothing to split. A tap swaps the unit, and a
/// small swap glyph beside it says the number can be tapped.
class _Figure extends StatefulWidget {
  const _Figure({
    required this.value,
    required this.splitUnit,
    this.swapTo,
    this.onSwap,
  });

  final String value;
  final bool splitUnit;

  /// The unit a tap switches to; null when there is nothing to switch to.
  final String? swapTo;
  final VoidCallback? onSwap;

  @override
  State<_Figure> createState() => _FigureState();
}

class _FigureState extends State<_Figure> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final bigStyle = AppTypography.balanceHeroOf(
      context,
    ).copyWith(color: s.ink);
    final unitStyle =
        (phone
                ? AppTypography.balanceMediumOf(context)
                : AppTypography.balanceMedium)
            .copyWith(color: s.inkFaint);

    var number = widget.value;
    String? unit;
    if (widget.splitUnit) {
      final i = number.lastIndexOf(' ');
      if (i > 0) {
        unit = number.substring(i + 1);
        number = number.substring(0, i);
      }
    }

    Widget text = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(number, maxLines: 1, style: bigStyle),
        if (unit != null) ...[
          const SizedBox(width: AppSpacing.sm),
          Text(unit, maxLines: 1, style: unitStyle),
        ],
      ],
    );
    // A long sats figure scales down to the column instead of wrapping.
    text = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: text,
    );

    final onSwap = widget.onSwap;
    final to = widget.swapTo;
    if (onSwap == null || to == null) return text;

    final glyph = Icon(
      Icons.swap_vert_outlined,
      size: phone ? 20 : AppSpacing.iconSmall,
      color: _hover || _focus ? s.inkSecondary : s.inkFaint,
    );
    final body = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: text),
        const SizedBox(width: AppSpacing.sm),
        glyph,
      ],
    );
    final tappable = Semantics(
      button: true,
      label: '${widget.value}. Show $to',
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onSwap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onSwap,
          child: Container(
            foregroundDecoration: _focus
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                    border: Border.all(color: s.focus, width: 2),
                  )
                : null,
            child: body,
          ),
        ),
      ),
    );
    if (phone) return tappable;
    return Tooltip(message: 'Show $to', child: tappable);
  }
}

/// One quiet line under the figure: the other denomination, then the change
/// over the chart's range with its period spelled out.
class _QuietLine extends StatelessWidget {
  const _QuietLine({
    required this.other,
    required this.delta,
    required this.period,
  });

  /// "≈ 0.01734567 BTC" without the "≈"; null hides it (no price, masked).
  final String? other;

  /// Percent change over the range; null when it cannot be stated.
  final double? delta;
  final String period;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final style = AppTypography.bodyOf(context);
    final d = delta;
    // Sub-0.05% moves read as noise, not as a gain.
    final flat = d == null || d.abs() < 0.05;
    final up = d != null && d > 0;
    final ink = flat ? s.inkSecondary : (up ? s.success : s.danger);
    final o = other;

    final change = d == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!flat) ...[
                Icon(
                  up
                      ? Icons.arrow_upward_outlined
                      : Icons.arrow_downward_outlined,
                  size: AppSpacing.iconSmall,
                  color: ink,
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              Flexible(
                child: Text(
                  '${flat ? '' : (up ? '+' : '−')}'
                  '${(flat ? 0.0 : d.abs()).toStringAsFixed(1)}% $period',
                  style: style.copyWith(color: ink),
                ),
              ),
            ],
          );

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: AppSpacing.xs,
      children: [
        if (o != null)
          Text('≈ $o', style: style.copyWith(color: s.inkSecondary)),
        if (o != null && change != null)
          Text('  ·  ', style: style.copyWith(color: s.inkFaint)),
        ?change,
      ],
    );
  }
}

/// What changed since the last visit, for the figure above it (design.md,
/// "The balance and its chart"): "Since you last opened: +0.00500000 BTC,
/// 2 payments". The difference is in the figure's own coin unit — the coin
/// is the fact, a fiat difference would mostly be the price moving — and the
/// count is of payments the engine lists that it did not list then. Either
/// part may be missing; the caller draws no line when both are.
class _SinceLine extends StatelessWidget {
  const _SinceLine({
    required this.sats,
    required this.payments,
    required this.coin,
    required this.useSats,
  });

  final int? sats;
  final int? payments;
  final String coin;
  final bool useSats;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final words = AppTypography.caption.copyWith(color: s.inkSecondary);
    final d = sats;
    final n = payments;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: 'Since you last opened: ',
            style: AppTypography.caption.copyWith(color: s.inkFaint),
          ),
          if (d != null)
            TextSpan(
              text:
                  '${d > 0 ? '+' : '−'}'
                  '${PriceService.formatUnit(d.abs(), sat: useSats, coin: coin)}',
              style: AppTypography.numericSmall.copyWith(
                color: d > 0 ? s.success : s.inkSecondary,
              ),
            ),
          if (d != null && n != null) TextSpan(text: ', ', style: words),
          if (n != null)
            TextSpan(text: '$n payment${n == 1 ? '' : 's'}', style: words),
        ],
      ),
      maxLines: 2,
    );
  }
}

// ── Phone chart controls ──────────────────────────────────────────────────────

/// A row of words, one of them chosen: the phone's quiet stand-in for a
/// segmented track. Each word is a 48 dp target; the chosen one sits on the
/// selected surface in the primary ink, the rest are faint. [spread] shares
/// the row out evenly — for the six ranges — where the default packs the
/// words to the left. A chain may carry its 6 px dot.
class _TextChips<T> extends StatelessWidget {
  const _TextChips({
    required this.options,
    required this.selected,
    required this.onChanged,
    this.spread = false,
  });

  /// (value, label, chain dot).
  final List<(T, String, Color?)> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool spread;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final motion = AppMotion.of(context, AppMotion.quick);
    return Row(
      mainAxisSize: spread ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: spread
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.start,
      children: [
        for (final (value, label, dot) in options)
          Semantics(
            button: true,
            selected: value == selected,
            label: label,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(value),
              child: ConstrainedBox(
                // A word is a control: it clears the touch floor on both axes
                // even though the chosen surface inside it is smaller.
                constraints: const BoxConstraints(
                  minHeight: AppLayout.minTouchTarget,
                  minWidth: AppLayout.minTouchTarget,
                ),
                child: Center(
                  widthFactor: 1,
                  child: AnimatedContainer(
                    duration: motion,
                    curve: AppMotion.settle,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: value == selected
                          ? s.selected
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (dot != null) ...[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: dot,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                        ],
                        Text(
                          label,
                          style: AppTypography.label.copyWith(
                            color: value == selected ? s.ink : s.inkFaint,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ── Rows ──────────────────────────────────────────────────────────────────────
// The chains' ledger and the phone's lists share one row: a leading glyph in
// the icon column, a title (with an optional ticker tag), one line under it, and
// an amount column on the right. Same metrics as `ListRow` — which takes only
// an icon — so an asset's own logo can head the row.

class _DataRow extends StatefulWidget {
  const _DataRow({
    required this.leading,
    required this.title,
    this.tag,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onHover,
    this.selected = false,
    this.chevron = false,
    this.gutter = kListPad,
    this.indent = 0,
  });

  /// Sits centred in the 32 px icon column.
  final Widget leading;
  final String title;

  /// A ticker beside the title.
  final String? tag;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// The pointer came over the row, or left it. Only a row with [onTap]
  /// answers the pointer.
  final ValueChanged<bool>? onHover;

  /// The chosen row: the selected surface step (design.md, "Surfaces").
  final bool selected;
  final bool chevron;

  /// The row's side inset: the list's own, or the card's when the row sits
  /// inside a card whose header uses the card padding.
  final double gutter;

  /// A further step in on the leading side, for a row that belongs to the
  /// one above it (a Liquid token under Liquid). The amounts keep one edge.
  final double indent;

  @override
  State<_DataRow> createState() => _DataRowState();
}

class _DataRowState extends State<_DataRow> {
  bool _hover = false;
  bool _down = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final onTap = widget.onTap;
    final sub = widget.subtitle;

    final content = Row(
      children: [
        SizedBox(
          width: kListTile,
          height: kListTile,
          child: Center(child: widget.leading),
        ),
        const SizedBox(width: kListGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyOf(
                        context,
                      ).copyWith(color: s.ink),
                    ),
                  ),
                  if (widget.tag != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    AssetBadge(ticker: widget.tag!),
                  ],
                ],
              ),
              ?sub,
            ],
          ),
        ),
        if (widget.trailing != null) ...[
          const SizedBox(width: AppSpacing.md),
          widget.trailing!,
        ],
        if (widget.chevron) ...[
          const SizedBox(width: AppSpacing.xs),
          Icon(
            Icons.chevron_right_outlined,
            size: AppSpacing.icon,
            color: s.inkFaint,
          ),
        ],
      ],
    );

    final body = AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.instant),
      curve: AppMotion.settle,
      color: widget.selected
          ? s.selected
          : onTap == null
          ? Colors.transparent
          : _down
          ? s.pressed
          : _hover
          ? s.hover
          : Colors.transparent,
      foregroundDecoration: _focus && onTap != null
          ? BoxDecoration(border: Border.all(color: s.focus, width: 2))
          : null,
      constraints: BoxConstraints(
        minHeight: phone && sub != null
            ? AppSpacing.rowHeight + AppSpacing.sm
            : AppSpacing.rowHeight,
      ),
      padding: EdgeInsets.fromLTRB(
        widget.gutter + widget.indent,
        AppSpacing.sm,
        widget.gutter,
        AppSpacing.sm,
      ),
      child: content,
    );

    if (onTap == null) return MergeSemantics(child: body);
    return Semantics(
      button: true,
      selected: widget.selected ? true : null,
      child: MergeSemantics(
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (v) {
            setState(() {
              _hover = v;
              if (!v) _down = false;
            });
            widget.onHover?.call(v);
          },
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            onTapDown: (_) => setState(() => _down = true),
            onTapUp: (_) => setState(() => _down = false),
            onTapCancel: () => setState(() => _down = false),
            child: body,
          ),
        ),
      ),
    );
  }
}

/// A row's subtitle in the caption voice.
Widget _caption(BuildContext context, String text, {Color? color}) {
  final s = AppScheme.of(context);
  return Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: AppTypography.caption.copyWith(color: color ?? s.inkSecondary),
  );
}

/// Rows of one list, hairlines between them inset past the icon column.
List<Widget> _ruled(BuildContext context, List<Widget> rows, double gutter) {
  final s = AppScheme.of(context);
  return [
    for (var i = 0; i < rows.length; i++) ...[
      if (i > 0)
        Divider(
          height: 1,
          thickness: 1,
          color: s.edge,
          indent: gutter + kListTile + kListGap,
        ),
      rows[i],
    ],
  ];
}

/// "1 coin" / "3 coins".
String _coins(int n) => '$n coin${n == 1 ? '' : 's'}';

/// Opens a token the way a transaction is opened: the detail dialog (a sheet
/// on a phone), the same one the Liquid page shows. The issuance record, if
/// this wallet issued the asset, is read first so the dialog can say so.
Future<void> _openToken(BuildContext context, AssetGroup g) async {
  final walletId = context.read<AppState>().activeWalletId;
  var issued = const <String, IssuedAssetEntry>{};
  if (walletId != null) {
    try {
      issued = await IssuedAssetStore.instance.getIssuedAssets(walletId);
    } catch (_) {
      // No record readable: the asset still opens, as one merely held.
    }
  }
  if (!context.mounted) return;
  final id = g.main.assetId;
  await showAssetDetailDialog(
    context,
    asset: g.main,
    reissuanceToken: g.reissuanceToken,
    issued: issued[id],
    isReissuanceToken: issued.values.any((e) => e.tokenId == id),
  );
}

/// A Liquid token: named by the registry where it is known, and saying so.
Widget _tokenRow(
  BuildContext context,
  AssetGroup g, {
  required bool masked,
  required bool isHidden,
  double gutter = kListPad,
  double indent = 0,
  VoidCallback? onTap,
}) {
  final registry = AssetRegistryService.instance;
  final asset = g.main;
  final ticker = registry.displayTicker(asset);
  final name = registry.displayName(asset);
  final info = registry.get(asset.assetId);
  final details = <String>[
    if (info?.domain != null && info!.domain!.isNotEmpty) info.domain!,
    if (g.reissuanceToken != null) 'Reissuance token',
    if (isHidden) 'Hidden',
  ];
  return _DataRow(
    leading: AssetLogo(ticker: asset.ticker, size: 24),
    title: name == 'Unknown Asset' ? ticker : name,
    tag: name == 'Unknown Asset' ? null : ticker,
    gutter: gutter,
    indent: indent,
    onTap: onTap,
    subtitle: _caption(
      context,
      details.isEmpty ? 'Liquid asset' : details.join(' · '),
    ),
    // Room for an eight-decimal token amount and its ticker: a holding is
    // never cut to an ellipsis.
    trailing: ListAmount(
      value: masked ? kMaskedAmount : asset.displayAmount,
      maxWidth: 220,
    ),
  );
}

/// One transaction: which way it went, what it was, how settled it is, and
/// how much.
/// The engine's amount with the direction's sign: "+" for incoming,
/// a true minus for outgoing. A self-transfer keeps its own string.
String _activityAmount(RecentActivityItem tx) {
  final raw = tx.amount.trim();
  if (tx.direction == 'self') return raw;
  final bare = raw.replaceFirst(RegExp(r'^[+\-−]'), '');
  return tx.direction == 'incoming' ? '+$bare' : '−$bare';
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.tx, this.gutter = kListPad});

  final RecentActivityItem tx;
  final double gutter;

  /// "tb1q…4x2p" as the engine gives it, or the txid cut the same way.
  static String _short(String s) =>
      s.length <= 14 ? s : '${s.substring(0, 6)}…${s.substring(s.length - 4)}';

  /// The fiat value of a BTC/LBTC amount, read off the engine's own string;
  /// null for a token (no price) or anything that does not parse.
  String? get _fiat {
    final parts = tx.amount
        .trim()
        .replaceFirst(RegExp(r'^[+\-−~]'), '')
        .split(' ');
    if (parts.length != 2) return null;
    final n = double.tryParse(parts[0].replaceAll(',', ''));
    if (n == null) return null;
    final int sats;
    switch (parts[1].toUpperCase()) {
      case 'BTC' || 'LBTC' || 'L-BTC':
        sats = (n * 1e8).round();
      case 'SATS' || 'SAT':
        sats = n.round();
      default:
        return null;
    }
    return PriceService.instance.fiatDisplay(sats);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final masked = balancesHidden(context);
    final isIn = tx.direction == 'incoming';
    final isSelf = tx.direction == 'self';
    final who = tx.counterparty;
    final id = who != null && who.isNotEmpty ? _short(who) : _short(tx.txid);
    final state = tx.isConfirmed
        ? '${tx.confirmations} confirmation${tx.confirmations == 1 ? '' : 's'}'
        : 'Pending';

    return _DataRow(
      gutter: gutter,
      onTap: () => context.go(AppRoutes.history),
      leading: ListIconTile(
        icon: isSelf
            ? Icons.swap_horiz_outlined
            : isIn
            ? Icons.call_received_outlined
            : Icons.arrow_outward_outlined,
      ),
      title:
          tx.note ??
          (isSelf
              ? 'Internal transfer'
              : isIn
              ? (tx.isConfirmed ? 'Received' : 'Incoming')
              : 'Sent'),
      subtitle: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: id,
              style: AppTypography.monoSmall.copyWith(color: s.inkSecondary),
            ),
            TextSpan(
              text: ' · $state',
              style: AppTypography.caption.copyWith(color: s.inkFaint),
            ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: AnimatedBuilder(
        animation: PriceService.instance,
        builder: (_, _) => ListAmount(
          value: masked ? kMaskedAmount : _activityAmount(tx),
          unit: masked ? null : _fiat,
          valueColor: isIn ? s.success : s.ink,
          maxWidth: 160,
        ),
      ),
    );
  }
}

// ── Chains: the split and its ledger ─────────────────────────────────────────
//
// Below the hero the wallet stops being one number and becomes two chains: a
// row reading "+100 USDT" says nothing about which chain settled it, and BTC
// and LBTC are not interchangeable. One card says it. A ring splits what the
// wallet holds between Bitcoin and Liquid, each slice in its chain's hue, and
// beside it runs one ledger: the two chains as rows, Liquid's tokens and its
// loans under Liquid, then the latest activity of both.
//
// The ring and the ledger share one selection ([ShareSelection]). The pointer
// on a slice or on a chain's row previews that chain — the other one drains —
// and a tap pins it: the activity narrows to it. The balance chart follows the pin.
//
// Four things here are alive, each a fact (design.md, "Motion"): a chain with
// a payment still unconfirmed breathes and says how many; a balance that
// changed since the last visit says by how much; funds that land while the
// page is open count up and draw their slice again; and a chain that holds
// nothing offers Receive instead of a row of zeros.
//
// A phone keeps its two lists — assets, then activity — under the ring alone:
// the rows right below it are its legend.

const String _kBitcoin = 'bitcoin';
const String _kLiquid = 'liquid';

AssetBalance? _assetWithTicker(List<AssetBalance> assets, String ticker) {
  for (final a in assets) {
    if (a.ticker == ticker) return a;
  }
  return null;
}

/// One chain as the split and the ledger see it.
class _Chain {
  const _Chain({
    required this.id,
    required this.title,
    required this.native,
    required this.pending,
    required this.since,
  });

  /// [_kBitcoin] or [_kLiquid]: the slice's id and the activity's `chain`.
  final String id;
  final String title;

  /// The chain's own coin — BTC or LBTC.
  final AssetBalance native;

  /// Transactions on this chain still waiting for a block.
  final int pending;

  /// Sats gained (or lost) since the last visit; null when nothing changed
  /// or there is no last visit to compare with.
  final int? since;

  String get coin => id == _kLiquid ? 'LBTC' : 'BTC';
  bool get synced => native.status == 'synced';

  /// Holds nothing and expects nothing: the row offers Receive.
  bool get empty => synced && native.amount <= 0 && pending == 0;
}

/// What a build of the card reads from the app once, outside its builders.
typedef _Look = ({bool useSats, bool masked, bool loans, bool hasLiquid});

class _Chains extends StatefulWidget {
  const _Chains({
    required this.data,
    required this.lastVisit,
    required this.issuedAssets,
    required this.hiddenAssets,
    required this.showHidden,
    required this.onToggleShowHidden,
  });

  final DashboardData data;

  /// Sats per chain at the last visit ([BalanceVisitStore.key]); null until
  /// read.
  final Map<String, int>? lastVisit;
  final Map<String, IssuedAssetEntry> issuedAssets;
  final List<String> hiddenAssets;
  final bool showHidden;
  final VoidCallback onToggleShowHidden;

  @override
  State<_Chains> createState() => _ChainsState();
}

class _ChainsState extends State<_Chains> {
  late final _selection = context.read<ShareSelection>();
  late final Listenable _live = Listenable.merge([
    _selection,
    PriceService.instance,
  ]);

  /// The chains whose balance grew while the page was open, and a serial
  /// that tells the ring a new arrival from the one it already drew.
  Set<String> _arrived = const {};
  int _arrivalSerial = 0;

  /// Below this the ring sits over the ledger: side by side the ledger
  /// would be too narrow for an amount and an address on one line.
  static const double _sideBySide = 880;

  /// The ring's column beside the ledger.
  static const double _ringColumn = 296;

  /// Enough to answer "did it arrive?" without becoming the Activity screen.
  static const int _shown = 5;

  static const double _pad = AppSpacing.cardPadding;

  /// How far Liquid's own rows step in under Liquid: one icon column.
  static const double _nest = kListTile + kListGap;

  @override
  void didUpdateWidget(covariant _Chains old) {
    super.didUpdateWidget(old);
    if (old.data.walletId != widget.data.walletId) return;
    final before = _visitHoldings(old.data);
    final now = _visitHoldings(widget.data);
    final arrived = {
      for (final e in now.entries)
        if ((before[e.key] ?? e.value) < e.value) e.key.split('@').first,
    };
    if (arrived.isNotEmpty) {
      _arrived = arrived;
      _arrivalSerial++;
    }
  }

  List<_Chain> get _chains {
    final d = widget.data;
    int pending(String chain) => d.recentActivity
        .where((t) => t.chain == chain && !t.isConfirmed)
        .length;
    final btc = _assetWithTicker(d.assets, 'BTC');
    final lbtc = _assetWithTicker(d.assets, 'LBTC');
    // The hero says by how much the whole changed since the last visit. A
    // chain's row says its part only where that adds something: when the
    // whole is made of two parts, or when the whole cannot be stated (a
    // chain the last visit did not see). With one chain moved and the whole
    // known, its line would repeat the hero's figure.
    final since = _sinceVisit(d, widget.lastVisit);
    final parts = since.length > 1 || !_wholeKnown(d, widget.lastVisit)
        ? since
        : const <String, int>{};
    return [
      if (btc != null)
        _Chain(
          id: _kBitcoin,
          title: 'Bitcoin',
          native: btc,
          pending: pending(_kBitcoin),
          since: parts[_kBitcoin],
        ),
      if (lbtc != null)
        _Chain(
          id: _kLiquid,
          title: 'Liquid',
          native: lbtc,
          pending: pending(_kLiquid),
          since: parts[_kLiquid],
        ),
    ];
  }

  /// Everything on Liquid that is not LBTC: issued tokens and third-party
  /// assets, with their reissuance tokens folded in.
  List<AssetGroup> get _tokens => groupAssets(
    widget.data.assets
        .where((a) => a.ticker != 'BTC' && a.ticker != 'LBTC')
        .toList(),
    widget.issuedAssets,
  );

  bool _isHidden(AssetGroup g) => widget.hiddenAssets.contains(g.main.assetId);

  /// Empty chains remain selectable from the balance chart.
  static String? _drawn(String? id, List<_Chain> chains) =>
      chains.any((c) => c.id == id) ? id : null;

  /// The latest transactions, what is still pending first: an engine may
  /// not date a transaction before its block does.
  List<RecentActivityItem> _recent(String? chain) {
    final all =
        [
          for (final t in widget.data.recentActivity)
            if (chain == null || t.chain == chain) t,
        ]..sort((a, b) {
          if (a.isConfirmed != b.isConfirmed) return a.isConfirmed ? 1 : -1;
          return b.timestamp.compareTo(a.timestamp);
        });
    return all.take(_shown).toList();
  }

  @override
  Widget build(BuildContext context) {
    final _Look look = (
      useSats: context.select<AppState, bool>((st) => st.useSats),
      masked: balancesHidden(context),
      loans: context.select<AppState, bool>((st) => st.loansEnabled),
      hasLiquid: context.select<AppState, bool>((st) => st.activeWalletLiquid),
    );
    final phone = AppLayout.isPhone(context);
    final chains = _chains;
    return ListenableBuilder(
      listenable: _live,
      builder: (context, _) => phone
          ? _phone(context, chains, look)
          : _desktop(context, chains, look),
    );
  }

  // ── Desktop: one card ──────────────────────────────────────────────────────

  Widget _desktop(BuildContext context, List<_Chain> chains, _Look look) {
    if (chains.isEmpty) return const SizedBox.shrink();
    final s = AppScheme.of(context);
    final both = chains.length > 1;
    Widget card(Widget child) => PlainCard(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
        child: child,
      ),
    );
    final ledger = _ledger(context, chains, look, both: both);
    // One chain has nothing to be split from: its ledger is the card.
    if (!both) return card(ledger);

    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < _sideBySide) {
          return card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(_pad),
                  child: _split(context, chains, look, legendBeside: true),
                ),
                Divider(height: 1, thickness: 1, color: s.edge),
                ledger,
              ],
            ),
          );
        }
        return card(
          // Intrinsic height: the hairline between the ring and the ledger
          // runs the card's whole height.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: _ringColumn,
                  padding: const EdgeInsets.all(_pad),
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: s.edge)),
                  ),
                  child: _split(context, chains, look, legendBeside: false),
                ),
                Expanded(child: ledger),
              ],
            ),
          ),
        );
      },
    );
  }

  /// "Split", then the ring. What the shares are measured in is the
  /// eyebrow's tooltip, not a paragraph.
  Widget _split(
    BuildContext context,
    List<_Chain> chains,
    _Look look, {
    required bool legendBeside,
  }) {
    final s = AppScheme.of(context);
    final price = PriceService.instance;
    final measure = price.btcPrice > 0
        ? 'Shares by value in ${price.currency}, at the BTC price'
        : 'Shares by value in BTC';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Tooltip(
            message: measure,
            child: Text(
              'Split',
              style: AppTypography.eyebrow.copyWith(color: s.inkFaint),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        _ring(context, chains, look, legendBeside: legendBeside),
      ],
    );
  }

  /// The ring: one slice per chain that holds something, in the chain's own
  /// hue. BTC and LBTC are valued alike (one to one, at the BTC price); a
  /// token has no price from the engine or the feed, so it has no slice and
  /// is counted in the line under the legend.
  Widget _ring(
    BuildContext context,
    List<_Chain> chains,
    _Look look, {
    bool legendBeside = false,
    bool showLegend = true,
    double size = 176,
  }) {
    final s = AppScheme.of(context);
    final price = PriceService.instance;
    final slices = [
      for (final c in chains)
        if (c.native.amount > 0)
          ShareSlice(
            id: c.id,
            label: c.title,
            amount: look.masked
                ? kMaskedAmount
                : PriceService.formatUnit(
                    c.native.amount,
                    sat: look.useSats,
                    coin: c.coin,
                  ),
            color: c.id == _kLiquid ? s.liquid : s.bitcoin,
            value: c.native.amount.toDouble(),
          ),
    ];
    final valued = slices.fold<int>(0, (sum, x) => sum + x.value.round());
    final unpriced = _tokens.where((g) => !_isHidden(g)).length;
    final total = look.masked
        ? kMaskedAmount
        : price.fiatDisplay(valued) ??
              PriceService.formatUnit(valued, sat: look.useSats, coin: 'BTC');
    return ShareDonut(
      slices: slices,
      // "Total" only while the ring leaves nothing out.
      totalLabel: unpriced == 0 ? 'Total' : 'Valued',
      totalValue: total,
      footnote: unpriced == 0
          ? null
          : unpriced == 1
          ? '1 asset without a price'
          : '$unpriced assets without a price',
      legendBeside: legendBeside,
      showLegend: showLegend,
      size: size,
      masked: look.masked,
      selection: _selection,
      retainedIds: {for (final c in chains) c.id},
      liveIds: {
        for (final c in chains)
          if (c.pending > 0) c.id,
      },
      arrivedIds: _arrived,
      arrivalSerial: _arrivalSerial,
      semanticLabel: 'Split between chains',
    );
  }

  /// The ledger: the chains, Liquid's own rows under Liquid, the latest
  /// activity.
  Widget _ledger(
    BuildContext context,
    List<_Chain> chains,
    _Look look, {
    required bool both,
  }) {
    final s = AppScheme.of(context);
    final selected = both ? _drawn(_selection.selected, chains) : null;
    final pinned = both ? _drawn(_selection.pinned, chains) : null;
    bool dim(String chain) => selected != null && selected != chain;

    final tokens = _tokens;
    final hiddenCount = tokens.where(_isHidden).length;
    final visible = widget.showHidden
        ? tokens
        : tokens.where((g) => !_isHidden(g)).toList();

    Widget rule(double indent) =>
        Divider(height: 1, thickness: 1, color: s.edge, indent: indent);
    // A hairline starts where the text of the row above it does.
    const textInset = _pad + _nest;

    final rows = <Widget>[];
    for (final (i, c) in chains.indexed) {
      if (i > 0) rows.add(rule(textInset));
      rows.add(
        _Dim(
          dim: dim(c.id),
          child: _chainRow(context, c, look, gutter: _pad, selectable: both),
        ),
      );
      if (c.id != _kLiquid) continue;
      for (final g in visible) {
        rows
          ..add(rule(textInset + _nest))
          ..add(
            _Dim(
              dim: dim(_kLiquid),
              child: _tokenRow(
                context,
                g,
                masked: look.masked,
                isHidden: _isHidden(g),
                gutter: _pad,
                indent: _nest,
                onTap: () => _openToken(context, g),
              ),
            ),
          );
      }
      if (hiddenCount > 0) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(
              right: AppSpacing.md,
              bottom: AppSpacing.xs,
            ),
            child: Align(
              alignment: Alignment.centerRight,
              child: GhostButton(
                label: widget.showHidden
                    ? 'Hide hidden ($hiddenCount)'
                    : 'Show hidden ($hiddenCount)',
                onPressed: widget.onToggleShowHidden,
              ),
            ),
          ),
        );
      }
      // Templar Protocol — Liquid only, and only where Settings › Advanced
      // keeps Loans in the wallet at all.
      if (look.loans) {
        rows
          ..add(rule(textInset + _nest))
          ..add(
            _Dim(
              dim: dim(_kLiquid),
              child: _DataRow(
                gutter: _pad,
                indent: _nest,
                leading: const ListIconTile(icon: Icons.handshake_outlined),
                title: 'Loans',
                subtitle: _caption(context, 'Templar Protocol'),
                chevron: true,
                onTap: () => context.go(AppRoutes.loans),
              ),
            ),
          );
      }
    }

    final pinnedChain = chains.where((c) => c.id == pinned).firstOrNull;
    final recent = _recent(pinned);
    final Widget latest = recent.isEmpty
        ? Padding(
            padding: const EdgeInsets.fromLTRB(_pad, AppSpacing.xs, _pad, _pad),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                pinnedChain == null
                    ? 'Nothing yet'
                    : 'Nothing yet on ${pinnedChain.title}',
                style: AppTypography.caption.copyWith(color: s.inkFaint),
              ),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: _ruled(context, [
              for (final tx in recent)
                _Dim(
                  dim: dim(tx.chain),
                  child: _ActivityRow(tx: tx, gutter: _pad),
                ),
            ], _pad),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ...rows,
        Divider(height: 1, thickness: 1, color: s.edge),
        _ListHead(
          label: pinnedChain == null
              ? 'Latest'
              : 'Latest on ${pinnedChain.title}',
          action: GhostButton(
            label: 'All activity',
            onPressed: () => context.go(AppRoutes.history),
          ),
        ),
        // A pin swaps the list; the two cross-fade from the top.
        AnimatedSwitcher(
          duration: AppMotion.of(context, AppMotion.quick),
          switchInCurve: AppMotion.settle,
          switchOutCurve: AppMotion.exit,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, ?current],
          ),
          child: KeyedSubtree(key: ValueKey(pinned ?? '_both'), child: latest),
        ),
      ],
    );
  }

  /// One chain: its logo, what is in motion on it, and what it holds — or,
  /// while it holds nothing, the way to change that.
  Widget _chainRow(
    BuildContext context,
    _Chain c,
    _Look look, {
    required double gutter,
    required bool selectable,
    String? title,
    String? tag,
    VoidCallback? onTap,
  }) {
    final canSelect = selectable;
    return _DataRow(
      leading: AssetLogo(ticker: c.coin, size: 24),
      title: title ?? c.title,
      tag: tag,
      gutter: gutter,
      selected: _selection.pinned == c.id,
      onTap: canSelect ? () => _selection.toggle(c.id) : onTap,
      onHover: canSelect
          ? (inside) =>
                inside ? _selection.hover(c.id) : _selection.unhover(c.id)
          : null,
      subtitle: _chainLine(context, c, look),
      trailing: c.empty
          ? GhostButton(
              label: 'Receive',
              icon: Icons.call_received_outlined,
              onPressed: () => context.go(
                c.id == _kLiquid
                    ? '${AppRoutes.receive}?chain=liquid'
                    : AppRoutes.receive,
              ),
            )
          : _SatsAmount(
              sats: c.native.amount,
              coin: c.coin,
              useSats: look.useSats,
              masked: look.masked,
            ),
    );
  }

  /// The line under a chain's name: what is on its way first, then its
  /// coins, then what changed since the last visit.
  Widget _chainLine(BuildContext context, _Chain c, _Look look) {
    final s = AppScheme.of(context);
    final quiet = AppTypography.caption.copyWith(color: s.inkSecondary);
    final faint = AppTypography.caption.copyWith(color: s.inkFaint);
    if (c.empty) {
      return Text(
        'Nothing on ${c.title} yet',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: quiet,
      );
    }
    final since = look.masked ? null : c.since;
    final parts = <List<InlineSpan>>[
      if (c.pending > 0)
        [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.only(right: AppSpacing.xs),
              decoration: BoxDecoration(
                color: s.pending,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          TextSpan(text: '${c.pending} pending', style: quiet),
        ],
      [TextSpan(text: _coins(c.native.utxoCount), style: quiet)],
      // 'synced' is the quiet case; anything else is worth a word, and
      // 'unavailable' is worth a red one.
      if (!c.synced)
        [
          TextSpan(
            text: c.native.status,
            style: c.native.status == 'unavailable'
                ? quiet.copyWith(color: s.danger)
                : quiet,
          ),
        ],
      if (since != null)
        [
          TextSpan(
            text:
                '${since > 0 ? '+' : '−'}'
                '${PriceService.formatUnit(since.abs(), sat: look.useSats, coin: c.coin)}',
            style: AppTypography.numericSmall.copyWith(
              color: since > 0 ? s.success : s.inkSecondary,
            ),
          ),
          TextSpan(text: ' since your last visit', style: faint),
        ],
    ];
    return Text.rich(
      TextSpan(
        children: [
          for (final (i, part) in parts.indexed) ...[
            if (i > 0) TextSpan(text: ' · ', style: faint),
            ...part,
          ],
        ],
      ),
      // Beside an amount a phone has no room for the whole line; what
      // changed is not cut to an ellipsis.
      maxLines: AppLayout.isPhone(context) ? 2 : 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  // ── Phone: the ring, then the two lists ────────────────────────────────────

  Widget _phone(BuildContext context, List<_Chain> chains, _Look look) {
    final s = AppScheme.of(context);
    final both = chains.length > 1;
    final selected = both ? _drawn(_selection.selected, chains) : null;
    final pinned = both ? _drawn(_selection.pinned, chains) : null;
    bool dim(String chain) => selected != null && selected != chain;

    final assets = <Widget>[
      for (final c in chains)
        _Dim(
          dim: dim(c.id),
          child: _chainRow(
            context,
            c,
            look,
            gutter: kListPad,
            selectable: both,
            title: c.id == _kLiquid ? 'Liquid Bitcoin' : 'Bitcoin',
            tag: c.coin,
            onTap: c.id == _kLiquid ? () => context.go(AppRoutes.liquid) : null,
          ),
        ),
      for (final g in _tokens)
        if (!_isHidden(g))
          _Dim(
            dim: dim(_kLiquid),
            child: _tokenRow(
              context,
              g,
              masked: look.masked,
              isHidden: false,
              onTap: () => _openToken(context, g),
            ),
          ),
    ];
    final recent = _recent(pinned);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (both) ...[
          PlainCard(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Split',
                  style: AppTypography.eyebrow.copyWith(color: s.inkFaint),
                ),
                const SizedBox(height: AppSpacing.md),
                Center(
                  child: _ring(
                    context,
                    chains,
                    look,
                    showLegend: false,
                    size: 168,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
        if (assets.isNotEmpty) ...[
          ListSectionLabel(
            label: 'Assets',
            actionLabel: look.hasLiquid ? 'Liquid' : null,
            onAction: look.hasLiquid
                ? () => context.go(AppRoutes.liquid)
                : null,
          ),
          ListCard(children: assets),
          const SizedBox(height: AppSpacing.xl),
        ],
        ListSectionLabel(
          label: 'Recent activity',
          actionLabel: recent.isEmpty ? null : 'All',
          onAction: recent.isEmpty ? null : () => context.go(AppRoutes.history),
        ),
        ListCard(
          children: recent.isEmpty
              ? const [
                  ListRow(
                    icon: Icons.inbox_outlined,
                    title: 'Nothing yet',
                    subtitle: 'Received and sent transactions land here',
                  ),
                ]
              : [
                  for (final tx in recent)
                    _Dim(
                      dim: dim(tx.chain),
                      child: _ActivityRow(tx: tx),
                    ),
                ],
        ),
      ],
    );
  }
}

/// A row that drains while another chain is the one looked at.
class _Dim extends StatelessWidget {
  const _Dim({required this.dim, required this.child});

  final bool dim;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    duration: AppMotion.of(context, AppMotion.quick),
    curve: AppMotion.settle,
    opacity: dim ? 0.55 : 1,
    child: child,
  );
}

/// A chain's balance over its fiat value. A balance that changes counts to
/// its new figure (design.md, "Motion": a changed figure tweens) — funds
/// that land while the page is open are seen to land.
class _SatsAmount extends StatelessWidget {
  const _SatsAmount({
    required this.sats,
    required this.coin,
    required this.useSats,
    required this.masked,
  });

  final int sats;
  final String coin;
  final bool useSats;
  final bool masked;

  @override
  Widget build(BuildContext context) {
    if (masked) return const ListAmount(value: kMaskedAmount);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: sats.toDouble()),
      duration: AppMotion.of(context, AppMotion.grand),
      curve: AppMotion.settle,
      builder: (context, v, _) {
        final n = v.round();
        return ListAmount(
          value: PriceService.formatUnit(n, sat: useSats, coin: coin),
          unit: PriceService.instance.fiatDisplay(n),
        );
      },
    );
  }
}

/// The quiet name of a list inside a card, with its one way in on the right.
class _ListHead extends StatelessWidget {
  const _ListHead({required this.label, this.action});

  final String label;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.cardPadding,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: SizedBox(
        height: AppSpacing.controlHeight,
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: AppTypography.eyebrow.copyWith(color: s.inkFaint),
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// The network the dashboard states: `TESTNET4`, or `REGTEST` when Bitcoin
/// runs on a joined test server's regtest (Liquid is then on its regtest too).
String networkBadgeLabel(BuildContext context) {
  final st = maybeAppState(context);
  final regtest =
      (st?.isBitcoinRegtest ?? false) || (st?.isLiquidRegtest ?? false);
  return regtest ? 'REGTEST' : 'TESTNET4';
}
