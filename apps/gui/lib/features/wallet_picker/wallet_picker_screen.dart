import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../app/routes.dart';
import '../../app/app_state.dart';
import '../../bridge/bridge_provider.dart';
import '../../services/wallet_customization_store.dart';
import '../../shared/relative_time.dart';
import '../../shared/widgets/asset_logo.dart';
import '../../shared/widgets/app_logo.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/signing_wallet_line.dart';
import '../../shared/widgets/wallet_ring.dart';
import '../hardware/ledger_connect_dialog.dart';
import '../send/models/payjoin.dart';
import '../vault/lock_action.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'entry_controls.dart';
import 'models/wallet_summary.dart';
import 'wallet_flags.dart';

// The app's entry once at least one wallet exists (design.md, "The
// moments"): a top bar with the product mark and, on a desktop, one card in
// two halves — the ring of the wallet under the cursor, and the register of
// the wallets.
//
// The ring says how that wallet's keys are held, in the wallet's own colour
// (the accent the app wears once it is open): one arc a key, the arcs a
// spend needs lit, a dashed ring for a wallet that only watches. Under it
// the wallet's name, its chains, its fingerprint, when it was last opened,
// and the screen's one filled control, Open, in the same colour. The
// register beside it is one row a wallet: a circle of the wallet's colour
// round the glyph of its kind, its name over how its keys are held, and the
// digit that opens it. The two ways to add a wallet are quiet buttons at
// the register's foot.
//
// The screen exists to get back into a wallet, and almost always the same
// one. So the cursor starts on the wallet opened last and Enter opens it;
// the arrows move the cursor, the pointer moves it too, and 1–9 open a row
// outright. The rows keep the order of their kinds, so a digit means the
// same wallet every day.
//
// Opening is the screen's one moment: a stroke runs round the ring while
// the wallet is made ready, the ring closes once, and the wallet's first
// page comes in already wearing its colour.
//
// A phone has no room for the two halves: it keeps the title, the two
// buttons and the wallets as rows, each with the same circle round its
// glyph, which runs and closes when the row is opened.

/// Widest the page's column grows before it stops and centres.
const double _columnMax = 960;

/// The keys that open the first nine rows.
const List<LogicalKeyboardKey> _digitKeys = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];

/// The order rows are laid in: wallets that sign here first, then the ones
/// that sign elsewhere, then the ones that only watch. The engine's own order
/// is kept inside each kind.
int _kindRank(WalletSummary w) {
  if (w.isAirgapWallet) return 3;
  if (w.isViewOnlyWallet) return 4;
  if (w.type == WalletType.multisig) return 1;
  if (w.isHardwareWallet) return 2;
  if (w.type == WalletType.watchOnly || w.isWatchOnly) return 4;
  return 0;
}

class WalletPickerScreen extends StatefulWidget {
  const WalletPickerScreen({super.key});

  /// The ring's half of the desktop's card: the wallet under the cursor.
  static const detailKey = Key('wallet-detail');

  /// The register's half: one row a wallet.
  static const registerKey = Key('wallet-register');

  @override
  State<WalletPickerScreen> createState() => _WalletPickerScreenState();
}

