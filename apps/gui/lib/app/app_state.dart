import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../bridge/wallet_bridge.dart';
import '../features/dashboard/models/dashboard_data.dart';
import '../features/history/models/transaction.dart';
import '../services/price_service.dart';
import '../theme/app_colors.dart';

enum SyncState { idle, syncing, synced, warning, error }

class AppState extends ChangeNotifier {
  ThemeMode _themeMode = ThemeMode.dark;
  ThemeMode get themeMode => _themeMode;

  /// Current global accent color. Driven by the active wallet's customization
  /// (or the brand default when no wallet is open). Re-tints the whole UI.
  Color _accent = AppColors.accentDefault;
  Color get accent => _accent;

  void setAccent(Color? color) {
    final next = color ?? AppColors.accentDefault;
    AppColors.applyAccent(next);
    _accent = AppColors.accent;
    notifyListeners();
  }

  /// True once the one-time welcome animation has been shown.
  bool _firstRunSeen = false;
  bool get firstRunSeen => _firstRunSeen;

  Future<void> markFirstRunSeen() async {
    if (_firstRunSeen) return;
    _firstRunSeen = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFirstRunSeen, true);
  }

  String? _activeWalletId;
  String? get activeWalletId => _activeWalletId;

  String? _activeWalletName;
  String? get activeWalletName => _activeWalletName;

  void applyWalletAppearance(String name, int? accent) {
    _activeWalletName = name;
    cachedDashboard = null;
    setAccent(accent == null ? null : Color(accent));
  }

  String? _activeWalletType;
  String? get activeWalletType => _activeWalletType;

  /// True when the active wallet has a paired Liquid wallet enabled. Drives
  /// whether the Liquid section is shown in the sidebar.
  bool _activeWalletLiquid = false;
  bool get activeWalletLiquid => _activeWalletLiquid;

  /// True when the active wallet has a Bitcoin side at all.
  ///
  /// False for a Liquid-only wallet — a Jade paired for Liquid alone. Its
  /// Bitcoin screens have no wallet behind them, and asking for a Bitcoin
  /// receive address on one comes back as "Bitcoin wallet not open". Hidden
  /// rather than shown-and-failing.
  bool _activeWalletBitcoin = true;
  bool get activeWalletBitcoin => _activeWalletBitcoin;

  /// True when a hardware wallet was opened without its device connected
  /// (watch-only mode: balance + receive only, signing disabled).
  bool _hwWatchOnly = false;
  bool get hwWatchOnly => _hwWatchOnly;

  /// True when the active wallet is a USB hardware wallet (`Hardware (fp)`).
  bool get isActiveWalletHardware {
    final t = _activeWalletType ?? '';
    return t.startsWith('Hardware (') || t.toLowerCase().contains('hardware');
  }

  /// True when the active wallet's key is on this device and signs alone:
  /// not a USB device, an air-gapped signer, a multisig or a watch-only
  /// wallet. Payjoin receiving is offered on these only, for now.
  bool get isActiveWalletSoftware {
    if (_activeWalletId == null || _hwWatchOnly || isActiveWalletHardware) {
      return false;
    }
    final t = (_activeWalletType ?? '').toLowerCase();
    return !t.contains('air-gap') &&
        !t.contains('airgap') &&
        !t.contains('multisig') &&
        !t.contains('watch');
  }

  /// True when the active wallet is a pure watch-only wallet — view only,
  /// no way to sign at all, so Send is hidden entirely. Exact match: the
  /// air-gap label ("Air-gap watch-only") also contains "watch-only" but that
  /// wallet signs via QR and keeps Send.
  bool get isActiveWalletWatchOnly =>
      (_activeWalletType ?? '').toLowerCase() == 'watch-only';

  /// Flip the watch-only flag for the active hardware wallet (e.g. after the
  /// user connects the device from within the wallet).
  void setHwWatchOnly(bool value) {
    if (_hwWatchOnly == value) return;
    _hwWatchOnly = value;
    notifyListeners();
  }

  /// The Liquid network the engine runs on, read at startup and after every
  /// switch. Null until the first read (or when the bridge is unavailable).
  LiquidNetworkInfo? _liquidNetwork;
  LiquidNetworkInfo? get liquidNetwork => _liquidNetwork;

  /// True when Liquid runs against a local regtest node. Drives the regtest
  /// strip in the shell and the wording of network-specific screens.
  bool get isLiquidRegtest => _liquidNetwork?.isRegtest ?? false;

  void setLiquidNetworkInfo(LiquidNetworkInfo? info) {
    _liquidNetwork = info;
    notifyListeners();
  }

  /// The joined test server and the servers in use (`get_test_server`), read
  /// at startup and after every join, leave or network switch. Null until
  /// the first read.
  TestServerInfo? _testServer;
  TestServerInfo? get testServer => _testServer;

  void setTestServerInfo(TestServerInfo? info) {
    _testServer = info;
    notifyListeners();
  }

  /// Whether the joined server's chains were found reset this session (a
  /// live check said `stale`). Cleared by a re-join or a leave.
  bool _testServerStale = false;
  bool get testServerStale => _testServerStale;

  /// Whether this session already looked at the joined server once — the
  /// light stale check runs on first use, never in a loop.
  bool testServerChecked = false;

  void setTestServerStale(bool stale) {
    if (_testServerStale == stale) return;
    _testServerStale = stale;
    notifyListeners();
  }

  /// The joined test server's name, when one is joined.
  String? get testServerName {
    final p = _testServer?.profile;
    if (p == null) return null;
    return p.name.isNotEmpty ? p.name : p.baseUrl;
  }

  /// Bitcoin runs on a test server's regtest (`bcrt1…` addresses) instead
  /// of the public testnet. Only the engine decides; this mirrors
  /// `active.bitcoin.network`.
  bool get isBitcoinRegtest => _testServer?.active.bitcoin.isRegtest ?? false;

  /// Follow the engine even when loading an older bridge.
  String get bitcoinNetworkName =>
      _testServer?.active.bitcoin.shortName ?? 'testnet4';
  String get liquidNetworkName => _liquidNetwork?.shortName ?? 'testnet';

  /// The Liquid chain in words: "Liquid testnet", "Liquid regtest", or the
  /// joined test server's regtest by name.
  String get liquidChainLabel {
    final lab = testServerName;
    if (isLiquidRegtest && lab != null) return 'the Liquid regtest of $lab';
    return 'Liquid $liquidNetworkName';
  }

  /// Explorer bases for links, or null when the chain is a regtest no public
  /// explorer knows.
  String? get btcExplorerBase => switch (bitcoinNetworkName) {
    'testnet4' => _btcExplorerUrl,
    'testnet' => 'https://mempool.space/testnet',
    _ => null,
  };
  String? get liquidExplorerBase => isLiquidRegtest ? null : _liquidExplorerUrl;

  SyncState _syncState = SyncState.idle;
  SyncState get syncState => _syncState;

  /// Optional footer label detail for the current sync state — e.g. which
  /// chain failed on a partial sync. Null = use the generic label.
  String? _syncDetail;
  String? get syncDetail => _syncDetail;

  int _syncVersion = 0;
  int get syncVersion => _syncVersion;

  // Screen data cache — populated by screens, read by screens on repeat visits.
  // No notifyListeners: screens manage their own setState.
  DashboardData? cachedDashboard;
  List<Transaction>? cachedTransactions;

  static const _kReduceEffects = 'pref_reduce_effects';
  static const _kBtcExplorer = 'pref_btc_explorer';
  static const _kLiquidExplorer = 'pref_liquid_explorer';
  static const _kAutoSync = 'pref_auto_sync';
  static const _kFirstRunSeen = 'pref_first_run_seen';
  static const _kFiatCurrency = 'pref_fiat_currency';
  static const _kBitcoinUnit = 'pref_bitcoin_unit';
  static const _kBalancesHidden = 'pref_balances_hidden';
  static const _kDeveloper = 'pref_developer_mode';
  static const _kNodes = 'pref_developer_nodes';
  static const _kLiquidDexEnabled = 'pref_advanced_liquiddex_enabled';
  static const _kPegEnabled = 'pref_advanced_peg_enabled';
  static const _kLoansEnabled = 'pref_advanced_loans_enabled';
  static const _kPayjoinReceiveEnabled =
      'pref_advanced_payjoin_receive_enabled';
  static const _kPayjoinEnabled = 'pref_payjoin_enabled';
  static const _kBtcExplorerDefault = 'https://mempool.space/testnet4';
  static const _kLiquidExplorerDefault =
      'https://blockstream.info/liquidtestnet';

  /// Fiat currency used for value estimates (ISO code, e.g. 'USD', 'EUR').
  String _fiatCurrency = 'USD';
  String get fiatCurrency => _fiatCurrency;

  /// Bitcoin denomination for on-screen amounts: 'btc' or 'sat'.
  String _bitcoinUnit = 'btc';
  String get bitcoinUnit => _bitcoinUnit;
  bool get useSats => _bitcoinUnit == 'sat';

  /// Privacy mode — every coin amount and fiat value on screen is replaced by
  /// dots. Purely a display mask: nothing about the wallet changes, so it is
  /// safe to persist and safe to flip at any time.
  bool _balancesHidden = false;
  bool get balancesHidden => _balancesHidden;

  Future<void> setBalancesHidden(bool value) async {
    if (_balancesHidden == value) return;
    _balancesHidden = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kBalancesHidden, value);
  }

  Future<void> toggleBalancesHidden() => setBalancesHidden(!_balancesHidden);

  String _btcExplorerUrl = _kBtcExplorerDefault;
  String get btcExplorerUrl => _btcExplorerUrl;

  String _liquidExplorerUrl = _kLiquidExplorerDefault;
  String get liquidExplorerUrl => _liquidExplorerUrl;

  /// 'en' or 'it'

  static const _kFilters = 'pref_testnet4_block_filters';
  bool _filters = false;
  bool get blockFilters => _filters;
  Future<void> Function(bool)? applyBitcoinSync;
  Future<List<int>> Function()? filterProgress;

  Future<void> setBlockFilters(bool value) async {
    if (_filters == value) return;
    final apply = applyBitcoinSync;
    if (apply == null) throw const FormatException('Bitcoin sync unavailable');
    final prefs = await SharedPreferences.getInstance();
    await apply(value);
    try {
      if (!await prefs.setBool(_kFilters, value)) {
        throw const FormatException('Could not save Bitcoin sync settings');
      }
    } catch (_) {
      await apply(_filters);
      rethrow;
    }
    _filters = value;
    setSyncState(SyncState.idle);
  }

  bool _startTor = false;
  bool get startTor => _startTor;
  Future<void> setStartTor(bool enabled) async {
    _startTor = enabled;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      'pref_start_tor',
      enabled,
    );
  }

  bool _autoSync = false;
  bool get autoSync => _autoSync;

  /// "Reduce effects" — disables GPU-expensive visuals (frosted blur) for
  /// low-power hardware. Distinct from the OS reduced-motion setting, which
  /// AppMotion handles separately.
  bool _reduceEffects = false;
  bool get reduceEffects => _reduceEffects;

  Future<void> setReduceEffects(bool value) async {
    _reduceEffects = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kReduceEffects, value);
  }

  /// Optional wallet modules. They are deliberately off in a fresh install:
  /// enabling one only reveals its UI; it never moves funds or changes keys.
  bool _developer = false;
  bool get developerMode => _developer;
  List<String> _nodes = const ['', '', ''];
  List<String> get nodes => List.unmodifiable(_nodes);
  bool get customNodes => _nodes.any((value) => value.isNotEmpty);
  Future<void> Function(Map<String, String>)? applyNodes;

  Future<void> configureNodes(bool enabled, List<String> values) async {
    await applyNodes?.call({
      'developer': enabled.toString(),
      'bitcoin': enabled ? values[0] : '',
      'liquid': enabled ? values[1] : '',
      'orderbook': enabled ? values[2] : '',
    });
  }

  Future<void> setDeveloperMode(bool value) async {
    if (_developer == value) return;
    if (!value &&
        (isBitcoinRegtest ||
            isLiquidRegtest ||
            testServer?.configured == true)) {
      throw const FormatException(
        'Switch to Testnet and leave the test server in Network first.',
      );
    }
    await configureNodes(value, _nodes);
    final prefs = await SharedPreferences.getInstance();
    _developer = value;
    if (!value) {
      _nodes = const ['', '', ''];
      await prefs.remove(_kNodes);
    }
    await prefs.setBool(_kDeveloper, value);
    notifyListeners();
  }

  Future<void> setNodes(List<String> values) async {
    if (!_developer) {
      throw const FormatException('Enable developer mode first.');
    }
    await configureNodes(true, values);
    _nodes = List.unmodifiable(values);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kNodes, values);
    notifyListeners();
  }

  bool _liquidDexEnabled = false;
  bool get liquidDexEnabled => _developer && _liquidDexEnabled;

  bool _pegEnabled = false;
  bool get pegEnabled => _developer && _pegEnabled;

  bool _loansEnabled = false;
  bool get loansEnabled => _developer && _loansEnabled;

  /// "Use Payjoin" on Bitcoin Receive (Settings › Advanced). Off in a fresh
  /// install: it only shows the control — making a link still asks the app
  /// password, and paying a payjoin link (Send) is not behind it. A receive
  /// session already under way keeps its control on Receive until it ends.
  bool _payjoinReceiveEnabled = false;
  bool get payjoinReceiveEnabled => _payjoinReceiveEnabled;

  /// Payjoin on payment links that ask for it (Settings › Network ›
  /// Privacy). On in a fresh install: it changes nothing until a link
  /// carries a payjoin endpoint, and the payment goes out either way. Off,
  /// such links are paid as normal payments and Review shows no Payjoin row.
  bool _payjoinEnabled = true;
  bool get payjoinEnabled => _payjoinEnabled;

  Future<void> setPayjoinEnabled(bool value) async {
    if (_payjoinEnabled == value) return;
    _payjoinEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPayjoinEnabled, value);
  }

  /// The active wallet's payjoin sessions still under way (their ids), as
  /// the engine last listed them: a dot beside Send says one waits. The
  /// screens that read the list (Send, Activity, the wallet picker, the
  /// payjoin dialog) keep it current; a session survives the switch above.
  Set<String> _payjoinsUnderWay = const {};
  bool get payjoinUnderWay => _payjoinsUnderWay.isNotEmpty;

  void setPayjoinsUnderWay(String walletId, Iterable<String> ids) {
    if (walletId != _activeWalletId) return;
    final next = ids.toSet();
    if (next.length == _payjoinsUnderWay.length &&
        next.containsAll(_payjoinsUnderWay)) {
      return;
    }
    _payjoinsUnderWay = next;
    notifyListeners();
  }

  /// The active wallet's payjoin receive sessions still under way (a link
  /// out, a payment arriving): the dot beside Receive. Kept current by the
  /// receiver that drives them (`PayjoinReceiver`).
  Set<String> _payjoinReceivesUnderWay = const {};
  bool get payjoinReceiveUnderWay => _payjoinReceivesUnderWay.isNotEmpty;

  void setPayjoinReceivesUnderWay(String walletId, Iterable<String> ids) {
    if (walletId != _activeWalletId) return;
    final next = ids.toSet();
    if (next.length == _payjoinReceivesUnderWay.length &&
        next.containsAll(_payjoinReceivesUnderWay)) {
      return;
    }
    _payjoinReceivesUnderWay = next;
    notifyListeners();
  }

  Future<void> setLiquidDexEnabled(bool value) async {
    if (_liquidDexEnabled == value) return;
    _liquidDexEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kLiquidDexEnabled, value);
  }

  Future<void> setPegEnabled(bool value) async {
    if (_pegEnabled == value) return;
    _pegEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPegEnabled, value);
  }

  Future<void> setLoansEnabled(bool value) async {
    if (_loansEnabled == value) return;
    _loansEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kLoansEnabled, value);
  }

  Future<void> setPayjoinReceiveEnabled(bool value) async {
    if (_payjoinReceiveEnabled == value) return;
    _payjoinReceiveEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kPayjoinReceiveEnabled, value);
  }

  Future<void> loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _btcExplorerUrl = prefs.getString(_kBtcExplorer) ?? _kBtcExplorerDefault;
    _liquidExplorerUrl =
        prefs.getString(_kLiquidExplorer) ?? _kLiquidExplorerDefault;
    // One-time migration: earlier builds saved mainnet explorer URLs. This build
    // is testnet-locked, so rewrite the stale defaults to their testnet paths.
    if (const {
      'https://mempool.space',
      'https://mempool.space/',
      'https://mempool.space/testnet',
      'https://mempool.space/testnet/',
    }.contains(_btcExplorerUrl)) {
      _btcExplorerUrl = _kBtcExplorerDefault;
      await prefs.setString(_kBtcExplorer, _btcExplorerUrl);
    }
    if (_liquidExplorerUrl == 'https://blockstream.info/liquid') {
      _liquidExplorerUrl = _kLiquidExplorerDefault;
      await prefs.setString(_kLiquidExplorer, _liquidExplorerUrl);
    }
    _filters = prefs.getBool(_kFilters) ?? false;

    _startTor =
        prefs.getBool('pref_start_tor') ??
        prefs.getBool('tor_on_startup') ??
        false;
    _autoSync = prefs.getBool(_kAutoSync) ?? false;
    _reduceEffects = prefs.getBool(_kReduceEffects) ?? false;
    _firstRunSeen = prefs.getBool(_kFirstRunSeen) ?? false;
    _fiatCurrency = prefs.getString(_kFiatCurrency) ?? 'USD';
    _bitcoinUnit = prefs.getString(_kBitcoinUnit) ?? 'btc';
    _balancesHidden = prefs.getBool(_kBalancesHidden) ?? false;
    _developer = prefs.getBool(_kDeveloper) ?? false;
    final saved = prefs.getStringList(_kNodes);
    if (_developer && saved != null && saved.length == 3) _nodes = saved;
    _liquidDexEnabled = prefs.getBool(_kLiquidDexEnabled) ?? false;
    _pegEnabled = prefs.getBool(_kPegEnabled) ?? false;
    _loansEnabled = prefs.getBool(_kLoansEnabled) ?? false;
    _payjoinReceiveEnabled = prefs.getBool(_kPayjoinReceiveEnabled) ?? false;
    _payjoinEnabled = prefs.getBool(_kPayjoinEnabled) ?? true;
    // Keep the price feed aligned with the saved currency.
    PriceService.instance.setCurrency(_fiatCurrency);
    notifyListeners();
  }

  Future<void> setFiatCurrency(String code) async {
    if (_fiatCurrency == code) return;
    _fiatCurrency = code;
    PriceService.instance.setCurrency(code);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFiatCurrency, code);
  }

  Future<void> setBitcoinUnit(String unit) async {
    if (_bitcoinUnit == unit) return;
    _bitcoinUnit = unit;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kBitcoinUnit, unit);
  }

  Future<void> setAutoSync(bool value) async {
    _autoSync = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoSync, value);
  }

  Future<void> setBtcExplorerUrl(String url) async {
    _btcExplorerUrl = url;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kBtcExplorer, url);
  }

  Future<void> setLiquidExplorerUrl(String url) async {
    _liquidExplorerUrl = url;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLiquidExplorer, url);
  }

  void setThemeMode(ThemeMode mode) {
    _themeMode = mode;
    notifyListeners();
  }

  void toggleTheme() {
    _themeMode = _themeMode == ThemeMode.dark
        ? ThemeMode.light
        : ThemeMode.dark;
    notifyListeners();
  }

  void setActiveWallet(
    String? id, {
    String? name,
    String? type,
    bool hwWatchOnly = false,
    bool liquid = false,
    bool bitcoin = true,
  }) {
    if (_activeWalletId != id) {
      _syncState = SyncState.idle;
      _syncDetail = null;
      cachedDashboard = null;
      cachedTransactions = null;
      _payjoinsUnderWay = const {};
      _payjoinReceivesUnderWay = const {};
    }
    _activeWalletId = id;
    _activeWalletName = name;
    _activeWalletType = type;
    _hwWatchOnly = hwWatchOnly;
    _activeWalletLiquid = liquid;
    _activeWalletBitcoin = bitcoin;
    notifyListeners();
  }

  void setSyncState(SyncState state, {String? detail}) {
    _syncState = state;
    _syncDetail = detail;
    notifyListeners();
  }

  /// Digest the per-chain outcome map from [WalletBridge.syncWallet] —
  /// `{'btc': 'ok'|'skipped'|'error: …', 'liquid': …}` — into the footer
  /// state: synced only when every present chain is ok, warning when some
  /// (not all) failed, error when every attempted chain failed. Bumps the
  /// sync version either way so screens refresh. Shared by the shell footer
  /// and the post-broadcast background sync.
  void applySyncOutcomes(Map<String, String> outcomes) {
    final attempted = outcomes.entries
        .where((e) => e.value != 'skipped')
        .toList();
    final failed = attempted.where((e) => e.value != 'ok').toList();
    if (failed.isEmpty) {
      setSyncState(SyncState.synced);
    } else {
      final detail = failed
          .map((e) => '${_chainLabel(e.key)} sync failed')
          .join(', ');
      setSyncState(
        failed.length < attempted.length ? SyncState.warning : SyncState.error,
        detail: detail,
      );
    }
    bumpSync();
  }

  static String _chainLabel(String key) => switch (key) {
    'btc' => 'Bitcoin',
    'liquid' => 'Liquid',
    _ => key,
  };

  void bumpSync() {
    _syncVersion++;
    notifyListeners();
  }
}

/// The app state above [context], or null in a bare host without one (some
/// widget tests render shared widgets alone).
AppState? maybeAppState(BuildContext context) {
  try {
    return context.read<AppState>();
  } on ProviderNotFoundException {
    return null;
  }
}
