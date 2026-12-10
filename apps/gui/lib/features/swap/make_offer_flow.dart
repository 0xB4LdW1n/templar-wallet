// Maker side of a LiquiDEX v0 swap: pick ONE Liquid coin to offer (v0 always
// offers the whole coin), choose what you want in return, review, sign and
// publish the proposal.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../shared/asset_amount.dart';
import 'swap_screen.dart' show swapLegName;
import '../../app/app_state.dart';
import '../../app/shell.dart' show applyWalletSync;
import '../../bridge/bridge_provider.dart';
import '../../features/dashboard/models/dashboard_data.dart';
import '../../features/utxos/models/utxo.dart';
import '../../services/asset_registry_service.dart';
import '../../shared/widgets/asset_logo.dart';
import '../../shared/widgets/banners.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/cards.dart';
import '../../shared/widgets/code_box.dart';
import '../../shared/widgets/hybrid_kit.dart';
import '../../shared/widgets/step_flow_scaffold.dart';
import '../../shared/widgets/step_header.dart' show StepHeaderVariant;
import '../../services/price_service.dart';
import '../liquid/form_parts.dart';
import 'rate.dart';
import '../../shared/widgets/utxo_views.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'models/swap_offer.dart';
import 'swap_gate.dart';
import 'order_book_admin.dart';
import 'publish_error.dart';
import 'take_flow.dart' show swapError;
import '../../shared/widgets/app_dialog.dart';

/// Push the make-offer wizard. Resolves to the created [MyOffer], or null
/// when the user backed out.
Future<MyOffer?> openMakeOfferFlow(BuildContext context) {
  // Root navigator on a phone: the wizard must cover the shell (header and
  // tab bar), not render inside the shell's page slot.
  return Navigator.of(
    context,
    rootNavigator: AppLayout.isPhone(context),
  ).push<MyOffer>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const MakeOfferFlowScreen(),
    ),
  );
}

class MakeOfferFlowScreen extends StatefulWidget {
  const MakeOfferFlowScreen({super.key});

  @override
  State<MakeOfferFlowScreen> createState() => _MakeOfferFlowScreenState();
}

class _MakeOfferFlowScreenState extends State<MakeOfferFlowScreen> {
  final _bridge = walletBridge;

  /// 0 = Offer (pick coin), 1 = Want, 2 = Review & publish.
  int _step = 0;
  String? _error;

  // Step 1: offer.
  List<Utxo> _utxos = [];
  bool _loadingUtxos = true;
  bool _exactCoinOpen = false;
  final _exactAmountCtrl = TextEditingController();
  String? _exactAssetId;
  bool _preparing = false;

  /// Set after `swap_make_prepare` broadcast, cleared once coins reload.
  bool _coinCreated = false;

  // Step 2: want.
  List<AssetBalance> _assets = [];
  String? _wantAssetId;
  final _customAssetCtrl = TextEditingController();
  final _wantAmountCtrl = TextEditingController();
  static const _customAssetKey = '__custom__';

  // Step 3: publish.
  bool _publishing = false;

  String? get _walletId => context.read<AppState>().activeWalletId;

  @override
  void initState() {
    super.initState();
    _loadUtxos();
    _loadAssets();
  }

  @override
  void dispose() {
    _exactAmountCtrl.dispose();
    _customAssetCtrl.dispose();
    _wantAmountCtrl.dispose();
    super.dispose();
  }

  // ── data ────────────────────────────────────────────────────────────────────

  Future<void> _loadUtxos() async {
    final walletId = _walletId;
    if (walletId == null) return;
    setState(() => _loadingUtxos = true);
    try {
      final all = await _bridge.listUtxos(walletId, 'Liquid');
      // Spendable coins, including unconfirmed ones — the "create exact coin"
      // self-send lands as unconfirmed and must show up here right away (LWK
      // can spend unconfirmed outputs).
      final spendable = all
          .where(
            (u) =>
                u.state == UtxoState.available ||
                u.state == UtxoState.dusty ||
                u.state == UtxoState.unconfirmed,
          )
          .toList();
      if (!mounted) return;
      setState(() {
        _utxos = spendable;
        _loadingUtxos = false;
        _coinCreated = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingUtxos = false;
        _error = swapError(e);
      });
    }
  }