class _WalletPickerScreenState extends State<WalletPickerScreen>
    with TickerProviderStateMixin {
  final _bridge = walletBridge;

  /// The wallets come in once, one after the other, when the list is read.
  late final AnimationController _arrive = AnimationController(
    vsync: this,
    duration: _arrival,
  );

  /// The ring closing on the wallet being opened: the page is left when it
  /// has closed.
  late final AnimationController _ceremony = AnimationController(
    vsync: this,
    duration: WalletRing.close,
  );

  /// An opening is under way, its dialogs included: a second Enter does not
  /// start another.
  bool _busy = false;

  /// The wallet being opened, from the moment nothing can stop it (password
  /// given, device chosen) until the page is left.
  String? _openingId;
  final _searchController = TextEditingController();
  List<WalletSummary> _wallets = [];

  /// What this device keeps about each wallet (name, colour, lock, when it
  /// was last opened), read once with the list so the rows draw whole.
  Map<String, WalletCustomization> _customs = {};
  bool _loading = true;
  String? _error;
  String _query = '';

  /// The row the keyboard is on, as an index into [_filtered]. It starts on
  /// the wallet opened last.
  int _cursor = 0;

  /// The cursor was last moved by the keyboard, not the pointer: only then
  /// does a long register scroll to keep it in view. (A register that
  /// scrolled under a resting pointer would move the cursor again, and run.)
  bool _cursorByKeys = true;

  /// Storage is open — the header offers to lock it. Never guessed: no
  /// status, no button.
  bool _vaultUnlocked = false;

  @override
  void initState() {
    super.initState();
    _load();
    _refreshVault();
  }

  Future<void> _refreshVault() async {
    try {
      final v = await _bridge.vaultStatus();
      if (mounted) {
        setState(() => _vaultUnlocked = v.initialized && v.unlocked);
      }
    } catch (_) {
      if (mounted) setState(() => _vaultUnlocked = false);
    }
  }

  Future<void> _lock() async {
    await lockVaultAndPrompt(
      context,
      onUnlocked: () {
        if (mounted) _refreshVault();
      },
    );
    if (mounted) _refreshVault();
  }

  Future<void> _load() async {
    // This is the app's entry screen: a bridge failure here (instance lock
    // held, unreadable registry) must surface its message, not spin forever.
    final List<WalletSummary> wallets;
    try {
      wallets = await _bridge.listWallets();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
      return;
    }
    // The password gates name their wallet from what was read here.
    KnownWallets.remember(wallets);
    if (!mounted) return;
    // Entry screen always shows the brand accent, not the last wallet's tint.
    context.read<AppState>().setAccent(null);
    if (wallets.isEmpty) {
      context.go(AppRoutes.welcome);
      return;
    }
    final customs = <String, WalletCustomization>{};
    for (final w in wallets) {
      customs[w.id] = await WalletCustomizationStore.instance.load(w.id);
    }
    if (!mounted) return;
    setState(() {
      _wallets = wallets;
      _customs = customs;
      _loading = false;
      _error = null;
      _cursor = _lastOpenedIndex();
    });
    if (AppMotion.reduced(context)) {
      _arrive.value = 1;
    } else {
      _arrive.forward(from: 0);
    }
  }

  /// Where the wallet opened most recently sits in [_filtered]; the first
  /// row when none was ever opened from here.
  int _lastOpenedIndex() {
    final shown = _filtered;
    var best = 0;
    var bestAt = 0;
    for (var i = 0; i < shown.length; i++) {
      final at = _customs[shown[i].id]?.lastOpenedAt ?? 0;
      if (at > bestAt) {
        bestAt = at;
        best = i;
      }
    }
    return best;
  }

  void _moveCursor(int by) {
    final n = _filtered.length;
    if (n == 0 || _openingId != null) return;
    setState(() {
      _cursor = (_cursor + by).clamp(0, n - 1);
      _cursorByKeys = true;
    });
  }

  void _openCursor() {
    final shown = _filtered;
    if (_loading || _error != null || shown.isEmpty) return;
    _openWallet(shown[_cursor.clamp(0, shown.length - 1)]);
  }

  List<WalletSummary> get _filtered {
    final shown = [
      for (final w in _wallets)
        if (w.name.toLowerCase().contains(_query.toLowerCase())) w,
    ];
    // Stable: equal ranks keep the order the engine listed them in.
    final order = {for (var i = 0; i < shown.length; i++) shown[i].id: i};
    shown.sort((a, b) {
      final byKind = _kindRank(a).compareTo(_kindRank(b));
      return byKind != 0 ? byKind : order[a.id]!.compareTo(order[b.id]!);
    });
    return shown;
  }

  @override
  void dispose() {
    _arrive.dispose();
    _ceremony.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    // Search only earns its place once the list is long enough that
    // scanning it by eye stops working.
    final showSearch = _wallets.length > 6;
    final numbered = !showSearch && !AppLayout.isPhone(context);
    final phone = AppLayout.isPhone(context);
    final pad = AppSpacing.pagePadding(context);

    final Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = _LoadError(
        message: _error!,
        onRetry: () {
          setState(() {
            _loading = true;
            _error = null;
          });
          _load();
        },
      );
    } else if (_filtered.isEmpty) {
      body = _NoMatches(query: _query);
    } else {
      final shown = _filtered;
      final cursor = _cursor.clamp(0, shown.length - 1);
      // The pointer moves the cursor, until a wallet is on its way open.
      void onCursor(int i) {
        if (i == _cursor || _openingId != null) return;
        setState(() {
          _cursor = i;
          _cursorByKeys = false;
        });
      }

      body = phone
          ? _PhoneRegister(
              wallets: shown,
              customs: _customs,
              openingId: _openingId,
              ceremony: _ceremony,
              arrive: _arrive,
              onOpen: _openWallet,
            )
          : _WalletBoard(
              wallets: shown,
              customs: _customs,
              cursor: cursor,
              follow: _cursorByKeys,
              numbered: numbered,
              openingId: _openingId,
              ceremony: _ceremony,
              arrive: _arrive,
              onCursor: onCursor,
              onOpen: _openWallet,
            );
    }

    // The arrows move the cursor and Enter opens the row it is on. 1–9 open
    // the row that carries the number — only while there is no search field
    // on the page: a digit typed there is part of a name.
    final shown = _filtered;
    final listed = !_loading && _error == null && shown.isNotEmpty;
    // While a wallet is on its way open the keys are spoken for.
    final ready = listed && _openingId == null;
    final shortcuts = <ShortcutActivator, VoidCallback>{
      if (ready && !phone) ...{
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _moveCursor(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _moveCursor(-1),
        const SingleActivator(LogicalKeyboardKey.enter): _openCursor,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _openCursor,
      },
      if (numbered && ready)
        for (var i = 0; i < shown.length && i < _digitKeys.length; i++)
          SingleActivator(_digitKeys[i]): () => _openWallet(shown[i]),
    };

    final search = TextField(
      controller: _searchController,
      decoration: const InputDecoration(
        hintText: 'Search',
        prefixIcon: Icon(Icons.search_outlined, size: AppSpacing.icon),
      ),
      onChanged: (v) => setState(() {
        _query = v;
        _cursor = 0;
      }),
      onSubmitted: (_) => _openCursor(),
    );

    return Scaffold(
      backgroundColor: s.canvas,
      body: SafeArea(
        child: CallbackShortcuts(
          bindings: shortcuts,
          child: Focus(
            autofocus: true,
            child: LayoutBuilder(
              builder: (context, viewport) => SingleChildScrollView(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: _columnMax,
                      minHeight: viewport.maxHeight,
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        pad,
                        phone ? AppSpacing.sm : AppSpacing.xl,
                        pad,
                        phone ? AppSpacing.lg : AppSpacing.xl,
                      ),
                      // Intrinsic height lets the two spacers share whatever
                      // the window has left: the card rides in the upper
                      // middle on a tall window and the page simply scrolls
                      // on a short one.
                      child: IntrinsicHeight(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _TopBar(
                              // Desktop only: on a phone the lock lives in
                              // Settings, next to the same switch that opens
                              // it.
                              onLock: _vaultUnlocked && !phone ? _lock : null,
                            ),
                            if (phone) ...[
                              const SizedBox(height: AppSpacing.xl),
                              _PhoneHeader(
                                count: _loading ? null : _wallets.length,
                              ),
                              if (showSearch) ...[
                                const SizedBox(height: AppSpacing.xl),
                                search,
                              ],
                              const SizedBox(height: AppSpacing.lg),
                              body,
                              const SizedBox(height: AppSpacing.xl),
                            ] else ...[
                              const SizedBox(height: AppSpacing.xxl),
                              const Spacer(flex: 2),
                              if (showSearch) ...[
                                search,
                                const SizedBox(height: AppSpacing.lg),
                              ],
                              body,
                              const SizedBox(height: AppSpacing.xxl),
                              const Spacer(flex: 5),
                            ],
                            _Footer(keys: listed && !phone, digits: numbered),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Opens [wallet], one opening at a time: a second Enter while the ring
  /// is closing must not enter the wallet twice.
  Future<void> _openWallet(WalletSummary wallet) async {
    if (_busy) return;
    _busy = true;
    var entered = false;
    try {
      entered = await _enter(wallet);
    } finally {
      _busy = false;
      // Backed out of, or the page was not left: the ring goes back to rest.
      if (!entered && mounted && _openingId != null) {
        _ceremony.value = 0;
        setState(() => _openingId = null);
      }
    }
  }

  /// The opening itself. True once the page has been left for the wallet.
  Future<bool> _enter(WalletSummary wallet) async {
    // Read again rather than trust the list: the password gate must be the
    // one on disk now.
    final custom = await WalletCustomizationStore.instance.load(wallet.id);
    if (!mounted) return false;

    if (custom.passwordHash != null) {
      final ok = await _showPasswordPrompt(custom.passwordHash!);
      if (!ok || !mounted) return false;
    }

    final displayName = custom.nameOverride ?? wallet.name;

    // Apply the wallet's personal accent across the whole app.
    if (mounted) {
      context.read<AppState>().setAccent(
        custom.accentColor != null ? Color(custom.accentColor!) : null,
      );
    }

    // For USB hardware wallets, ask intent first: connect the device now, or
    // open watch-only (balance + receive only). "Connect" runs the scan wizard.
    var hwWatchOnly = false;
    if (wallet.isHardwareWallet) {
      final choice = await showHwOpenChoiceDialog(
        context,
        walletName: displayName,
      );
      if (!mounted) return false;
      switch (choice) {
        case HwOpenChoice.cancelled:
          return false;
        case HwOpenChoice.watchOnly:
          hwWatchOnly = true;
        case HwOpenChoice.connect:
          final result = await showLedgerConnectDialog(
            context,
            expectedFingerprint: fingerprintFromTypeLabel(wallet.typeLabel),
          );
          if (!mounted) return false;
          switch (result) {
            case LedgerConnectResult.cancelled:
              return false;
            case LedgerConnectResult.watchOnly:
              hwWatchOnly = true;
            case LedgerConnectResult.connected:
              hwWatchOnly = false;
          }
      }
    }
    // From here the wallet opens, and its ring says so: the cursor is on
    // it and a stroke runs round the ring while the wallet is made ready.
    final at = _filtered.indexWhere((w) => w.id == wallet.id);
    _ceremony.value = 0;
    setState(() {
      _openingId = wallet.id;
      if (at >= 0) _cursor = at;
    });
    context.read<AppState>().setActiveWallet(
      wallet.id,
      name: displayName,
      type: wallet.displayType,
      hwWatchOnly: hwWatchOnly,
      liquid: wallet.liquidEnabled,
      bitcoin: wallet.bitcoinEnabled,
    );
    // The wallet shell this picker replaced leaves the tree only when the
    // picker's own page transition ends. Re-entering the shell before then
    // (a quick tap right after a wallet was closed — by a network switch,
    // a test-server join or leave, a lock) puts two shells in the tree at
    // once, and go_router keys each shell's navigator with the same
    // GlobalObjectKey: "Multiple widgets used the same GlobalKey". So a tap
    // that lands mid-transition waits for it to end.
    await _untilRouteSettled();
    if (!mounted) return false;
    // A payjoin left under way — the app closed mid-wait, or a second
    // signature still to make — is where the wallet opens: on it.
    final payjoin = await _openPayjoin(wallet.id);
    if (!mounted) return false;
    // The wallet is ready: the ring closes, once, and then the page is
    // left. Under reduced motion it is closed at once.
    _ceremony.duration = AppMotion.of(context, WalletRing.close);
    try {
      await _ceremony.forward(from: 0).orCancel;
    } on TickerCanceled {
      return false;
    }
    if (!mounted) return false;
    context.go(
      payjoin == null
          ? AppRoutes.dashboard
          : '${AppRoutes.send}?payjoin=$payjoin',
    );
    return true;
  }

  /// The newest payjoin of [walletId] still under way that the wallet opens
  /// on ([payjoinToOpenOn]), or null. Best
  /// effort: an engine without payjoin, or one that cannot answer now, opens
  /// the wallet as always. A watch-only wallet has none (it cannot sign).
  Future<String?> _openPayjoin(String walletId) async {
    final app = context.read<AppState>();
    if (app.isActiveWalletWatchOnly) return null;
    try {
      final sessions = await _bridge.payjoinList(walletId);
      // The dot beside Send, from the first frame of the wallet.
      app.setPayjoinsUnderWay(walletId, [
        for (final p in sessions)
          if (p.state.isOpen) p.id,
      ]);
      // One the user stopped and kept is not opened on: it waits for the
      // user's decision in Activity.
      return payjoinToOpenOn(sessions)?.id;
    } catch (_) {
      return null;
    }
  }

  Future<void> _untilRouteSettled() async {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.isCompleted) return;
    final settled = Completer<void>();
    void onStatus(AnimationStatus status) {
      if (status == AnimationStatus.completed && !settled.isCompleted) {
        settled.complete();
      }
    }

    animation.addStatusListener(onStatus);
    // A transition lasts a few hundred ms; never hang the tap on one that
    // does not report its end.
    await settled.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    animation.removeStatusListener(onStatus);
  }

  Future<bool> _showPasswordPrompt(String storedHash) async {
    return await showAppDialog<bool>(
          context,
          barrierDismissible: false,
          builder: (_) => _WalletPasswordDialog(storedHash: storedHash),
        ) ??
        false;
  }
}

// ── Top bar and header ────────────────────────────────────────────────────────

/// The product mark and its name, and the controls that exist before a
/// wallet is open: Tor, the theme and — past a hairline, apart from the
/// switches — the storage lock (when storage is open).
class _TopBar extends StatelessWidget {
  const _TopBar({required this.onLock});

  final VoidCallback? onLock;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final lock = onLock;
    return Row(
      children: [
        AppLogo(size: phone ? 32 : 44),
        SizedBox(width: phone ? AppSpacing.sm : AppSpacing.md),
        Expanded(
          child: Text(
            'Templar Wallet',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: (phone ? AppTypography.sectionTitle : AppTypography.brand)
                .copyWith(color: s.ink),
          ),
        ),
        const TorButton(),
        const SizedBox(width: AppSpacing.sm),
        const ThemeToggleButton(),
        if (lock != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: SizedBox(
              width: 1,
              height: AppSpacing.xl,
              child: ColoredBox(color: s.edgeStrong),
            ),
          ),
          EntryIconButton(
            icon: Icons.lock_outline,
            tooltip: 'Lock wallet storage',
            onPressed: lock,
          ),
        ],
      ],
    );
  }
}

/// A phone's head: "Wallets", how many there are, and the two ways to add
/// one as two halves under the title. (A desktop has no title — the card is
/// the page — and keeps the two at the register's foot.)
class _PhoneHeader extends StatelessWidget {
  const _PhoneHeader({required this.count});

  /// Null while the list is loading: no number is printed before it is known.
  final int? count;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final n = count;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Wallets',
          style: AppTypography.entryTitleOf(context).copyWith(color: s.ink),
        ),
        if (n != null && n > 0) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            n == 1 ? '1 wallet on this device' : '$n wallets on this device',
            style: AppTypography.bodyOf(
              context,
            ).copyWith(color: s.inkSecondary),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            Expanded(
              child: SecondaryButton(
                label: 'Restore',
                icon: Icons.settings_backup_restore_outlined,
                isFullWidth: true,
                large: true,
                onPressed: () => context.go(AppRoutes.importWallet),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: PrimaryButton(
                label: 'New wallet',
                icon: Icons.add,
                isFullWidth: true,
                large: true,
                onPressed: () => context.go(AppRoutes.walletType),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The foot of the entry screen: the test network every wallet here opens
/// on, as a switch ([NetworkButton]) — its dot is the testnet marker the
/// Dashboard carries — and, where there is a keyboard, the keys the register
/// answers to.
class _Footer extends StatelessWidget {
  const _Footer({required this.keys, required this.digits});

  /// The register is up and this is not a phone: print the keys.
  final bool keys;

  /// The rows are numbered (no search field is taking the digits).
  final bool digits;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final quiet = AppTypography.caption.copyWith(color: s.inkFaint);
    Widget hint(List<Widget> caps, String what) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final c in caps) ...[c, const SizedBox(width: AppSpacing.xs)],
        const SizedBox(width: AppSpacing.xs),
        Text(what, style: quiet),
      ],
    );
    return Row(
      children: [
        if (context.select<AppState, bool>((st) => st.developerMode))
          const NetworkButton(),
        const Spacer(),
        if (keys) ...[
          hint(const [
            _Keycap.icon(Icons.arrow_upward_outlined),
            _Keycap.icon(Icons.arrow_downward_outlined),
          ], 'choose'),
          const SizedBox(width: AppSpacing.xl),
          hint(const [_Keycap.icon(Icons.keyboard_return_outlined)], 'open'),
          if (digits) ...[
            const SizedBox(width: AppSpacing.xl),
            hint(const [_Keycap('1–9')], 'open by number'),
          ],
        ],
      ],
    );
  }
}

// ── Load failure ──────────────────────────────────────────────────────────────
// Startup errors ("Another Templar Wallet instance is already running…",
// "Wallet storage could not be read: …") are actionable sentences — show them
// in full so the user knows what to fix before retrying.

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.cardPadding),
          decoration: BoxDecoration(
            color: s.panel,
            borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
            border: Border.all(color: s.edge),
            boxShadow: s.panelShadow,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.error_outline,
                    size: AppSpacing.icon,
                    color: s.danger,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      'Could not load your wallets',
                      style: AppTypography.sectionTitle.copyWith(color: s.ink),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                message,
                style: AppTypography.body.copyWith(color: s.inkSecondary),
              ),
              const SizedBox(height: AppSpacing.lg),
              Align(
                alignment: Alignment.centerRight,
                child: PrimaryButton(
                  label: 'Retry',
                  isFullWidth: AppLayout.isPhone(context),
                  onPressed: onRetry,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── The card: the ring and the register ──────────────────────────────────────

/// The card's height on a desktop. The ring's half needs it, and it is six
/// rows of the register over its foot; past six the register scrolls inside
/// the card (and the page has a search field).
const double _boardHeight = 456;

/// The ring's half of the card.
const double _detailWidth = 320;

/// A row of the register on a desktop.
const double _rowHeight = 64;

/// How long the wallets take to come in, the last of them included.
const Duration _arrival = Duration(milliseconds: 600);

/// The colour a wallet was given in Settings, or the brand's: either way
/// the accent the app wears once that wallet is open.
Color _colourOf(WalletCustomization? custom) => custom?.accentColor != null
    ? Color(custom!.accentColor!)
    : AppColors.accentDefault;

/// The wallet opened most recently, if any was: it says so.
String? _lastOpenedId(
  List<WalletSummary> wallets,
  Map<String, WalletCustomization> customs,
) {
  String? lastId;
  var lastAt = 0;
  for (final w in wallets) {
    final at = customs[w.id]?.lastOpenedAt ?? 0;
    if (at > lastAt) {
      lastAt = at;
      lastId = w.id;
    }
  }
  return lastId;
}

/// One thing coming in with the list: it fades and rises a few pixels,
/// [order] steps after the first. All of them ride the screen's one arrival
/// animation, so none keeps a timer of its own.
class _Arrive extends StatelessWidget {
  const _Arrive({
    required this.animation,
    required this.order,
    required this.child,
  });

  final Animation<double> animation;
  final int order;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final start = math.min(order * 0.08, 0.4);
    final curve = Interval(start, start + 0.6, curve: AppMotion.settle);
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = curve.transform(animation.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * AppSpacing.sm),
            child: child,
          ),
        );
      },
    );
  }
}

