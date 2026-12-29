import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/app_state.dart';
import '../../app/routes.dart';
import '../../bridge/bridge_provider.dart';
import '../../bridge/wallet_bridge.dart';
import '../../services/address_label_store.dart';
import '../../services/pending_consolidation_store.dart';
import '../../services/utxo_label_store.dart';
import '../../shared/widgets/address_tag.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/chain_switch.dart';
import '../../shared/widgets/code_box.dart';
import '../../shared/widgets/plain_card.dart';
import '../../shared/widgets/privacy.dart';
import '../../shared/widgets/psbt_sign_flow.dart';
import '../../shared/widgets/utxo_details.dart';
import '../../shared/widgets/utxo_views.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../psbt/models/psbt_inspection.dart';
import '../receive/address_dialogs.dart' show showAddressLabelPrompt;
import '../send/send_screen.dart' show SendCoins;
import 'coin_keys.dart';
import 'consolidation_flow.dart';
import 'models/pending_consolidation.dart';
import 'models/utxo.dart';
import 'selection_counter.dart';
import 'utxo_wall.dart';

part 'coin_stacks.dart';
part 'stack_art.dart';

/// How the UTXO set is rendered.
enum UtxoViewMode { notes, list }

class UtxoScreen extends StatefulWidget {
  const UtxoScreen({super.key, this.bridge});

  /// Test seam; the app uses the global [walletBridge].
  final WalletBridge? bridge;

  @override
  State<UtxoScreen> createState() => _UtxoScreenState();
}

class _UtxoScreenState extends State<UtxoScreen> with WidgetsBindingObserver {
  late final WalletBridge _bridge = widget.bridge ?? walletBridge;
  List<Utxo> _utxos = [];
  bool _loading = true;
  String? _error;
  String _chain = 'BTC';

  UtxoViewMode _viewMode = UtxoViewMode.list;
  String _sortBy = 'amount'; // 'amount' | 'label' | 'address'
  bool _sortAsc = false;

  // ── Consolidation (inline, no separate screen) ──────────────────────────
  bool _consolidateMode = false;
  bool _sending = false;
  String? _consolidateError;
  String _feePreset = 'normal'; // 'slow' | 'normal' | 'fast' | 'custom'
  final _customFeeCtrl = TextEditingController();

  /// Consolidations broadcast but not yet confirmed. Their inputs are hidden
  /// and replaced by the corresponding non-spendable output.
  List<PendingConsolidation> _pending = [];

  /// The app state this screen follows: a finished sync bumps its
  /// `syncVersion`, and the coins are read again. Without it a payment sent
  /// a moment ago — its change, the coin it is paying in — stayed off the
  /// screen until the user left and came back.
  AppState? _appState;
  int _lastSyncVersion = 0;

  @override
  void initState() {
    super.initState();
    // A wallet without a Bitcoin side has nothing to show on the default
    // chain; open on the one it has.
    final st = context.read<AppState>();
    if (!st.activeWalletBitcoin && st.activeWalletLiquid) _chain = 'Liquid';
    _appState = st;
    _lastSyncVersion = st.syncVersion;
    st.addListener(_onAppStateChanged);
    // A phone is backgrounded for hours; the pending-consolidation poll must
    // not keep hitting Electrum from a pocket. Desktop windows stay as they
    // were.
    if (AppLayout.isMobilePlatform) WidgetsBinding.instance.addObserver(this);
    _loadViewPref();
    // The address column and the list share Receive’s labels.
    AddressLabelStore.instance.load();
    _load();
  }