  Future<void> _loadAssets() async {
    final walletId = _walletId;
    if (walletId == null) return;
    try {
      final data = await _bridge.getWalletSummary(walletId);
      if (!mounted) return;
      setState(() {
        // Liquid assets only — LBTC first, then tokens.
        _assets = [
          ...data.assets.where((a) => a.ticker == 'LBTC'),
          ...data.assets.where((a) => a.ticker != 'BTC' && a.ticker != 'LBTC'),
        ];
      });
    } catch (_) {
      // Free-form asset id entry still works without the summary.
    }
  }

  // ── derived ─────────────────────────────────────────────────────────────────

  Utxo? get _selectedUtxo => _utxos.where((u) => u.isSelected).firstOrNull;

  bool get _wantIsCustom => _wantAssetId == _customAssetKey;

  AssetBalance? get _wantAsset => _wantIsCustom
      ? null
      : _assets.where((a) => a.assetId == _wantAssetId).firstOrNull;

  String get _wantAssetIdResolved =>
      _wantIsCustom ? _customAssetCtrl.text.trim() : (_wantAssetId ?? '');

  String get _wantTicker {
    final a = _wantAsset;
    if (a == null) return 'units';
    return a.ticker == 'LBTC'
        ? 'LBTC'
        : AssetRegistryService.instance.displayTicker(a);
  }

  bool get _wantIsLbtc => _wantAsset?.ticker == 'LBTC';

  /// The asset's own units when the engine knows its precision (LBTC: 8;
  /// a token: what its issuer chose, `TMPL` 2); base units, labelled, for
  /// an asset id typed by hand or one of unknown precision.
  AssetAmountField get _wantField => AssetAmountField(
    precision: _wantIsLbtc ? 8 : _wantAsset?.precision,
    unit: _wantTicker,
  );

  int? get _wantAmountSats {
    final v = _wantField.parse(_wantAmountCtrl.text).baseUnits;
    return v == null || v <= 0 ? null : v;
  }

  String get _wantAmountDisplay => _wantField.format(_wantAmountSats ?? 0);

  /// The asset chosen for an exact coin, and its amount field.
  AssetBalance? get _exactAsset =>
      _assets.where((a) => a.assetId == _exactAssetId).firstOrNull;

  AssetAmountField get _exactField {
    final a = _exactAsset;
    final isLbtc = a?.ticker == 'LBTC';
    return AssetAmountField(
      precision: isLbtc ? 8 : a?.precision,
      unit: a == null
          ? ''
          : (isLbtc ? 'LBTC' : AssetRegistryService.instance.displayTicker(a)),
    );
  }

  bool get _canContinue => switch (_step) {
    0 => _selectedUtxo != null,
    1 => _wantAssetIdResolved.length == 64 && _wantAmountSats != null,
    _ => !_publishing,
  };

  // ── actions ─────────────────────────────────────────────────────────────────

  void _toggleUtxo(int i) {
    setState(() {
      final turnOn = !_utxos[i].isSelected;
      // Single-select: the v0 proposal spends exactly one coin.
      for (var n = 0; n < _utxos.length; n++) {
        _utxos[n] = _utxos[n].copyWith(isSelected: n == i && turnOn);
      }
    });
  }