/// What changes with the wallet under the cursor: the old words fade out,
/// then the new ones fade in — never one over the other.
class _Swap extends StatelessWidget {
  const _Swap({required this.id, required this.child});

  /// The wallet the words belong to.
  final String id;
  final Widget child;

  /// The second half of the switch: the first is the other side's.
  static const Curve _half = Interval(0.5, 1, curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.standard),
      switchInCurve: _half,
      switchOutCurve: _half,
      child: KeyedSubtree(key: ValueKey(id), child: child),
    );
  }
}

/// The desktop's card (design.md, "The moments"): the ring of the wallet
/// under the cursor in one half, the register of the wallets in the other.
class _WalletBoard extends StatelessWidget {
  const _WalletBoard({
    required this.wallets,
    required this.customs,
    required this.cursor,
    required this.follow,
    required this.numbered,
    required this.openingId,
    required this.ceremony,
    required this.arrive,
    required this.onCursor,
    required this.onOpen,
  });

  final List<WalletSummary> wallets;

  /// What this device knows about each wallet: its name override, its
  /// colour, its lock, when it was last opened.
  final Map<String, WalletCustomization> customs;

  /// The row the cursor is on: the ring is that wallet's, Enter opens it.
  final int cursor;

  /// The keyboard moved the cursor: a long register keeps it in view.
  final bool follow;