  @override
  void dispose() {
    if (AppLayout.isMobilePlatform) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _appState?.removeListener(_onAppStateChanged);
    _pendingPoll?.cancel();
    _customFeeCtrl.dispose();
    _keysNode.dispose();
    for (final node in _coinNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  /// A sync finished (the footer's, or the one a broadcast starts): what
  /// the engine knows about the coins may have changed.
  void _onAppStateChanged() {
    final version = _appState?.syncVersion ?? 0;
    if (version == _lastSyncVersion || !mounted) return;
    _lastSyncVersion = version;
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _pendingPoll?.cancel();
        _pendingPoll = null;
      case AppLifecycleState.resumed:
        // One immediate check — a block may well have landed meanwhile —
        // then the periodic poll resumes if anything is still in flight.
        if (_pending.isNotEmpty && mounted) _load();
      case AppLifecycleState.inactive:
        break;
    }
  }

  /// Re-checks the node while a consolidation is in flight. Without this the
  /// pending state would persist until the user navigated away and back, even
  /// after the transaction confirmed.
  Timer? _pendingPoll;

  void _syncPendingPoll() {
    if (_pending.isEmpty) {
      _pendingPoll?.cancel();
      _pendingPoll = null;
      return;
    }
    // A block is ~10 minutes; a minute is responsive without hammering
    // Electrum, and each tick is the same call the screen already makes.
    _pendingPoll ??= Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) _load();
    });
  }

  Future<void> _loadViewPref() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(utxoViewModePref);
    final mode = UtxoViewMode.values.where((m) => m.name == saved).firstOrNull;
    if (mode != null && mounted) setState(() => _viewMode = mode);
  }

  Future<void> _setViewMode(UtxoViewMode mode) async {
    setState(() => _viewMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(utxoViewModePref, mode.name);
  }

  int _loadVersion = 0;
  Future<void> _load() async {
    final version = ++_loadVersion;
    final walletId = context.read<AppState>().activeWalletId ?? 'wallet-1';
    final List<Utxo> utxos;
    try {
      utxos = await _bridge.listUtxos(walletId, _chain);
    } catch (e) {
      // Drop coins from the previous chain — an error card floating over
      // another chain's UTXOs would misattribute them.
      if (mounted && version == _loadVersion) {
        setState(() {
          _utxos = [];
          _loading = false;
          _error = e.toString();
        });
      }
      return;
    }
    // Merge persisted labels, and keep what the user had picked: a reload
    // behind a sync must not drop a selection made a second before it.
    final labels = await UtxoLabelStore.instance.getAllLabels();
    if (!mounted || version != _loadVersion) return;
    final pending = await _reconcilePending(walletId, utxos);
    if (!mounted || version != _loadVersion) return;
    final picked = {
      for (final u in _utxos)
        if (u.isSelected) u.outpoint,
    };
    final withLabels = utxos.map((u) {
      final saved = labels[u.outpoint];
      final labelled = saved != null ? u.copyWith(label: saved) : u;
      return picked.contains(u.outpoint) && !u.isPending
          ? labelled.copyWith(isSelected: true)
          : labelled;
    }).toList();

    if (mounted && version == _loadVersion) {
      setState(() {
        _utxos = withPendingOutputs(withLabels, pending);
        _pending = pending;
        _loading = false;
        _error = null;
      });
      _dropGoneNodes();
      _syncPendingPoll();
    }
  }

  /// Keep the pending flag until confirmation, even when sync has already
  /// reported the new output in the mempool.
  Future<List<PendingConsolidation>> _reconcilePending(
    String walletId,
    List<Utxo> utxos,
  ) async {
    final store = PendingConsolidationStore.instance;
    final live = await store.listFor(walletId: walletId, chain: _chain);
    final stillPending = <PendingConsolidation>[];
    for (final p in live) {
      final settled = utxos.any(
        (u) => p.isSettledBy(u.outpoint) && u.state != UtxoState.unconfirmed,
      );
      if (settled) {
        await store.settle(p);
      } else {
        stillPending.add(p);
      }
    }
    return stillPending;
  }

  void _toggle(int i, {bool byKey = false}) {
    // A click puts the keyboard's cursor on the coin, without the focus
    // ring a key would bring: the arrows go on from here.
    if (!byKey && !AppLayout.isPhone(context)) {
      _cursor = _utxos[i].outpoint;
      _keysNode.requestFocus();
    }
    // A coin still in the mempool cannot be tagged or merged; the row and
    // the note already refuse the tap, this is the belt to their braces.
    if (_utxos[i].isPending ||
        (_consolidateMode && _utxos[i].reserved && !_utxos[i].isSelected)) {
      return;
    }
    // Merging spends, and a frozen coin is never spent: say so rather than
    // let the selection count up coins the transaction will leave behind.
    if (_consolidateMode && _utxos[i].isFrozen && !_utxos[i].isSelected) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Frozen coins are not consolidated — unfreeze it first',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }
    setState(() {
      final picked = !_utxos[i].isSelected;
      _utxos[i] = _utxos[i].copyWith(isSelected: picked);
      _pickOrder.remove(_utxos[i].outpoint);
      if (picked) _pickOrder.add(_utxos[i].outpoint);
    });
  }

  /// The outpoints in the order the user picked them: the counter lays the
  /// picked coins out in it, the newest last.
  final List<String> _pickOrder = [];

  /// The selection in the order it was picked; coins picked before a reload
  /// that lost the order follow in the engine's order.
  List<Utxo> get _selectedInPickOrder {
    final rank = {for (var i = 0; i < _pickOrder.length; i++) _pickOrder[i]: i};
    final picked = _selected;
    final order = {for (var i = 0; i < picked.length; i++) picked[i]: i};
    return picked..sort((a, b) {
      final ra = rank[a.outpoint] ?? _pickOrder.length + order[a]!;
      final rb = rank[b.outpoint] ?? _pickOrder.length + order[b]!;
      return ra.compareTo(rb);
    });
  }

  bool _freezing = false;

  /// Freezes [coins], or unfreezes them when [frozen] is false. The engine
  /// keeps the list; the screen reloads from it so what it shows is what
  /// the engine will enforce.
  Future<void> _setFrozen(List<Utxo> coins, {required bool frozen}) async {
    if (coins.isEmpty || _freezing) return;
    final walletId = context.read<AppState>().activeWalletId ?? 'wallet-1';
    setState(() => _freezing = true);
    try {
      await _bridge.setUtxosFrozen(
        walletId: walletId,
        chain: _chain,
        outpoints: [for (final u in coins) u.outpoint],
        frozen: frozen,
      );
      if (!mounted) return;
      final n = coins.length;
      final what = n == 1 ? '1 coin' : '$n coins';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              frozen
                  ? 'Froze $what — the wallet will not spend ${n == 1 ? 'it' : 'them'}'
                  : 'Unfroze $what',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      _clearSelection();
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not ${frozen ? 'freeze' : 'unfreeze'}: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _freezing = false);
    }
  }

  /// One coin, from its details sheet.
  VoidCallback _toggleFrozenOf(Utxo u) =>
      () => _setFrozen([u], frozen: !u.isFrozen);

  /// The selection's freeze action: Unfreeze when every selected coin is
  /// frozen, Freeze otherwise (freezing one that already is changes
  /// nothing).
  bool get _selectionAllFrozen =>
      _selected.isNotEmpty && _selected.every((u) => u.isFrozen);

  void _clearSelection() {
    setState(() {
      _utxos = _utxos.map((u) => u.copyWith(isSelected: false)).toList();
      _pickOrder.clear();
    });
  }

  /// Labels every selected coin at once, from the selection bar.
  Future<void> _labelSelected() async {
    final selected = _selected;
    if (selected.isEmpty) return;
    final one = selected.length == 1 ? selected.first : null;
    final label = await showUtxoLabelPrompt(
      context,
      current: one?.label,
      count: selected.length,
      outpoint: one?.outpoint,
    );
    if (label == null || !mounted) return;
    await _applyLabel({for (final u in selected) u.outpoint}, label);
  }

  /// Labels one coin, from its note or its row.
  Future<void> _editLabel(Utxo coin) async {
    final label = await showUtxoLabelPrompt(
      context,
      current: coin.label,
      outpoint: coin.outpoint,
    );
    if (label == null || !mounted) return;
    await _applyLabel({coin.outpoint}, label);
  }

  /// Shows [label] on [outpoints] at once, then keeps it in the label
  /// store; an empty label clears it. Display metadata only: the engine
  /// never sees it.
  Future<void> _applyLabel(Set<String> outpoints, String label) async {
    final text = label.trim();
    setState(() {
      _utxos = [
        for (final u in _utxos)
          if (!outpoints.contains(u.outpoint))
            u
          else if (text.isEmpty)
            u.copyWith(clearLabel: true)
          else
            u.copyWith(label: text),
      ];
    });
    try {
      for (final outpoint in outpoints) {
        await UtxoLabelStore.instance.setLabel(outpoint, text);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Could not save the label: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  /// Enters inline consolidation mode. Selection happens directly in the
  /// active view (banknotes or list) — no separate screen.
  void _enterConsolidate() {
    setState(() {
      _consolidateMode = true;
      _consolidateError = null;
    });
  }

  void _exitConsolidate() {
    setState(() {
      _consolidateMode = false;
      _sending = false;
      _consolidateError = null;
    });
  }

  /// Only spendable coins can be consolidated.
  List<Utxo> get _spendableSelected => spendableOf(_selected);

  /// Fee presets per chain. Liquid fees are near-flat and tiny; BTC varies.
  List<(String, String, String, double)> get _feePresets => _chain == 'Liquid'
      ? const [
          ('slow', 'Slow', 'min relay', 0.1),
          ('normal', 'Normal', 'standard', 0.5),
          ('fast', 'Fast', 'priority', 1.0),
        ]
      : const [
          ('slow', 'Slow', '~60 min', 1.0),
          ('normal', 'Normal', '~30 min', 3.0),
          ('fast', 'Fast', '~10 min', 8.0),
        ];

  double get _feeRate {
    if (_feePreset == 'custom') {
      return double.tryParse(_customFeeCtrl.text.trim()) ?? 0;
    }
    return _feePresets.firstWhere((p) => p.$1 == _feePreset).$4;
  }

  /// Rough vsize for n P2WPKH/P2WSH inputs → 1 output.
  int get _estFeeSats {
    final n = _spendableSelected.length;
    if (n == 0) return 0;
    final vsize = 11 + 68 * n + 31;
    return (_feeRate * vsize).round();
  }

  Future<void> _runConsolidate() async {
    final walletId = context.read<AppState>().activeWalletId ?? 'wallet-1';
    final merged = _spendableSelected;
    if (_chain != 'BTC' || merged.length < 2 || _sending) return;
    final outpoints = merged.map((u) => u.outpoint).toList();
    setState(() {
      _sending = true;
      _consolidateError = null;
    });
    try {
      // Two passes, never one: build the PSBT, show what it does with its QR,
      // sign it behind the app password, review the signed transaction, and
      // only then broadcast. A consolidation moves every selected coin at
      // once — it is the last thing that should happen on a single click.
      final unsigned = await _bridge.buildConsolidationPsbt(
        walletId: walletId,
        outpoints: outpoints,
        chain: _chain,
        feeRate: _feeRate,
      );
      if (!mounted) return;
      setState(() => _sending = false);
      PsbtOutput? output;
      final txid = await showPsbtSignFlow(
        context,
        walletId: walletId,
        unsignedPsbt: unsigned,
        bridge: _bridge,
        // Many coins into one, drawn from the engine's reading of what it
        // built: the coins, the new coin and the fee, to scale.
        flowOf: ConsolidationFlow.of,
        onInspected: (inspection) {
          final one = inspection.outputs.singleOrNull;
          if (one != null && one.isMine != false && one.address.isNotEmpty) {
            output = one;
          }
        },
        title: 'Consolidate coins',
        summary:
            'Merging ${merged.length} coins into a single new coin of '
            'this wallet, minus the fee.',
      );
      // Cancelled at the review or the signature: nothing was broadcast, and
      // the selection stays exactly as the user left it.
      if (txid == null) return;

      // Persist the reviewed destination and net value before the next sync.
      final total =
          output?.amountSats ?? merged.fold<int>(0, (sum, u) => sum + u.amount);
      final pending = PendingConsolidation(
        txid: txid,
        walletId: walletId,
        chain: 'BTC',
        address: output?.address,
        inputs: outpoints,
        amount: total,
        displayAmount: output?.displayAmount ?? _formatSats(total),
        ticker: merged.isNotEmpty ? merged.first.ticker : null,
        startedAt: DateTime.now(),
      );
      await PendingConsolidationStore.instance.add(pending);
      if (!mounted ||
          _chain != 'BTC' ||
          (context.read<AppState>().activeWalletId ?? 'wallet-1') != walletId) {
        return;
      }
      ++_loadVersion;

      setState(() {
        _pending = [..._pending, pending];
        _utxos = withPendingOutputs(_utxos, _pending);
        _pickOrder.removeWhere(outpoints.contains);
        if (pending.address != null) {
          _active = pending.address;
          if (_filter != null) _filter = pending.address;
        }
        _sending = false;
        _consolidateMode = false;
        _consolidateError = null;
      });
      _syncPendingPoll();

      // A blocking dialog here would hide the very thing it is announcing.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Consolidating ${merged.length} coins — '
            '${txid.substring(0, 12)}…',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      _load();
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _consolidateError = e.toString();
        });
      }
    }
  }

  static String _formatSats(int sats) {
    if (sats >= 100000000) return '${(sats / 1e8).toStringAsFixed(8)} BTC';
    return '$sats sats';
  }

  List<Utxo> get _selected => _utxos.where((u) => u.isSelected).toList();

  /// Share/tier math is shared with [UtxoPicker] (utxo_views.dart).
  Map<String, int> get _assetTotals => utxoAssetTotals(_utxos);

  double _shareOf(Utxo u) => utxoShareOf(u, _assetTotals);

  /// How many coins are still on their way in.
  int get _pendingCount => _utxos.where((u) => u.isPending).length;

  /// How many coins the user froze.
  int get _frozenCount => _utxos.where((u) => u.isFrozen).length;

  /// What the address column sorts on: an address the user named leads, by
  /// its name; the rest follow by the address itself, and coins with no
  /// address come last. Coins on one address always end up together.
  static String _addressSortKey(Utxo u) {
    final a = u.address;
    if (a == null || a.isEmpty) return '\u{10FFFF}';
    final name = AddressLabelStore.instance.labelFor(a);
    return name == null ? '\u{FFFF}$a' : '${name.toLowerCase()}\u0000$a';
  }

  /// Keep pending outputs below the available coins in either sort order.
  List<int> get _sortedIndices {
    final idx = List<int>.generate(_utxos.length, (i) => i);
    int cmp(Utxo a, Utxo b) => switch (_sortBy) {
      'label' => (a.label ?? '').compareTo(b.label ?? ''),
      'address' => _addressSortKey(a).compareTo(_addressSortKey(b)),
      _ => a.amount.compareTo(b.amount),
    };
    idx.sort((a, b) {
      final ua = _utxos[a];
      final ub = _utxos[b];
      if (ua.isPending != ub.isPending) return ua.isPending ? 1 : -1;
      final c = cmp(ua, ub);
      // Equal on the sorted column (two coins on one address, two with no
      // label): the larger first, so the order never depends on the sort's
      // whim.
      if (c == 0) return ub.amount.compareTo(ua.amount);
      return _sortAsc ? c : -c;
    });
    return idx;
  }

  // ── Keys (desktop) ─────────────────────────────────────────────────────────

  /// The screen's own focus: it takes the keys when no coin has the cursor.
  final FocusNode _keysNode = FocusNode(debugLabel: 'coin keys');

  /// Each coin's focus, by outpoint: the cursor is the focus.
  final Map<String, FocusNode> _coinNodes = {};

  /// Where the arrows go on from when no coin has the focus: the coin
  /// clicked last, or the one the cursor left.
  String? _cursor;

  FocusNode _nodeOf(Utxo u) => _coinNodes.putIfAbsent(
    u.outpoint,
    () => FocusNode(debugLabel: 'coin ${u.shortOutpoint}'),
  );

  /// Lets the focus of coins that are gone go, once the frame that dropped
  /// them is built.
  void _dropGoneNodes() {
    final here = {for (final u in _utxos) u.outpoint};
    final gone = [
      for (final e in _coinNodes.entries)
        if (!here.contains(e.key)) e,
    ];
    if (gone.isEmpty) return;
    for (final e in gone) {
      _coinNodes.remove(e.key);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final e in gone) {
        e.value.dispose();
      }
    });
  }

  /// The coins the cursor walks, in the order they stand on screen, each
  /// with the line it stands on: its address's card on the wall, its row
  /// in the list. A coin on its way cannot be picked, so it is skipped.
  List<(int, int)> get _keyOrder {
    if (_viewMode == UtxoViewMode.notes) {
      final groups = groupCoinsByAddress(_utxos);
      return [
        for (var g = 0; g < groups.length; g++)
          for (final i in groups[g].indices)
            if (!_utxos[i].isPending) (i, g),
      ];
    }
    final rows = _visible(_current(_groups));
    return [
      for (var n = 0; n < rows.length; n++)
        if (!_utxos[rows[n]].isPending) (rows[n], n),
    ];
  }

  /// The keys of the coin screen: the arrows move the cursor, Space picks,
  /// F freezes or unfreezes, Enter opens the details, Esc lets go. Only
  /// while the focus is the screen's or a coin's — never a field's or a
  /// button's, whose keys are their own.
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_loading || _error != null) return KeyEventResult.ignored;
    final primary = FocusManager.instance.primaryFocus;
    String? onCoin;
    for (final e in _coinNodes.entries) {
      if (identical(e.value, primary)) onCoin = e.key;
    }
    if (onCoin == null && !identical(primary, _keysNode)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final repeat = event is KeyRepeatEvent;
    final order = _keyOrder;
    final at = onCoin ?? _cursor;
    final pos = order.indexWhere((o) => _utxos[o.$1].outpoint == at);
    final wall = _viewMode == UtxoViewMode.notes;
    // Enter Notes at the address the user chose, including after filtering.
    final initial = wall && pos < 0
        ? order.indexWhere((o) => (_utxos[o.$1].address ?? '') == _active)
        : 0;

    if (key == LogicalKeyboardKey.arrowRight ||
        (!wall && key == LogicalKeyboardKey.arrowDown)) {
      return _moveCursor(order, pos < 0 ? initial : pos + 1);
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        (!wall && key == LogicalKeyboardKey.arrowUp)) {
      return _moveCursor(order, pos < 0 ? initial : pos - 1);
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      // The first coin of the next address.
      if (pos < 0) return _moveCursor(order, initial);
      final next = order.indexWhere((o) => o.$2 > order[pos].$2, pos);
      return _moveCursor(order, next < 0 ? pos : next);
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      // The first coin of this address, then of the one above it.
      if (pos < 0) return _moveCursor(order, initial);
      final line = order[pos].$2;
      final start = order.indexWhere((o) => o.$2 == line);
      final target = start < pos
          ? start
          : order.indexWhere(
              (o) => o.$2 == (pos > 0 ? order[pos - 1].$2 : line),
            );
      return _moveCursor(order, target < 0 ? pos : target);
    }
    if (repeat) return KeyEventResult.ignored;

    final coin = onCoin == null
        ? null
        : _utxos.indexWhere((u) => u.outpoint == onCoin);
    if (key == LogicalKeyboardKey.space) {
      if (coin == null || coin < 0) return KeyEventResult.ignored;
      _toggle(coin, byKey: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (coin == null || coin < 0) return KeyEventResult.ignored;
      _openDetails(_utxos[coin]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      // The coin under the cursor; with none, the selection, as the bar's
      // own Freeze does.
      if (coin != null && coin >= 0) {
        final u = _utxos[coin];
        _setFrozen([u], frozen: !u.isFrozen);
      } else if (_selected.isNotEmpty) {
        _setFrozen(_selected, frozen: !_selectionAllFrozen);
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_consolidateMode) {
        if (!_sending) _exitConsolidate();
        return KeyEventResult.handled;
      }
      if (_selected.isEmpty) return KeyEventResult.ignored;
      _clearSelection();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Puts the cursor — the focus — on the coin at [pos] of [order] and
  /// brings it into view.
  KeyEventResult _moveCursor(List<(int, int)> order, int pos) {
    if (order.isEmpty) return KeyEventResult.ignored;
    final u = _utxos[order[pos.clamp(0, order.length - 1)].$1];
    _cursor = u.outpoint;
    if (_notes && (_current(_groups)?.address != u.address)) {
      setState(() {
        _active = u.address ?? '';
        if (_filter != null) _filter = _active;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _cursor == u.outpoint) {
          _coinNodes[u.outpoint]?.requestFocus();
        }
      });
      return KeyEventResult.handled;
    }
    final node = _nodeOf(u)..requestFocus();
    final target = node.context;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.settle,
        alignment: 0.5,
        alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      );
    }
    return KeyEventResult.handled;
  }

  /// The coin's details, as its "i" opens them.
  void _openDetails(Utxo u) {
    final share = _shareOf(u);
    showUtxoDetails(
      context,
      utxo: u,
      share: share,
      tier: utxoTier(u, share),
      onToggleFrozen: _toggleFrozenOf(u),
      onEditLabel: () => _editLabel(u),
      onEditAddress: u.address == null
          ? null
          : () => _editAddressLabel(u.address!),
    );
  }

  /// Edit the shared address label independently of the coin label.
  void _editAddressLabel(String address) =>
      showAddressLabelPrompt(context, address: address);

  void _setSort(String by) {
    setState(() {
      if (_sortBy == by) {
        _sortAsc = !_sortAsc;
      } else {
        _sortBy = by;
        _sortAsc = false;
      }
    });
  }

  // ── View modes ─────────────────────────────────────────────────────────────

  // null means all addresses, '' is the engine's unknown-address group.
  String? _filter;
  String? _active;
  bool get _notes => _viewMode == UtxoViewMode.notes;
  List<AddressGroup> get _groups => groupCoinsByAddress(_utxos);
  AddressGroup? _current(List<AddressGroup> groups) {
    final key = _notes ? _active : _filter;
    return groups.where((g) => (g.address ?? '') == key).firstOrNull ??
        (_notes ? groups.firstOrNull : null);
  }

  void _pick(String? address) {
    setState(() {
      _cursor = null;
      if (address != null) _active = address;
      if (!_notes || _filter != null) _filter = address;
    });
    if (!AppLayout.isPhone(context)) _keysNode.requestFocus();
  }

  void _step(int delta) {
    final groups = _groups;
    if (groups.length < 2) return;
    final n = groups.indexOf(_current(groups)!);
    _pick(groups[(n + delta) % groups.length].address ?? '');
  }

  List<int> _visible(AddressGroup? current) {
    if (_notes) return current?.indices ?? [];
    final rows = _sortedIndices;
    if (current == null) return rows;
    final indices = current.indices.toSet();
    return rows.where(indices.contains).toList();
  }

  bool _eligible(Utxo u) =>
      !u.isPending && (!_consolidateMode || (!u.isFrozen && !u.reserved));

  bool _btc = false;
  String? _sum(List<Utxo> coins) {
    final total = coinSumText(coins);
    if (total == null) return null;
    final estimate = coins.any(
      (c) => c.isPending && c.displayAmount.startsWith('~'),
    );
    final text = _btc
        ? total
        : _sats(coins.fold<int>(0, (n, u) => n + u.amount));
    return estimate ? '~$text' : text;
  }

  Map<String?, _AddressStyle> _styles(List<AddressGroup> groups) {
    final s = AppScheme.of(context);
    return {
      for (final (i, g) in groups.indexed)
        g.address: _AddressStyle(
          _nameOf(g.address, i),
          _Swatch.resolve(s, g.address),
        ),
    };
  }

  Widget _selectGroup(
    List<int> visible, {
    String? title = 'Select all',
    bool global = false,
  }) {
    final s = AppScheme.of(context);
    final indices = visible.where((i) => _eligible(_utxos[i])).toList();
    final count = indices.where((i) => _utxos[i].isSelected).length;
    final full = count == indices.length;
    return Tooltip(
      message: global ? 'Select all coins' : 'Select visible coins',
      child: InkWell(
        onTap: indices.isEmpty
            ? null
            : () => setState(() {
                for (final i in indices) {
                  final u = _utxos[i];
                  if (u.isSelected != full) continue;
                  _utxos[i] = u.copyWith(isSelected: !full);
                  if (full) {
                    _pickOrder.remove(u.outpoint);
                  } else {
                    _pickOrder.add(u.outpoint);
                  }
                }
              }),
        child: SizedBox(
          height: AppLayout.isPhone(context) ? 44 : 34,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Check(
                count == 0
                    ? false
                    : full
                    ? true
                    : null,
              ),
              if (title != null) ...[
                const SizedBox(width: 8),
                Text(title, style: _type(14, _sub(s))),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _reviewSelection() async {
    final app = context.read<AppState>();
    final id = app.activeWalletId;
    final chain = _chain;
    final chosen = _selectedInPickOrder;
    final expected = {
      for (final u in chosen) u.outpoint: (u.state, u.reserved),
    };
    final type = (app.activeWalletType ?? '').toLowerCase();
    final canSend =
        id != null &&
        !app.isActiveWalletWatchOnly &&
        !(app.isActiveWalletHardware && app.hwWatchOnly) &&
        !(chain == 'Liquid' &&
            (type.contains('air-gap') || type.contains('airgap')));
    final action = await showAppDialog<_SelectionAction>(
      context,
      builder: (_) => _SelectionReview(
        btc: _btc,
        coins: chosen,
        styles: _styles(_groups),
        liquid: chain == 'Liquid',
        canSend: canSend,
        remove: (outpoint) {
          if (!mounted || _chain != chain || app.activeWalletId != id) return;
          expected.remove(outpoint);
          final i = _utxos.indexWhere((u) => u.outpoint == outpoint);
          if (i >= 0 && _utxos[i].isSelected) _toggle(i, byKey: true);
        },
      ),
    );
    if (!mounted || action == null) return;
    if (app.activeWalletId != id ||
        _chain != chain ||
        _loading ||
        _freezing ||
        !mapEquals(expected, {
          for (final u in _selected) u.outpoint: (u.state, u.reserved),
        })) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Coins changed. Check your selection again.'),
        ),
      );
      return;
    }
    switch (action) {
      case _SelectionAction.send:
        if (!canSend || _spendableSelected.isEmpty) return;
        context.go(
          AppRoutes.send,
          extra: SendCoins(
            walletId: id,
            liquid: chain == 'Liquid',
            outpoints: _spendableSelected.map((u) => u.outpoint),
          ),
        );
      case _SelectionAction.consolidate:
        if (_canConsolidate) _enterConsolidate();
      case _SelectionAction.label:
        await _labelSelected();
      case _SelectionAction.freeze:
        await _setFrozen(_selected, frozen: !_selectionAllFrozen);
    }
  }

  Widget _modes({bool expand = false}) {
    final s = AppScheme.of(context);
    Widget option(UtxoViewMode mode, String icon, String text) {
      final selected = _viewMode == mode;
      final button = Material(
        color: selected
            ? s.isDark
                  ? Color(expand ? 0xff34353d : 0xff2b2d35)
                  : s.panel
            : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: () => _setViewMode(mode),
          child: Container(
            height: expand ? 40 : 36,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: expand ? 4 : 15),
            child: Semantics(
              selected: selected,
              child: _fit(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _glyph(
                      icon,
                      18,
                      selected ? const Color(0xffff777b) : _sub(s),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      text,
                      style: _type(
                        14,
                        selected ? _ink(s) : _sub(s),
                        weight: 500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return expand ? Expanded(child: button) : button;
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: s.isDark
            ? Color(expand ? 0xff191a1f : 0xff0b0c0f)
            : s.panelInset,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: s.isDark ? const Color(0xff2c2f37) : s.edge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          option(UtxoViewMode.list, 'list', 'List'),
          option(UtxoViewMode.notes, 'pile', 'Notes'),
        ],
      ),
    );
  }

  Widget _addressChoices(
    BuildContext ctx,
    List<AddressGroup> groups, {
    bool dialog = false,
    bool large = false,
  }) {
    final current = _current(groups);
    final s = AppScheme.of(ctx);
    final styles = _styles(groups);
    void pick(String? key) {
      if (dialog) Navigator.of(ctx).pop();
      _pick(key);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!dialog)
          SizedBox(
            height: 40,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.topLeft,
              child: _heading(s, 'address', 'Addresses', groups.length),
            ),
          ),
        if (!_notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 13),
            child: Material(
              color: current != null
                  ? Colors.transparent
                  : s.isDark
                  ? const Color(0xff2c2d36)
                  : s.panelInset,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: s.isDark
                      ? Color(current == null ? 0xff646773 : 0xff383943)
                      : s.edge,
                ),
              ),
              child: InkWell(
                onTap: () => pick(null),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      _glyph('list', 18, _sub(s)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _line(
                          'All addresses',
                          _type(14, _ink(s), weight: 500),
                        ),
                      ),
                      Text('${_utxos.length}', style: _type(14, _sub(s))),
                    ],
                  ),
                ),
              ),
            ),
          ),
        for (final g in groups)
          _StackTile(
            style: styles[g.address]!,
            address: g.address,
            amount: _sum([for (final i in g.indices) _utxos[i]]),
            count: g.indices.length,
            selected: g.indices.where((i) => _utxos[i].isSelected).length,
            current: current == g,
            large: large,
            onTap: () => pick(g.address ?? ''),
            onInfo: !dialog || g.address == null
                ? null
                : () {
                    Navigator.of(ctx).pop();
                    _addressDetails(g.address!);
                  },
          ),
      ],
    );
  }

  void _addressDetails(String address) {
    showAppDialog<void>(
      context,
      builder: (ctx) => AppDialog(
        title: Text(_nameOf(address)),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: CodeBox(value: address, label: 'Address'),
        ),
        actions: [
          GhostButton(label: 'Back', onPressed: () => Navigator.of(ctx).pop()),
          SecondaryButton(
            label: 'Label address',
            onPressed: () {
              Navigator.of(ctx).pop();
              _editAddressLabel(address);
            },
          ),
        ],
      ),
    );
  }

  void _chooseAddress() {
    showAppDialog<void>(
      context,
      builder: (ctx) => AppDialog(
        title: const Text('Choose address'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: _addressChoices(ctx, _groups, dialog: true),
        ),
        actions: [
          GhostButton(label: 'Back', onPressed: () => Navigator.of(ctx).pop()),
        ],
      ),
    );
  }

  Widget _dock(List<AddressGroup> groups) {
    final current = _current(groups);
    final s = AppScheme.of(context);
    final style = current == null ? null : _styles(groups)[current.address]!;
    final sw = style?.sw;
    Widget arrow(int d) => IconButton(
      tooltip: d < 0 ? 'Previous address' : 'Next address',
      onPressed: groups.length < 2 ? null : () => _step(d),
      style: IconButton.styleFrom(
        backgroundColor: s.isDark ? const Color(0xff24262d) : s.panelInset,
        minimumSize: const Size.square(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
      icon: RotatedBox(
        quarterTurns: d < 0 ? 0 : 2,
        child: _glyph('left', 22, _ink(s)),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          if (_notes) ...[arrow(-1), const SizedBox(width: 8)],
          Expanded(
            child: Material(
              color: sw?.wash ?? s.panelInset,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
                side: BorderSide(color: sw?.edge ?? s.edge),
              ),
              child: InkWell(
                onTap: _chooseAddress,
                child: SizedBox(
                  height: 50,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _glyph('address', 20, sw?.accent ?? _ink(s)),
                      const SizedBox(width: 8),
                      Flexible(
                        child: _line(
                          style?.name ?? 'All addresses',
                          _type(15, sw?.accent ?? _ink(s), weight: 600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      RotatedBox(
                        quarterTurns: 2,
                        child: _glyph('down', 18, sw?.accent ?? _ink(s)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_notes) ...[
            const SizedBox(width: 8),
            arrow(1),
          ] else if (current != null)
            IconButton(
              tooltip: 'Clear address filter',
              onPressed: () => _pick(null),
              icon: _glyph('close', 18, _sub(s)),
            ),
        ],
      ),
    );
  }

  double _drag = 0;

  Widget _ledgerHead(List<int> visible) {
    final s = AppScheme.of(context);
    Widget sort(String field, String title) => InkWell(
      onTap: () => _setSort(field),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: _type(13, _sub(s), weight: 500)),
          if (_sortBy == field)
            Icon(
              _sortAsc ? Icons.arrow_upward : Icons.arrow_downward,
              size: 15,
              color: _sub(s),
            ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.only(left: 3, top: 4, bottom: 4),
      color: s.isDark ? const Color(0xff15161a) : s.panelInset,
      child: _columns(
        check: _selectGroup(visible, title: null),
        label: sort('label', 'UTXO'),
        origin: sort('address', 'Address'),
        confirmations: Text('Conf.', style: _type(13, _sub(s))),
        amount: sort('amount', 'Amount'),
      ),
    );
  }

  Widget _browser({required bool phone, double viewport = 0}) {
    return ListenableBuilder(
      listenable: AddressLabelStore.instance,
      builder: (ctx, _) {
        final s = AppScheme.of(ctx);
        final groups = _groups;
        final styles = _styles(groups);
        final current = _current(groups);
        final visible = _visible(current);
        final large = viewport >= 1450;
        final hidden = balancesHidden(ctx);
        final sum = _sum([for (final i in visible) _utxos[i]]);
        final balance = coinSumText(_utxos);
        final total = _utxos.fold<int>(0, (n, u) => n + u.amount);
        final share = hidden || balance == null || total <= 0 || current == null
            ? ''
            : ' · ${(100 * current.total / total).toStringAsFixed(1)}% of balance';
        final header = Row(
          children: [
            if (phone)
              _selectGroup(visible, title: '${visible.length} UTXO')
            else
              _heading(s, 'note', 'UTXO', visible.length),
            const Spacer(),
            if (phone && !_notes)
              _SortMenu(
                sortBy: _sortBy,
                sortAsc: _sortAsc,
                onChanged: (by, asc) => setState(() {
                  _sortBy = by;
                  _sortAsc = asc;
                }),
              )
            else if (phone && sum != null)
              Flexible(
                flex: 3,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: _fit(_Money(sum, 16)),
                ),
              )
            else if (!phone && _notes)
              _selectGroup(visible),
            if (phone && current?.address != null)
              IconButton(
                tooltip: 'Address details',
                onPressed: () => _addressDetails(current!.address!),
                icon: _glyph('info', 19, _sub(s)),
              ),
          ],
        );
        final view = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (phone) SizedBox(height: 51, child: header),
            Expanded(
              child: GestureDetector(
                onHorizontalDragStart: phone && _notes
                    ? (_) => _drag = 0
                    : null,
                onHorizontalDragUpdate: phone && _notes
                    ? (d) => _drag += d.delta.dx
                    : null,
                onHorizontalDragEnd: phone && _notes
                    ? (d) {
                        final velocity = d.primaryVelocity ?? 0;
                        if (velocity.abs() > 120 || _drag.abs() > 55) {
                          final direction = velocity.abs() > 120
                              ? velocity
                              : _drag;
                          _step(direction < 0 ? 1 : -1);
                        }
                      }
                    : null,
                behavior: HitTestBehavior.opaque,

                child: ListView(
                  key: ValueKey((_viewMode, current?.address, current == null)),
                  primary: false,
                  padding: const EdgeInsets.only(bottom: 14),
                  children: [
                    if (!phone && current != null) ...[
                      _AddressHeader(
                        style: styles[current.address]!,
                        address: current.address,
                        amount: sum,
                        description: '${visible.length} UTXO$share',
                        edit: () => _editAddressLabel(current.address!),
                        large: large,
                      ),
                      const SizedBox(height: 23),
                    ],
                    if (!phone)
                      SizedBox(
                        height: 40,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: header,
                        ),
                      ),

                    if (visible.isNotEmpty)
                      _stackContents(visible, phone, hidden, styles, viewport),
                  ],
                ),
              ),
            ),
          ],
        );
        if (phone) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: view,
          );
        }
        return LayoutBuilder(
          builder: (_, c) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: viewport < 800
                    ? 200
                    : viewport <= 1020
                    ? 246
                    : (c.maxWidth * .28).clamp(280.0, 355.0),
                child: SingleChildScrollView(
                  primary: false,
                  child: _addressChoices(ctx, groups, large: large),
                ),
              ),
              SizedBox(
                width: viewport <= 1020
                    ? 20
                    : (viewport * .03).clamp(22.0, 48.0),
              ),
              Expanded(child: view),
            ],
          ),
        );
      },
    );
  }

  Widget _stackContents(
    List<int> visible,
    bool phone,
    bool hidden,
    Map<String?, _AddressStyle> styles,
    double viewport,
  ) {
    final s = AppScheme.of(context);
    final highest = <String, int>{};
    if (_notes && !phone && !hidden) {
      for (final u in _utxos) {
        final id = utxoAssetKey(u);
        highest[id] = math.max(highest[id] ?? 0, u.amount);
      }
    }
    final mergingIds = {for (final p in _pending) p.txid};
    Widget item(int i) {
      final u = _utxos[i];
      final style = styles[u.shortAddress == null ? null : u.address]!;
      final merging = u.isPending && mergingIds.contains(u.txid);
      final amount = _btc || !u.isBtcLike || u.displayAmount.endsWith(' sats')
          ? u.displayAmount
          : '${merging && u.address == null && u.displayAmount.startsWith('~') ? '~' : ''}${_sats(u.amount)}';
      final node = phone || u.isPending ? null : _nodeOf(u);
      final tap = !u.isPending ? () => _toggle(i) : null;
      Widget pendingStyle(Widget child) => u.isPending
          ? _PendingPulse(note: _notes, phone: phone, child: child)
          : child;
      if (!_notes) {
        return pendingStyle(
          StackLedgerRow._(
            merging: merging,
            key: ValueKey(u.outpoint),
            utxo: u,
            amount: amount,
            style: style,
            phone: phone,
            focusNode: node,
            onTap: tap,
            onDetails: () => _openDetails(u),
            edit: () => _editLabel(u),
            editAddress: u.shortAddress == null
                ? null
                : () => _editAddressLabel(u.address!),
          ),
        );
      }
      final coin = pendingStyle(
        _StackCoin(
          merging: merging,
          edit: () => _editLabel(u),
          key: ValueKey(u.outpoint),
          coin: u,
          amount: amount,
          phone: phone,
          viewport: viewport,
          node: node,
          onTap: tap,
          onDetails: () => _openDetails(u),
        ),
      );
      if (phone) return coin;
      final max = highest[utxoAssetKey(u)] ?? 0;
      return CustomPaint(
        painter: _Branch(style.sw.edge, i == visible.last),
        child: Padding(
          padding: const EdgeInsets.only(left: 34),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: max > 0 && viewport > 800
                ? (65 + 35 * math.sqrt(u.amount / max)).round() / 100
                : 1,
            child: coin,
          ),
        ),
      );
    }

    if (!_notes) {
      return CoinListCard(
        stack: true,
        header: phone ? null : _ledgerHead(visible),
        children: [for (final i in visible) item(i)],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final i in visible)
          Padding(
            padding: EdgeInsets.only(bottom: i == visible.last ? 0 : 13),
            child: item(i),
          ),
        if (!phone)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Row(
              children: [
                _glyph('info', 16, _sub(s)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${hidden ? "" : "Width reflects relative value. "}Green indicates confirmed UTXOs, amber indicates pending ones.',
                    style: _type(13, _sub(s)),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildPhone(BuildContext context, {required bool bothChains}) {
    final s = AppScheme.of(context);
    final ready = !_loading && _error == null;
    final sum = _sum(_utxos);
    return Scaffold(
      body: ColoredBox(
        color: _ground(s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 5, 16, 7),
              child: Row(
                children: [
                  _glyph('cross', 22, const Color(0xffff454d)),
                  const SizedBox(width: 8),
                  Text(
                    'UTXO',
                    style: _type(21, _ink(s), weight: 600, tracking: -.6),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: !ready
                          ? null
                          : sum == null
                          ? Text(
                              '${_utxos.length} UTXO',
                              style: _type(14, _sub(s)),
                            )
                          : Tooltip(
                              message: 'Change unit',
                              child: InkWell(
                                onTap: () => setState(() => _btc = !_btc),
                                child: SizedBox(
                                  height: 44,
                                  child: _fit(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _Money(sum, 16),
                                        const SizedBox(width: 6),
                                        _glyph('swap', 16, _sub(s)),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                  const PrivacyToggle(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Row(
                children: [
                  if (bothChains) ...[
                    Expanded(
                      child: ChainSwitch<String>(
                        selected: _chain,
                        onChanged: _switchChain,
                        bitcoin: 'BTC',
                        liquid: 'Liquid',
                        expand: true,
                        iconOnly: true,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  Expanded(flex: 2, child: _modes(expand: true)),
                ],
              ),
            ),
            Expanded(child: _body(() => _browser(phone: true))),
            if (_consolidateMode)
              _buildConsolidateBar()
            else if (ready && _selected.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Clear selection',
                      onPressed: _clearSelection,
                      icon: const Icon(Icons.close),
                    ),
                    Expanded(
                      child: FittedBox(
                        alignment: Alignment.centerLeft,
                        fit: BoxFit.scaleDown,
                        child: SelectionFigure(
                          formatSats: _btc ? null : _sats,
                          count: SelectionCount(_selected),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    _summaryButton(
                      context,
                      _freezing ? null : _reviewSelection,
                    ),
                  ],
                ),
              ),
            if (ready && _utxos.isNotEmpty)
              Container(
                decoration: BoxDecoration(
                  color: s.isDark ? const Color(0xff17181d) : s.panel,
                  border: Border(top: BorderSide(color: s.edge)),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: ListenableBuilder(
                  listenable: AddressLabelStore.instance,
                  builder: (_, _) => _dock(_groups),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _switchChain(String chain) {
    setState(() {
      _chain = chain;
      _utxos = [];
      _pickOrder.clear();
      _pending = [];
      _cursor = null;
      _active = _filter = null;
      _syncPendingPoll();
      _loading = true;
      _error = null;
      // Consolidate mode is chain-specific (and Liquid never offers it).
      _consolidateMode = false;
      _sending = false;
      _consolidateError = null;
    });
    _load();
  }

  void _retry() {
    setState(() {
      _loading = true;
      _error = null;
    });
    _load();
  }

  /// The one quiet line under the title: what is on screen. The selection
  /// is stated by its counter at the foot.
  String _summary(BuildContext context) {
    final n = _utxos.length;
    final addressCount = _groups.length;
    final sum = _sum(_utxos);
    return [
      _chain == 'BTC' ? 'Bitcoin' : 'Liquid',
      addressCount == 1 ? '1 address' : '$addressCount addresses',
      '$n UTXO',
      if (_pendingCount > 0) '$_pendingCount pending',
      if (_frozenCount > 0) '$_frozenCount frozen',
      if (sum != null) maskAmount(context, sum),
    ].join(' · ');
  }

  /// Consolidation merges spendable coins, two at least; BTC only — the
  /// backend rejects it for Liquid.
  bool get _canConsolidate =>
      _chain != 'Liquid' && !_consolidateMode && _spendableSelected.length >= 2;

  String get _consolidateTip => _canConsolidate
      ? 'Merge the selected coins into one'
      : 'Select at least two spendable coins';

  /// What fills the space under the header: a spinner, the load error, the
  /// empty line, or [coins].
  Widget _body(Widget Function() coins) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return _LoadError(message: _error!, onRetry: _retry);
    if (_utxos.isEmpty && _pending.isEmpty) return const _EmptyCoins();
    return coins();
  }

  @override
  Widget build(BuildContext context) {
    // A chain the wallet lacks has no switch at all: asking the bridge for
    // its coins would only yield a "wallet not open" error.
    final liquidEnabled = context.select<AppState, bool>(
      (st) => st.activeWalletLiquid,
    );
    final bitcoinEnabled = context.select<AppState, bool>(
      (st) => st.activeWalletBitcoin,
    );
    final bothChains = liquidEnabled && bitcoinEnabled;
    if (AppLayout.isPhone(context)) {
      return _buildPhone(context, bothChains: bothChains);
    }
    final chainSwitch = ChainSwitch<String>(
      selected: _chain,
      onChanged: _switchChain,
      bitcoin: 'BTC',
      liquid: 'Liquid',
    );
    // The keys of the screen (desktop): its own focus takes them when no
    // coin has the cursor, and every coin's focus passes them up to it.
    return Focus(
      focusNode: _keysNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: _desktopPage(
        context,
        chainSwitch: chainSwitch,
        bothChains: bothChains,
      ),
    );
  }

  Widget _unit() {
    final s = AppScheme.of(context);
    return TextButton(
      style: TextButton.styleFrom(
        backgroundColor: s.isDark ? const Color(0xff242730) : s.panelInset,
        foregroundColor: _ink(s),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(7),
          side: BorderSide(color: s.edge),
        ),
      ),
      onPressed: () => setState(() => _btc = !_btc),
      child: Text(
        _btc
            ? 'sat'
            : _chain == 'BTC'
            ? 'BTC'
            : 'L-BTC',
      ),
    );
  }

  Widget _desktopPage(
    BuildContext context, {
    required Widget chainSwitch,
    required bool bothChains,
  }) {
    final s = AppScheme.of(context);
    final ready = !_loading && _error == null;
    final hasCoins = ready && _utxos.isNotEmpty;
    final hidden = balancesHidden(context);
    final summary = ready ? _summary(context) : "";
    final consolidation = _consolidateMode ? _buildConsolidateBar() : null;
    return Scaffold(
      backgroundColor: _ground(s),
      body: LayoutBuilder(
        builder: (_, c) {
          final w = c.maxWidth;
          final pad = math.max(w * .03, (w - 1350) / 2);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(pad, w >= 1450 ? 36 : 24, pad, 24),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'UTXO',
                            style: _type(
                              29,
                              _ink(s),
                              weight: 600,
                              tracking: -.9,
                            ),
                          ),
                          if (ready)
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    summary,
                                    style: _type(14, _sub(s)),
                                  ),
                                ),
                                if (_utxos.any((u) => u.isBtcLike)) ...[
                                  const SizedBox(width: 10),
                                  _unit(),
                                ],
                              ],
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    const PrivacyToggle(),
                    if (bothChains) ...[chainSwitch, const SizedBox(width: 14)],
                    _modes(),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  child: _body(() => _browser(phone: false, viewport: w)),
                ),
              ),
              if (hasCoins && w >= 840 && (w < 1100 || _selected.isNotEmpty))
                CoinKeysFoot(
                  wall: _notes,
                  canClear: _consolidateMode || _selected.isNotEmpty,
                ),
              if (consolidation != null)
                consolidation
              else if (hasCoins)
                Container(
                  padding: EdgeInsets.symmetric(horizontal: pad, vertical: 13),
                  decoration: BoxDecoration(
                    color: s.isDark ? const Color(0xff191b20) : s.panel,
                    border: Border(
                      top: BorderSide(
                        color: s.isDark ? const Color(0xff2c2f37) : s.edge,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (_selected.isEmpty) ...[
                        _selectGroup(
                          List.generate(_utxos.length, (i) => i),
                          global: true,
                          title: '0 of ${_utxos.length} UTXO',
                        ),
                        const Spacer(),
                        if (w >= 1100)
                          Flexible(
                            flex: 5,
                            child: CoinKeysFoot(wall: _notes, canClear: false),
                          ),
                        if (coinSumText(_utxos) != null)
                          _Money(
                            _btc
                                ? '0 ${_utxos.first.ticker ?? "BTC"}'
                                : '0 sat',
                            20,
                          ),
                      ] else ...[
                        IconButton(
                          tooltip: 'Clear selection',
                          onPressed: _clearSelection,
                          icon: _glyph('close', 18, _sub(s)),
                        ),
                        if (w >= 760 && !hidden) ...[
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: math.min(w * .16, 230),
                            ),
                            child: PickedNotes(
                              coins: _selectedInPickOrder,
                              totals: _assetTotals,
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _fit(
                                SelectionFigure(
                                  formatSats: _btc ? null : _sats,
                                  count: SelectionCount(_selectedInPickOrder),
                                ),
                              ),
                              LinkedAddressesLine(
                                addresses: SelectionCount(_selected).addresses,
                              ),
                            ],
                          ),
                        ),
                        if (w >= 800)
                          SecondaryButton(
                            icon: Icons.sell_outlined,
                            label: 'Label',
                            onPressed: _labelSelected,
                          ),
                        GhostButton(
                          label: _selectionAllFrozen ? 'Unfreeze' : 'Freeze',
                          onPressed: _freezing
                              ? null
                              : () => _setFrozen(
                                  _selected,
                                  frozen: !_selectionAllFrozen,
                                ),
                        ),
                        if (_chain != 'Liquid')
                          Tooltip(
                            message: _consolidateTip,
                            child: GhostButton(
                              label: 'Consolidate',
                              onPressed: _canConsolidate
                                  ? _enterConsolidate
                                  : null,
                            ),
                          ),
                      ],
                      const SizedBox(width: 14),
                      _summaryButton(
                        context,
                        _freezing || _selected.isEmpty
                            ? null
                            : _reviewSelection,
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// Inline fee picker + confirm bar shown while in consolidate mode.
  /// BTC-only: the backend rejects Liquid consolidation, so this bar is
  /// unreachable on the Liquid chain.
  Widget _buildConsolidateBar() {
    final s = AppScheme.of(context);
    final count = _spendableSelected.length;
    final total = _spendableSelected.fold(0, (sum, u) => sum + u.amount);
    final isCustom = _feePreset == 'custom';
    final canSend = count >= 2 && !_sending && _feeRate > 0;
    final summary = count < 2
        ? 'Select at least two spendable coins'
        : '$count coins · ${maskAmount(context, _formatSats(total))} '
              '· estimated fee ≈$_estFeeSats sats';

    if (AppLayout.isPhone(context)) {
      return _buildPhoneConsolidateBar(
        s: s,
        summary: summary,
        isCustom: isCustom,
        canSend: canSend,
      );
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppSpacing.pagePadding(context),
        vertical: AppSpacing.lg,
      ),
      decoration: BoxDecoration(
        color: s.panel,
        border: Border(top: BorderSide(color: s.edge)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Fee', style: AppTypography.eyebrow.copyWith(color: s.inkFaint)),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (final p in _feePresets)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: _FeeOption(
                      label: p.$2,
                      detail: '${p.$3} · ${p.$4} sat/vB',
                      selected: _feePreset == p.$1,
                      onTap: () => setState(() => _feePreset = p.$1),
                    ),
                  ),
                ),
              Expanded(
                child: _FeeOption(
                  label: 'Custom',
                  detail: 'sat/vB',
                  selected: isCustom,
                  onTap: () => setState(() => _feePreset = 'custom'),
                ),
              ),
            ],
          ),
          if (isCustom) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              'Custom fee rate',
              style: AppTypography.eyebrow.copyWith(color: s.inkSecondary),
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: 200,
              child: TextField(
                controller: _customFeeCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '3.0',
                  suffixText: 'sat/vB',
                ),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          if (_consolidateError != null) ...[
            Text(
              _consolidateError!,
              style: AppTypography.caption.copyWith(color: s.danger),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      summary,
                      style: AppTypography.body.copyWith(color: s.inkSecondary),
                    ),
                    // A consolidation is the very spend that ties the
                    // addresses together.
                    LinkedAddressesLine(
                      addresses: SelectionCount(_selected).addresses,
                    ),
                  ],
                ),
              ),
              GhostButton(
                label: 'Cancel',
                onPressed: _sending ? null : _exitConsolidate,
              ),
              const SizedBox(width: AppSpacing.sm),
              PrimaryButton(
                // The button does not broadcast: it builds the transaction
                // and opens the review-then-sign flow.
                label: _sending ? 'Preparing…' : 'Review & consolidate',
                isLoading: _sending,
                onPressed: canSend ? _runConsolidate : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Phone consolidate bar. Stacked: one segmented track of four preset
  /// cells (48 dp), a caption with the active preset's detail, the summary,
  /// then Cancel / Review side by side. The custom rate is typed in a sheet
  /// rather than an inline field: a keyboard would push the bar off screen.
  Widget _buildPhoneConsolidateBar({
    required AppScheme s,
    required String summary,
    required bool isCustom,
    required bool canSend,
  }) {
    final pad = AppSpacing.pagePadding(context);

    Widget cell(String id, String label, VoidCallback onTap) {
      final active = id == _feePreset;
      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.settle,
              constraints: const BoxConstraints(
                minHeight: AppLayout.minTouchTarget - 4,
              ),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              decoration: BoxDecoration(
                color: active ? s.selected : Colors.transparent,
                borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                border: Border.all(
                  color: active ? s.edgeStrong : Colors.transparent,
                ),
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.label.copyWith(
                  color: active ? s.ink : s.inkSecondary,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final detail = isCustom
        ? (_feeRate > 0
              ? 'Custom · $_feeRate sat/vB · tap Custom to change'
              : 'Custom · tap Custom to enter a rate')
        : () {
            final p = _feePresets.firstWhere((p) => p.$1 == _feePreset);
            return '${p.$3} · ${p.$4} sat/vB';
          }();

    return Container(
      padding: EdgeInsets.fromLTRB(pad, AppSpacing.md, pad, AppSpacing.md),
      decoration: BoxDecoration(
        color: s.panel,
        border: Border(top: BorderSide(color: s.edge)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: s.well,
              borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
              border: Border.all(color: s.edge),
            ),
            child: Row(
              children: [
                for (var i = 0; i < _feePresets.length; i++)
                  cell(
                    _feePresets[i].$1,
                    _feePresets[i].$2,
                    () => setState(() => _feePreset = _feePresets[i].$1),
                  ),
                cell('custom', 'Custom', _editCustomFee),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            detail,
            style: AppTypography.caption.copyWith(color: s.inkSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: AppSpacing.sm),
          if (_consolidateError != null) ...[
            Text(
              _consolidateError!,
              style: AppTypography.caption.copyWith(color: s.danger),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          Text(
            summary,
            style: AppTypography.bodyOf(context).copyWith(color: s.ink),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          LinkedAddressesLine(addresses: SelectionCount(_selected).addresses),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: SecondaryButton(
                  label: 'Cancel',
                  isFullWidth: true,
                  onPressed: _sending ? null : _exitConsolidate,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                flex: 2,
                child: PrimaryButton(
                  label: _sending ? 'Preparing…' : 'Review',
                  isFullWidth: true,
                  isLoading: _sending,
                  onPressed: canSend ? _runConsolidate : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Phone: custom fee rate entered in a keyboard-aware sheet. Selecting
  /// "Custom" and editing its value are one gesture. The sheet edits the
  /// screen's own controller (the phone bar hosts no inline field, so
  /// nothing else is bound to it) and puts the old text back on cancel —
  /// no throwaway controller to dispose under a sheet that is still
  /// animating out.
  Future<void> _editCustomFee() async {
    final previous = _customFeeCtrl.text;
    final value = await showAppDialog<String>(
      context,
      builder: (ctx) => AppDialog(
        title: const Text('Custom fee rate'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Fee rate',
              style: AppTypography.eyebrow.copyWith(
                color: AppScheme.of(ctx).inkSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _customFeeCtrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                hintText: '3.0',
                suffixText: 'sat/vB',
              ),
              onSubmitted: (v) => Navigator.of(ctx).pop(v),
            ),
          ],
        ),
        actions: [
          SecondaryButton(
            label: 'Cancel',
            onPressed: () => Navigator.of(ctx).pop(null),
          ),
          PrimaryButton(
            label: 'Use rate',
            onPressed: () => Navigator.of(ctx).pop(_customFeeCtrl.text),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (value == null) {
      _customFeeCtrl.text = previous;
      return;
    }
    setState(() {
      _customFeeCtrl.text = value.trim();
      _feePreset = 'custom';
    });
  }
}

// ── Pieces ────────────────────────────────────────────────────────────────────

/// One fee preset on the desktop consolidate bar: an option card in the
/// chip grammar — outline at rest, the raised surface and a firmer edge
/// when chosen. Never the accent.
class _FeeOption extends StatelessWidget {
  const _FeeOption({
    required this.label,
    required this.detail,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final radius = BorderRadius.circular(AppSpacing.radiusMd);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          hoverColor: s.hover,
          highlightColor: s.pressed,
          splashFactory: NoSplash.splashFactory,
          child: AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.settle,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: selected ? s.selected : Colors.transparent,
              borderRadius: radius,
              border: Border.all(color: selected ? s.edgeStrong : s.edge),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AppTypography.label.copyWith(
                    color: selected ? s.ink : s.inkSecondary,
                  ),
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(color: s.inkFaint),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A quiet text action on a phone row: the label in [ink], a 48 dp target.
class _SortMenu extends StatelessWidget {
  const _SortMenu({
    required this.sortBy,
    required this.sortAsc,
    required this.onChanged,
  });

  final String sortBy;
  final bool sortAsc;
  final void Function(String by, bool asc) onChanged;

  static const _options = <(String, bool, String)>[
    ('amount', false, 'Amount, largest first'),
    ('amount', true, 'Amount, smallest first'),
    ('label', true, 'Label, A to Z'),
    ('label', false, 'Label, Z to A'),
  ];

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final current =
        '${sortBy == 'label' ? 'Label' : 'Amount'} ${sortAsc ? '↑' : '↓'}';
    return PopupMenuButton<int>(
      tooltip: 'Sort',
      color: s.panel,
      position: PopupMenuPosition.under,
      onSelected: (i) => onChanged(_options[i].$1, _options[i].$2),
      itemBuilder: (_) => [
        for (var i = 0; i < _options.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: AppLayout.minTouchTarget,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _options[i].$3,
                    style: AppTypography.bodyOf(context).copyWith(color: s.ink),
                  ),
                ),
                if (_options[i].$1 == sortBy && _options[i].$2 == sortAsc)
                  Icon(Icons.check, size: 20, color: s.inkSecondary),
              ],
            ),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: AppLayout.minTouchTarget),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(left: AppSpacing.md),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            current,
            style: AppTypography.body.copyWith(color: s.ink),
          ),
        ),
      ),
    );
  }
}

/// Empty: one line, no illustration. An empty set is not an error.
class _EmptyCoins extends StatelessWidget {
  const _EmptyCoins();

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Center(
      child: Padding(
        padding: EdgeInsets.all(AppSpacing.pagePadding(context)),
        child: Text(
          'No coins yet',
          textAlign: TextAlign.center,
          style: AppTypography.bodyOf(context).copyWith(color: s.inkSecondary),
        ),
      ),
    );
  }
}

// ── Load failure ──────────────────────────────────────────────────────────────
// An empty UTXO set is NOT an error and keeps its own message; this card only
// appears when the bridge call itself failed.

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppSpacing.pagePadding(context),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: PlainCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: AppSpacing.icon,
                      color: s.danger,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(
                      child: Text(
                        'Could not load UTXOs',
                        style: AppTypography.sectionTitle.copyWith(
                          color: s.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  message,
                  style: AppTypography.bodySmall.copyWith(
                    color: s.inkSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.lg),
                SecondaryButton(
                  label: 'Retry',
                  isFullWidth: AppLayout.isPhone(context),
                  onPressed: onRetry,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