  Future<void> _createExactCoin() async {
    final walletId = _walletId;
    final assetId = _exactAssetId;
    if (walletId == null || assetId == null) return;
    final parsed = _exactField.parse(_exactAmountCtrl.text);
    final sats = parsed.baseUnits;
    if (parsed.error != null || sats == null || sats <= 0) {
      setState(
        () => _error = parsed.error != null
            ? '${parsed.error}.'
            : 'Enter a valid amount for the new coin.',
      );
      return;
    }
    if (!await confirmSwapSignature(
          context,
          'a payment to yourself of ${_exactField.format(sats)} '
          '(${AssetAmount.baseUnitsText(sats)})',
        ) ||
        !mounted) {
      return;
    }

    setState(() {
      _preparing = true;
      _error = null;
    });
    try {
      await _bridge.swapMakePrepare(walletId, assetId, sats);
      if (!mounted) return;
      setState(() {
        _preparing = false;
        _coinCreated = true;
        _exactCoinOpen = false;
        _exactAmountCtrl.clear();
      });
      // The new coin only appears after a sync — run it now so the picker
      // refreshes without the user leaving the wizard.
      final appState = context.read<AppState>();
      appState.setSyncState(SyncState.syncing);
      try {
        final outcomes = await _bridge.syncWallet(walletId);
        await applyWalletSync(appState, _bridge, walletId, outcomes);
      } catch (e) {
        debugPrint('[swap] post-prepare sync failed: $e');
        appState.setSyncState(SyncState.error);
        appState.bumpSync();
      }
      if (mounted) await _loadUtxos();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _preparing = false;
        _error = swapError(e);
      });
    }
  }

  Future<void> _publish() async {
    final walletId = _walletId;
    final utxo = _selectedUtxo;
    final wantAssetId = _wantAssetIdResolved;
    final wantSats = _wantAmountSats;
    if (walletId == null || utxo == null || wantSats == null) return;
    if (!await confirmSwapSignature(context, 'the offer') || !mounted) return;

    setState(() {
      _publishing = true;
      _error = null;
    });
    try {
      final offer = await _bridge.swapMake(
        walletId,
        utxo.outpoint,
        wantAssetId,
        wantSats,
      );
      if (!mounted) return;
      setState(() => _publishing = false);
      await showAppDialog<void>(
        context,
        barrierDismissible: false,
        builder: (_) => _OfferCreatedDialog(offer: offer),
      );
      if (mounted) Navigator.of(context).pop(offer);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _publishing = false;
        _error = swapError(e);
      });
    }
  }

  // ── build ───────────────────────────────────────────────────────────────────

  // One question per step.
  static const _titles = [
    'Which coin do you offer?',
    'What do you want in return?',
    'Review and sign the offer',
  ];
  static const _subtitles = [
    'The taker receives the whole coin',
    'An asset this wallet knows, or any asset id',
    'Signing creates the proposal you share',
  ];

  @override
  Widget build(BuildContext context) {
    return StepFlowScaffold(
      currentStep: _step + 1,
      totalSteps: 3,
      title: _titles[_step],
      subtitle: _subtitles[_step],
      headerVariants: [
        for (var i = 0; i < _titles.length; i++)
          StepHeaderVariant(_titles[i], _subtitles[i]),
      ],
      onBack: _step == 0
          ? null
          : () => setState(() {
              _step -= 1;
              _error = null;
            }),
      onCancel: _publishing ? null : () => Navigator.of(context).pop(),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...switch (_step) {
            0 => _offerStep(),
            1 => _wantStep(),
            _ => _reviewStep(),
          },
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.lg),
            DangerBanner(message: _error!),
          ],
        ],
      ),
      actions: Row(
        children: [
          GhostButton(
            label: 'Cancel',
            onPressed: _publishing ? null : () => Navigator.of(context).pop(),
          ),
          const Spacer(),
          if (_step < 2)
            PrimaryButton(
              label: 'Continue',
              icon: Icons.arrow_forward,
              onPressed: _canContinue
                  ? () => setState(() {
                      _step += 1;
                      _error = null;
                    })
                  : null,
            )
          else
            PrimaryButton(
              label: _publishing ? 'Signing…' : 'Sign and create offer',
              icon: Icons.storefront_outlined,
              onPressed: _canContinue ? _publish : null,
            ),
        ],
      ),
    );
  }

  // ── Step 1: offer ───────────────────────────────────────────────────────────

  List<Widget> _offerStep() {
    final s = AppScheme.of(context);
    return [
      const InfoBanner(
        message:
            'LiquiDEX v0 offers the whole coin — the selected UTXO\'s '
            'full amount is what the taker receives. Pick exactly one coin.',
      ),
      const SizedBox(height: AppSpacing.lg),
      FormCard(
        title: 'Your Liquid coins',
        subtitle: 'Tap the coin to offer',
        child: _loadingUtxos
            ? const Padding(
                padding: EdgeInsets.all(AppSpacing.xl),
                child: Center(child: CircularProgressIndicator()),
              )
            : _utxos.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  'No spendable Liquid coins found',
                  style: AppTypography.caption.copyWith(color: s.inkSecondary),
                ),
              )
            // Pending stays pickable here: LWK spends unconfirmed
            // outputs, and the exact coin just created is one.
            : UtxoPicker(
                utxos: _utxos,
                onToggle: _toggleUtxo,
                allowPending: true,
              ),
      ),
      if (_coinCreated) ...[
        const SizedBox(height: AppSpacing.md),
        const InfoBanner(
          message:
              'Coin created — once the sync finishes it appears above; '
              'pick it to offer the exact amount.',
        ),
      ],
      const SizedBox(height: AppSpacing.lg),
      // Escape hatch: v0 cannot offer part of a coin, so mint an exact one.
      Row(
        children: [
          Expanded(
            child: Text(
              'Want to offer a different amount than any coin you hold?',
              style: AppTypography.caption.copyWith(color: s.inkSecondary),
            ),
          ),
          GhostButton(
            label: _exactCoinOpen ? 'Hide' : 'Create exact coin',
            icon: Icons.call_split,
            onPressed: _preparing
                ? null
                : () => setState(() => _exactCoinOpen = !_exactCoinOpen),
          ),
        ],
      ),
      if (_exactCoinOpen) ...[
        const SizedBox(height: AppSpacing.sm),
        FormCard(
          title: 'Create exact coin',
          subtitle:
              'A self-send that splits off a coin of exactly this '
              'amount (a small network fee applies)',
          child: Column(
            children: [
              FieldBlock(
                label: 'Asset',
                child: DropdownButtonFormField<String>(
                  initialValue: _exactAssetId,
                  isExpanded: true,
                  items: [
                    for (final a in _assets)
                      DropdownMenuItem(
                        value: a.assetId,
                        child: _assetItem(a, showBalance: true),
                      ),
                  ],
                  onChanged: (id) => setState(() => _exactAssetId = id),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              FieldBlock(
                label: 'Amount',
                help: _exactAssetId == null
                    ? null
                    : _exactField.help(_exactAmountCtrl.text),
                child: TextField(
                  key: const Key('exact-coin-amount'),
                  controller: _exactAmountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: AppTypography.numeric,
                  decoration: InputDecoration(
                    hintText: _exactField.fieldText(0),
                    suffixText: _exactField.inBaseUnits
                        ? null
                        : _exactField.unit,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Align(
                alignment: Alignment.centerRight,
                // The step's one filled control is "Continue"; this is a side
                // errand inside it.
                child: SecondaryButton(
                  label: _preparing ? 'Creating…' : 'Create coin',
                  icon: Icons.add_circle_outline,
                  onPressed:
                      (_exactAssetId != null &&
                          _exactAmountCtrl.text.trim().isNotEmpty &&
                          !_preparing)
                      ? _createExactCoin
                      : null,
                ),
              ),
            ],
          ),
        ),
      ],
    ];
  }

  // ── Step 2: want ────────────────────────────────────────────────────────────

  List<Widget> _wantStep() {
    final s = AppScheme.of(context);
    final sats = _wantAmountSats;
    // L-BTC has a price; a token's amount has no fiat echo rather than a
    // made-up one.
    final fiat = _wantIsLbtc && sats != null
        ? PriceService.instance.fiatDisplay(sats)
        : null;
    return [
      FieldBlock(
        label: 'Asset',
        child: DropdownButtonFormField<String>(
          initialValue: _wantAssetId,
          isExpanded: true,
          items: [
            for (final a in _assets)
              DropdownMenuItem(value: a.assetId, child: _assetItem(a)),
            DropdownMenuItem(
              value: _customAssetKey,
              child: Row(
                children: [
                  Icon(
                    Icons.edit_outlined,
                    size: AppSpacing.iconSmall,
                    color: s.inkSecondary,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  const Text('Other asset id'),
                ],
              ),
            ),
          ],
          onChanged: (id) => setState(() {
            _wantAssetId = id;
            _wantAmountCtrl.clear();
          }),
        ),
      ),
      if (_wantIsCustom) ...[
        const SizedBox(height: AppSpacing.lg),
        FieldBlock(
          label: 'Asset id',
          help: '64 hex characters',
          child: TextField(
            controller: _customAssetCtrl,
            style: AppTypography.mono,
            onChanged: (_) => setState(() {}),
          ),
        ),
      ],
      const SizedBox(height: AppSpacing.lg),
      FieldBlock(
        label: 'Amount',
        help: (_wantIsLbtc && fiat != null)
            ? fiat
            : _wantField.help(_wantAmountCtrl.text),
        child: TextField(
          key: const Key('want-amount'),
          controller: _wantAmountCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: AppTypography.numeric,
          decoration: InputDecoration(
            hintText: _wantField.fieldText(0),
            suffixText: _wantField.inBaseUnits ? null : _wantTicker,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      if (_wantAssetIdResolved.isNotEmpty &&
          _wantAssetIdResolved.length != 64) ...[
        const SizedBox(height: AppSpacing.lg),
        const WarningBanner(
          message: 'A Liquid asset id is 64 hex characters — check the id',
        ),
      ],
    ];
  }

  /// An asset in a picker: its glyph, its ticker and, where it helps, the
  /// balance in the faint ink.
  Widget _assetItem(AssetBalance a, {bool showBalance = false}) {
    final s = AppScheme.of(context);
    return Row(
      children: [
        AssetLogo(ticker: a.ticker, size: AppSpacing.icon),
        const SizedBox(width: AppSpacing.sm),
        Text(
          a.ticker == 'LBTC'
              ? 'LBTC'
              : AssetRegistryService.instance.displayTicker(a),
        ),
        if (showBalance) ...[
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Text(
              a.displayAmount,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.numericSmall.copyWith(color: s.inkFaint),
            ),
          ),
        ],
      ],
    );
  }

  // ── Step 3: review ──────────────────────────────────────────────────────────

  List<Widget> _reviewStep() {
    final s = AppScheme.of(context);
    final utxo = _selectedUtxo;
    if (utxo == null) return [const SizedBox.shrink()];
    final offerTicker = utxo.ticker ?? 'LBTC';
    final rate = swapRateLines(
      utxo.displayAmount,
      offerTicker,
      _wantAmountDisplay,
      _wantTicker,
    );
    Widget leg(String label, String ticker, String amount) => Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          AssetLogo(ticker: ticker, size: 24),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              label,
              style: AppTypography.body.copyWith(color: s.inkSecondary),
            ),
          ),
          Text(amount, style: AppTypography.numeric.copyWith(color: s.ink)),
        ],
      ),
    );
    return [
      RailPanel(
        title: 'Your offer',
        child: Column(
          children: [
            leg('You offer (whole coin)', offerTicker, utxo.displayAmount),
            Divider(height: 1, color: s.edge),
            leg('You want', _wantAsset?.ticker ?? '?', _wantAmountDisplay),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      DataWell(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (rate != null) ...[
              KvRow(label: 'Rate', value: rate.$1),
              KvRow(label: '', value: rate.$2),
            ],
            KvRow(label: 'Coin', value: utxo.outpoint),
            KvRow(
              label: 'Offered, signed as',
              value: AssetAmount.baseUnitsText(utxo.amount),
            ),
            KvRow(label: 'Want asset', value: _wantAssetIdResolved),
            KvRow(
              label: 'Wanted, signed as',
              value: AssetAmount.baseUnitsText(_wantAmountSats ?? 0),
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      const InfoBanner(
        message:
            'Signing creates a standing proposal: it stays valid until '
            'you spend (or cancel) the offered coin, and anyone holding it '
            'can complete the swap at these exact terms. No fee is paid now — '
            'the taker pays the network fee.',
      ),
    ];
  }
}

// ── Offer created dialog ──────────────────────────────────────────────────────

class _OfferCreatedDialog extends StatefulWidget {
  const _OfferCreatedDialog({required this.offer});

  final MyOffer offer;

  /// QR only for compact proposals — beyond this the QR is unscannable.
  static const _qrMaxLen = 1200;

  @override
  State<_OfferCreatedDialog> createState() => _OfferCreatedDialogState();
}

class _OfferCreatedDialogState extends State<_OfferCreatedDialog> {
  bool _publishing = false;
  int? _publishedId;
  String? _error;

  Future<void> _publish() async {
    setState(() {
      _publishing = true;
      _error = null;
    });
    try {
      final id = await walletBridge.swapPublish(widget.offer.proposalJson);
      if (!mounted) return;
      setState(() {
        _publishing = false;
        _publishedId = id;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _publishing = false;
        _error = swapPublishErrorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final offer = widget.offer;
    final admin = orderBookAdminUri(context.read<AppState>());
    return AppDialog(
      title: const Text('Offer created'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${offer.offers.displayAmount} ${swapLegName(offer.offers)} → '
                '${offer.wants.displayAmount} ${swapLegName(offer.wants)}',
                textAlign: TextAlign.center,
                style: AppTypography.numeric.copyWith(color: s.ink),
              ),
              const SizedBox(height: AppSpacing.md),
              CodeBox(value: offer.proposalJson, label: 'Proposal (v0)'),
              if (offer.proposalJson.length <
                  _OfferCreatedDialog._qrMaxLen) ...[
                const SizedBox(height: AppSpacing.md),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                    ),
                    child: QrImageView(
                      data: offer.proposalJson,
                      version: QrVersions.auto,
                      size: 220,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text(
                'Share this proposal; it stays valid until you spend the '
                'coin. Publish it to the order book without sharing any '
                'private key.',
                style: AppTypography.caption.copyWith(color: s.inkSecondary),
              ),
              if (_publishedId != null) ...[
                const SizedBox(height: AppSpacing.md),
                InfoBanner(message: 'Published as order #$_publishedId.'),
              ],
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.md),
                DangerBanner(message: _error!),
              ],
            ],
          ),
        ),
      ),
      actions: [
        GhostButton(
          label: 'Done',
          onPressed: () => Navigator.of(context).pop(),
        ),
        SecondaryButton(
          label: 'Copy',
          icon: Icons.copy_outlined,
          onPressed: () =>
              Clipboard.setData(ClipboardData(text: offer.proposalJson)),
        ),
        if (admin != null)
          SecondaryButton(
            label: 'Admin',
            icon: Icons.admin_panel_settings_outlined,
            onPressed: () => openOrderBookAdmin(context, admin),
          ),
        if (_publishedId == null)
          PrimaryButton(
            label: _publishing ? 'Publishing…' : 'Publish',
            icon: Icons.publish_outlined,
            onPressed: _publishing ? null : _publish,
          ),
      ],
    );
  }
}