  /// The first nine rows carry the digit that opens them.
  final bool numbered;

  /// The wallet on its way open, if one is.
  final String? openingId;

  /// The ring closing on it.
  final Animation<double> ceremony;

  /// The list coming in.
  final Animation<double> arrive;

  /// The pointer moved onto a row: the cursor follows it.
  final ValueChanged<int> onCursor;
  final void Function(WalletSummary) onOpen;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final current = wallets[cursor];
    return _Arrive(
      animation: arrive,
      order: 0,
      child: Container(
        height: _boardHeight,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: s.panel,
          borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
          border: Border.all(color: s.edge),
          boxShadow: s.panelShadow,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _detailWidth,
              child: _WalletDetail(
                key: WalletPickerScreen.detailKey,
                wallet: current,
                custom: customs[current.id],
                lastOpened: current.id == _lastOpenedId(wallets, customs),
                opening: openingId == current.id,
                ceremony: ceremony,
                onOpen: () => onOpen(current),
              ),
            ),
            SizedBox(width: 1, child: ColoredBox(color: s.edge)),
            Expanded(
              child: _Register(
                key: WalletPickerScreen.registerKey,
                wallets: wallets,
                customs: customs,
                cursor: cursor,
                follow: follow,
                numbered: numbered,
                arrive: arrive,
                onCursor: onCursor,
                onOpen: onOpen,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The ring's half of the card: the wallet under the cursor. Its ring, its
/// name over how its keys are held, its chains and its fingerprint, when it
/// was last opened, and Open — the screen's one filled control, in the
/// wallet's own colour.
class _WalletDetail extends StatelessWidget {
  const _WalletDetail({
    super.key,
    required this.wallet,
    required this.custom,
    required this.lastOpened,
    required this.opening,
    required this.ceremony,
    required this.onOpen,
  });

  final WalletSummary wallet;
  final WalletCustomization? custom;

  /// The wallet opened most recently on this device.
  final bool lastOpened;

  /// This wallet is on its way open: a stroke runs round its ring, and
  /// [ceremony] closes it.
  final bool opening;
  final Animation<double> ceremony;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final w = wallet;
    final colour = _colourOf(custom);
    final ring = WalletFlags.ring(w);
    final words = WalletFlags.ringWords(w);
    final name = custom?.nameOverride ?? w.name;
    final locked = custom?.passwordHash != null;
    final fp = w.masterFingerprint;
    final opened = custom?.lastOpenedAt;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.xxl,
        AppSpacing.xl,
        AppSpacing.xl,
      ),
      child: Column(
        children: [
          Semantics(
            label: '${words.figure}, ${words.caption}',
            excludeSemantics: true,
            child: WalletRing(
              keys: ring.keys,
              quorum: ring.quorum,
              color: colour,
              working: opening,
              closing: opening ? ceremony : null,
              child: _Swap(
                id: w.id,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      words.figure,
                      style: AppTypography.balanceMedium.copyWith(color: s.ink),
                    ),
                    Text(
                      words.caption,
                      style: AppTypography.caption.copyWith(
                        color: s.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.cardPadding),
          _Swap(
            id: w.id,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.galleryTitle.copyWith(
                          color: s.ink,
                        ),
                      ),
                    ),
                    if (locked) ...[
                      const SizedBox(width: AppSpacing.sm),
                      const _LockGlyph(),
                    ],
                  ],
                ),
                Text(
                  WalletFlags.kindLabel(w),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(color: s.inkSecondary),
                ),
                const SizedBox(height: AppSpacing.lg),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ChainLogos(wallet: w),
                    if (fp != null && fp.isNotEmpty) ...[
                      const SizedBox(width: AppSpacing.lg),
                      Flexible(
                        child: _GlyphFact(
                          icon: Icons.fingerprint,
                          text: fp,
                          tooltip: 'Master key fingerprint',
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                // The line keeps its place for a wallet never opened here,
                // so the words above it do not move from wallet to wallet.
                Text(
                  opened == null
                      ? ''
                      : '${lastOpened ? 'Last opened' : 'Opened'} '
                            '${relativeTimeShort(DateTime.fromMillisecondsSinceEpoch(opened))}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(color: s.inkFaint),
                ),
              ],
            ),
          ),
          const Spacer(),
          // Open wears the colour of the wallet it opens, and settles from
          // one wallet's to the next's with the ring.
          TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: colour),
            duration: AppMotion.of(context, AppMotion.emphasized),
            curve: AppMotion.settle,
            builder: (context, tint, _) => PrimaryButton(
              label: 'Open',
              isFullWidth: true,
              large: true,
              tint: tint ?? colour,
              onPressed: onOpen,
            ),
          ),
        ],
      ),
    );
  }
}

/// A wallet that asks its own password before it opens.
class _LockGlyph extends StatelessWidget {
  const _LockGlyph();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Password protected',
      child: Icon(
        Icons.lock_outline,
        size: AppSpacing.iconSmall,
        color: AppScheme.of(context).inkFaint,
      ),
    );
  }
}

/// The register's half of the card: one row a wallet under a cursor that
/// glides from row to row, and at the foot the two ways to add a wallet.
class _Register extends StatefulWidget {
  const _Register({
    super.key,
    required this.wallets,
    required this.customs,
    required this.cursor,
    required this.follow,
    required this.numbered,
    required this.arrive,
    required this.onCursor,
    required this.onOpen,
  });

  final List<WalletSummary> wallets;
  final Map<String, WalletCustomization> customs;
  final int cursor;
  final bool follow;
  final bool numbered;
  final Animation<double> arrive;
  final ValueChanged<int> onCursor;
  final void Function(WalletSummary) onOpen;

  @override
  State<_Register> createState() => _RegisterState();
}

class _RegisterState extends State<_Register> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    // The wallet opened last may sit past the card's sixth row.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reveal(jump: true);
    });
  }

  @override
  void didUpdateWidget(_Register old) {
    super.didUpdateWidget(old);
    if (old.cursor != widget.cursor && widget.follow) _reveal();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Brings the row under the cursor inside the card, when the register is
  /// longer than it.
  void _reveal({bool jump = false}) {
    if (!_scroll.hasClients) return;
    final view = _scroll.position;
    final top = widget.cursor * _rowHeight;
    final bottom = top + _rowHeight + AppSpacing.sm * 2;
    final double target;
    if (top < view.pixels) {
      target = top;
    } else if (bottom > view.pixels + view.viewportDimension) {
      target = bottom - view.viewportDimension;
    } else {
      return;
    }
    final to = target.clamp(0.0, view.maxScrollExtent);
    if (jump || AppMotion.reduced(context)) {
      _scroll.jumpTo(to);
    } else {
      _scroll.animateTo(to, duration: AppMotion.quick, curve: AppMotion.settle);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final wallets = widget.wallets;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Stack(
              children: [
                // The cursor: one raised surface that glides from row to
                // row (a transform, so no row moves for it).
                Positioned(
                  left: AppSpacing.sm,
                  right: AppSpacing.sm,
                  top: 2,
                  height: _rowHeight - AppSpacing.xs,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: widget.cursor.toDouble()),
                    duration: AppMotion.of(context, AppMotion.quick),
                    curve: AppMotion.settle,
                    builder: (context, at, child) => Transform.translate(
                      offset: Offset(0, at * _rowHeight),
                      child: child,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: s.selected,
                        borderRadius: BorderRadius.circular(
                          AppSpacing.radiusMd,
                        ),
                      ),
                    ),
                  ),
                ),
                Column(
                  children: [
                    for (var i = 0; i < wallets.length; i++)
                      _Arrive(
                        animation: widget.arrive,
                        order: i + 1,
                        child: _RegisterRow(
                          key: ValueKey(wallets[i].id),
                          wallet: wallets[i],
                          custom: widget.customs[wallets[i].id],
                          current: i == widget.cursor,
                          shortcut: widget.numbered && i < _digitKeys.length
                              ? i + 1
                              : null,
                          onHover: () => widget.onCursor(i),
                          onTap: () => widget.onOpen(wallets[i]),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: 1, child: ColoredBox(color: s.edge)),
        Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Row(
            children: [
              GhostButton(
                label: 'New wallet',
                icon: Icons.add,
                onPressed: () => context.go(AppRoutes.walletType),
              ),
              const SizedBox(width: AppSpacing.xs),
              GhostButton(
                label: 'Restore',
                icon: Icons.settings_backup_restore_outlined,
                onPressed: () => context.go(AppRoutes.importWallet),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One wallet as a row of the desktop's register: a circle of the wallet's
/// own colour round the glyph of its kind, its name over how its keys are
/// held, and the key that opens it.
///
/// The row under the cursor stands on the cursor's raised surface and its
/// digit's circle is firmer; the pointer moves the cursor, so there is one
/// such row at a time and Enter always opens what is lit.
class _RegisterRow extends StatefulWidget {
  const _RegisterRow({
    super.key,
    required this.wallet,
    required this.custom,
    required this.current,
    required this.onHover,
    required this.onTap,
    this.shortcut,
  });

  final WalletSummary wallet;
  final WalletCustomization? custom;

  /// The cursor is on this row.
  final bool current;

  /// The digit that opens this row from the keyboard, printed in a circle.
  final int? shortcut;

  final VoidCallback onHover;
  final VoidCallback onTap;

  @override
  State<_RegisterRow> createState() => _RegisterRowState();
}

class _RegisterRowState extends State<_RegisterRow> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final w = widget.wallet;
    final custom = widget.custom;
    final name = custom?.nameOverride ?? w.name;
    final shortcut = widget.shortcut;

    final row = SizedBox(
      height: _rowHeight,
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.instant),
        curve: AppMotion.settle,
        margin: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 2,
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        decoration: BoxDecoration(
          color: _down ? s.pressed : s.pressed.withValues(alpha: 0),
          borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        ),
        child: Row(
          children: [
            WalletRing.mark(
              color: _colourOf(custom),
              child: Icon(
                WalletFlags.kindIcon(w),
                size: AppSpacing.navIcon,
                color: widget.current ? s.ink : s.inkSecondary,
              ),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.sectionTitle.copyWith(
                            color: s.ink,
                          ),
                        ),
                      ),
                      if (custom?.passwordHash != null) ...[
                        const SizedBox(width: AppSpacing.sm),
                        const _LockGlyph(),
                      ],
                    ],
                  ),
                  Text(
                    WalletFlags.kindLabel(w),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption.copyWith(
                      color: s.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (shortcut != null) ...[
              const SizedBox(width: AppSpacing.md),
              _ShortcutBadge(digit: shortcut, current: widget.current),
            ],
          ],
        ),
      ),
    );

    return Semantics(
      button: true,
      selected: widget.current,
      label: [name, WalletFlags.describe(w)].join(', '),
      excludeSemantics: true,
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => widget.onHover(),
        onHover: (_) {
          if (!widget.current) widget.onHover();
        },
        onExit: (_) {
          if (_down) setState(() => _down = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          child: row,
        ),
      ),
    );
  }
}

// ── The phone's register ─────────────────────────────────────────────────────

/// The mark that leads a phone's row.
const double _phoneMark = 44;

/// A phone's wallets: the rows of one card.
class _PhoneRegister extends StatelessWidget {
  const _PhoneRegister({
    required this.wallets,
    required this.customs,
    required this.openingId,
    required this.ceremony,
    required this.arrive,
    required this.onOpen,
  });

  final List<WalletSummary> wallets;
  final Map<String, WalletCustomization> customs;
  final String? openingId;
  final Animation<double> ceremony;
  final Animation<double> arrive;
  final void Function(WalletSummary) onOpen;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final lastId = _lastOpenedId(wallets, customs);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: s.panel,
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
        border: Border.all(color: s.edge),
        boxShadow: s.panelShadow,
      ),
      child: Column(
        children: [
          for (var i = 0; i < wallets.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                color: s.edge,
                indent: AppSpacing.md + _phoneMark + AppSpacing.md,
              ),
            _Arrive(
              animation: arrive,
              order: i,
              child: _PhoneRow(
                key: ValueKey(wallets[i].id),
                wallet: wallets[i],
                custom: customs[wallets[i].id],
                lastOpened: wallets[i].id == lastId,
                opening: wallets[i].id == openingId,
                ceremony: ceremony,
                onTap: () => onOpen(wallets[i]),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NoMatches extends StatelessWidget {
  const _NoMatches({required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Text(
      'No wallet matches “$query”',
      style: AppTypography.body.copyWith(color: s.inkSecondary),
    );
  }
}

/// The chains a wallet carries, as their logos alone; the names are in the
/// tooltips and the row's semantics.
class _ChainLogos extends StatelessWidget {
  const _ChainLogos({required this.wallet});

  final WalletSummary wallet;

  static const double _size = 24;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (wallet.bitcoinEnabled)
          const Tooltip(
            message: 'Bitcoin',
            child: AssetLogo(ticker: 'BTC', size: _size),
          ),
        if (wallet.bitcoinEnabled && wallet.liquidEnabled)
          const SizedBox(width: AppSpacing.sm),
        if (wallet.liquidEnabled)
          const Tooltip(
            message: 'Liquid',
            child: AssetLogo(ticker: 'LIQUID', size: _size),
          ),
      ],
    );
  }
}

/// A glyph and a short mono figure in the faint ink: the fingerprint, a
/// multisig's threshold.
class _GlyphFact extends StatelessWidget {
  const _GlyphFact({
    required this.icon,
    required this.text,
    required this.tooltip,
  });

  final IconData icon;
  final String text;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Tooltip(
      message: tooltip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppSpacing.icon, color: s.inkFaint),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.mono.copyWith(color: s.inkSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// The digit that opens a row, in a 32 px circle: firmer on the row under
/// the cursor.
class _ShortcutBadge extends StatelessWidget {
  const _ShortcutBadge({required this.digit, required this.current});

  final int digit;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Tooltip(
      message: 'Press $digit to open',
      child: AnimatedContainer(
        duration: AppMotion.of(context, AppMotion.instant),
        curve: AppMotion.settle,
        width: AppSpacing.xxl,
        height: AppSpacing.xxl,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: current ? s.panel : null,
          border: Border.all(color: current ? s.edgeStrong : s.edge),
        ),
        child: Text(
          '$digit',
          style: AppTypography.label.copyWith(
            fontSize: 15,
            color: current ? s.ink : s.inkSecondary,
          ),
        ),
      ),
    );
  }
}

/// A key as it is printed on the keyboard: a 24 px cap with a hairline,
/// holding the key's legend or — for Enter and the arrows, which no text
/// face is sure to carry — its glyph.
class _Keycap extends StatelessWidget {
  const _Keycap(String this.label) : icon = null;
  const _Keycap.icon(IconData this.icon) : label = null;

  final String? label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final ink = s.inkSecondary;
    return Container(
      constraints: const BoxConstraints(minWidth: AppSpacing.xl),
      height: AppSpacing.xl,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSpacing.radiusXs),
        border: Border.all(color: s.edgeStrong),
      ),
      child: icon != null
          ? Icon(icon, size: AppSpacing.md, color: ink)
          : Text(label!, style: AppTypography.monoSmall.copyWith(color: ink)),
    );
  }
}

/// One wallet as a row on a phone: a circle of the wallet's own colour
/// round the glyph of its kind, its name over how its keys are held and
/// when it was last opened, then its chains, a multisig's threshold and its
/// fingerprint on a line of their own. The whole row is one target; opened,
/// a stroke runs round its circle and closes it.
class _PhoneRow extends StatefulWidget {
  const _PhoneRow({
    super.key,
    required this.wallet,
    required this.custom,
    required this.lastOpened,
    required this.opening,
    required this.ceremony,
    required this.onTap,
  });

  final WalletSummary wallet;
  final WalletCustomization? custom;

  /// The wallet opened most recently on this device.
  final bool lastOpened;

  /// This wallet is on its way open.
  final bool opening;
  final Animation<double> ceremony;
  final VoidCallback onTap;

  @override
  State<_PhoneRow> createState() => _PhoneRowState();
}

class _PhoneRowState extends State<_PhoneRow> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final w = widget.wallet;
    final custom = widget.custom;
    final name = custom?.nameOverride ?? w.name;
    final fp = w.masterFingerprint;
    final opened = custom?.lastOpenedAt;

    final content = Row(
      children: [
        WalletRing.mark(
          color: _colourOf(custom),
          size: _phoneMark,
          working: widget.opening,
          closing: widget.opening ? widget.ceremony : null,
          child: Icon(
            WalletFlags.kindIcon(w),
            size: AppSpacing.navIcon,
            color: s.inkSecondary,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.galleryTitleOf(
                        context,
                      ).copyWith(color: s.ink),
                    ),
                  ),
                  if (custom?.passwordHash != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    const _LockGlyph(),
                  ],
                ],
              ),
              // How the keys are held, then when it was last opened: the
              // two facts that tell this wallet from the one beside it.
              Text(
                [
                  WalletFlags.kindLabel(w),
                  if (opened != null)
                    '${widget.lastOpened ? 'Last opened' : 'Opened'} '
                        '${relativeTimeShort(DateTime.fromMillisecondsSinceEpoch(opened))}',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.caption.copyWith(color: s.inkSecondary),
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  _ChainLogos(wallet: w),
                  if (w.requiredSigs != null && w.totalSigners != null) ...[
                    const SizedBox(width: AppSpacing.md),
                    _GlyphFact(
                      icon: Icons.key_outlined,
                      text: '${w.requiredSigs}-of-${w.totalSigners}',
                      tooltip:
                          '${w.requiredSigs} of ${w.totalSigners} keys sign a '
                          'spend',
                    ),
                  ],
                  const Spacer(),
                  if (fp != null && fp.isNotEmpty)
                    _GlyphFact(
                      icon: Icons.fingerprint,
                      text: fp,
                      tooltip: 'Master key fingerprint',
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Icon(
          Icons.arrow_forward_outlined,
          size: AppSpacing.navIcon,
          color: _down ? s.ink : s.inkFaint,
        ),
      ],
    );

    return Semantics(
      button: true,
      label: [
        name,
        WalletFlags.describe(w),
        if (widget.lastOpened) 'last opened',
      ].join(', '),
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.instant),
          curve: AppMotion.settle,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.lg,
          ),
          color: _down
              ? Color.alphaBlend(s.pressed, s.selected)
              : s.selected.withValues(alpha: 0),
          child: content,
        ),
      ),
    );
  }
}

class _WalletPasswordDialog extends StatefulWidget {
  const _WalletPasswordDialog({required this.storedHash});
  final String storedHash;

  @override
  State<_WalletPasswordDialog> createState() => _WalletPasswordDialogState();
}

class _WalletPasswordDialogState extends State<_WalletPasswordDialog> {
  final _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (WalletCustomizationStore.verifyPassword(
      _ctrl.text,
      widget.storedHash,
    )) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = 'Incorrect password');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return PromptDialog(
      title: 'Wallet locked',
      icon: Icons.lock_outline,
      actions: [
        GhostButton(
          label: 'Cancel',
          onPressed: () => Navigator.of(context).pop(false),
        ),
        PrimaryButton(label: 'Unlock', onPressed: _submit),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Enter the password to open this wallet',
            style: AppTypography.body.copyWith(color: s.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          PasswordField(
            controller: _ctrl,
            autofocus: true,
            errorText: _error,
            onSubmitted: _submit,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
        ],
      ),
    );
  }
}
