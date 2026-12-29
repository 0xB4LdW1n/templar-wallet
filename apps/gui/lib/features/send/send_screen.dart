import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../app/app_state.dart';
import '../../app/routes.dart';
import '../../app/shell.dart' show applyWalletSync;
import '../../app/back_handler.dart';
import '../../bridge/bridge_provider.dart';
import '../../bridge/wallet_bridge.dart';
import '../../features/dashboard/models/dashboard_data.dart';
import '../../features/send/models/tx_preview.dart';
import '../../shared/amount_units.dart';
import '../../shared/payment_uri.dart';
import '../../shared/widgets/unit_chip.dart';
import '../hardware/hw_error.dart';
import '../hardware/ledger_connect_dialog.dart';
import '../hardware/ledger_signing_dialog.dart';
import '../psbt/cosign_handoff.dart';
import '../psbt/cosign_view.dart';
import 'fee_selector.dart';
import 'models/payjoin.dart';
import 'own_address_dialog.dart';
import 'payjoin_send_dialog.dart';
import '../utxos/models/utxo.dart';
import '../utxos/selection_counter.dart';
import '../../services/address_label_store.dart';
import '../../services/utxo_label_store.dart';
import '../../services/asset_registry_service.dart';
import '../../services/price_service.dart';
import '../../shared/widgets/asset_logo.dart';
import '../../shared/widgets/banners.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/cards.dart';

import '../../shared/widgets/code_box.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/hybrid_kit.dart';
import '../../shared/widgets/list_rows.dart';
import '../../shared/widgets/live_edge.dart';
import '../../shared/widgets/app_password_gate.dart';
import '../../shared/widgets/page_header.dart';
import '../../shared/widgets/psbt_sign_flow.dart';
import '../../shared/widgets/step_header.dart';
import '../../shared/widgets/privacy.dart';
import '../../shared/widgets/tx_confirm_view.dart';
import '../../shared/widgets/tx_flow.dart';
import '../../shared/widgets/tx_success_view.dart';
import '../../shared/widgets/ur_qr.dart';
import '../../shared/widgets/utxo_views.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

/// What kind of send this is: build a new transaction from scratch, or load a
/// PSBT someone else started and add this wallet's signature to it.
enum _TxKind { standard, cosign }

enum _Stage {
  network('Choose a network'),
  recipients('Recipients'),
  coins('Coins'),
  fees('Fees'),
  review('Review');

  const _Stage(this.title);
  final String title;
}

/// One recipient being edited on Compose.
class _OutputDraft {
  final addressCtrl = TextEditingController();
  final amountCtrl = TextEditingController();

  /// Per-output Liquid asset; null = LBTC (or plain Bitcoin on BTC sends).
  /// One Liquid transaction can carry different assets per output.
  AssetBalance? asset;

  /// Backend drain flag: "spend everything that is left, after the fee".
  /// Only BTC/LBTC can be drained, because the fee comes out of the same
  /// asset — the exact amount is not known until the preview builds.
  bool sendMax = false;

  /// MAX is engaged on this row. Distinct from [sendMax]: a token MAX is a
  /// concrete number (its whole balance, since the fee is paid in LBTC), so
  /// it never sets the drain flag but must still light up and toggle off.
  bool maxEngaged = false;

  /// Whatever was typed before MAX took the field over, restored on toggle-off
  /// so engaging MAX by accident costs nothing.
  String? amountBeforeMax;

  /// The amount field holds the selected fiat currency rather than coin.
  /// BTC / LBTC rows only — a token has no price to convert at. The wallet
  /// never sees fiat: [_SendScreenState._amountSatsOf] resolves it to sats
  /// at the spot price the moment it is read.
  bool fiatInput = false;

  /// The exact amount behind the text the last ⇅ flip wrote, and that text.
  /// Fiat has two decimals, so "0.0025 BTC" flips to "199.25" and would come
  /// back as 0.00250003; as long as the field still reads what the flip
  /// wrote, the amount is these sats, not a re-parse of the rounded text.
  int? flipSats;
  String? flipText;

  /// The payment link this row was filled from, whole, and what the engine
  /// read in it. Dropped the moment the address is edited: a link speaks
  /// for its own address only. A payjoin starts from [link] as it was
  /// pasted or scanned, never from a copy rebuilt here.
  String? link;
  PaymentLink? linkInfo;

  void dropLink() {
    link = null;
    linkInfo = null;
  }

  void dispose() {
    addressCtrl.dispose();
    amountCtrl.dispose();
  }
}

/// Route-local coin control. Never put wallet data into a deep link.
class SendCoins {
  SendCoins({
    required this.walletId,
    required this.liquid,
    required Iterable<String> outpoints,
  }) : outpoints = Set.unmodifiable(outpoints);

  final String walletId;
  final bool liquid;
  final Set<String> outpoints;
}

class SendScreen extends StatefulWidget {
  const SendScreen({
    super.key,
    this.startInCosign = false,
    this.coins,
    this.bridge,
    this.payjoinId,
    this.now,
  });

  /// Open directly in co-sign mode (used by the legacy /cosign deep link).
  final bool startInCosign;
  final SendCoins? coins;

  /// Open the payjoin with this id where it stands: the wallet was opened
  /// with one under way.
  final String? payjoinId;

  /// Test seam: the clock a payjoin's one-minute wait is read on.
  final DateTime Function()? now;

  /// Test seam. Null in the app, where the global engine is used; a widget
  /// test hands in a stub so the wizard can be pumped without the native
  /// library or the user's wallet directory.
  final WalletBridge? bridge;

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  late final WalletBridge _bridge = widget.bridge ?? walletBridge;

  late _TxKind _kind = widget.startInCosign ? _TxKind.cosign : _TxKind.standard;
  _Stage _stage = _Stage.network;

  /// Cosign was opened from Compose's link (not the deep link), so back
  /// returns to Compose instead of leaving the screen.
  bool _cosignFromCompose = false;

  /// System back follows the same steps as the on-screen arrow.
  late final BackHandlerCallback _systemBack = _handleSystemBack;

  // Network
  List<AssetBalance> _assets = [];
  AssetBalance? _selectedAsset;
  bool _loadingAssets = true;

  // Coins
  bool _manualInputs = false;
  List<Utxo> _utxos = [];
  bool _loadingUtxos = false;
  bool _utxoLoadFailed = false;
  bool _notesView = false;
  int _coinRequest = 0;
  SendCoins? _requestedCoins;
  bool _selectionChanged = false;

  // Recipients
  final List<_OutputDraft> _outputs = [_OutputDraft()];

  // Fee
  final _feeCtrl = TextEditingController(text: '3');
  FeeRates _rates = FeeRates.defaults;
  String? _ratesNetwork;

  String? get _feeNetwork {
    final app = context.read<AppState>();
    final chain = app.bitcoinNetworkName;
    return app.btcExplorerBase == 'https://mempool.space/$chain' ? chain : null;
  }

  FeeRates get _feeRates =>
      _ratesNetwork == _feeNetwork ? _rates : FeeRates.defaults;

  // Review
  TxPreview? _preview;
  int _previewGeneration = 0;
  bool _previewing = false;
  bool _sending = false;

  /// The payjoin dialog over Review reached its end (sent, cancelled, or
  /// it cannot go out): the flow behind it stops running, though the dialog
  /// is still open.
  bool _payjoinSettled = false;
  String? _error;

  /// A device-signed PSBT whose broadcast has not succeeded yet. Held so a
  /// broadcast-only failure can be retried without a second on-device
  /// approval. Cleared the moment the transaction reaches the network.
  String? _pendingSignedPsbt;

  /// The transaction the retained PSBT was signed for. Reuse is allowed only
  /// when the user is still sending exactly that — edit the amount, the
  /// recipient, the fee or the coin selection and the retained signature is
  /// for a different transaction, which must never be the one broadcast.
  String? _pendingSignedKey;

  /// A fully-signed transaction whose broadcast failed, retained as
  /// (walletId, signed PSBT base64) so the user can retry the broadcast or
  /// copy the artifact out instead of losing the collected signatures.
  (String, String)? _failedBroadcast;

  // Payjoin
  /// The per-payment switch on Review's Payjoin row: on by default.
  bool _payjoinWanted = true;

  /// This wallet's payjoins still under way (the banner on Compose).
  List<PayjoinSession> _openPayjoins = const [];

  DateTime Function() get _now => widget.now ?? DateTime.now;

  @override
  void initState() {
    super.initState();
    BackHandler.instance.push(_systemBack);
    _loadAssets();
    _loadPayjoins(resumeId: widget.payjoinId);
    // The amount field can be typed in fiat; make sure a price is there by
    // the time the user reaches it, and follow it while the screen is up.
    PriceService.instance
      ..addListener(_onPriceChanged)
      ..fetch();
  }

  /// Activity's Continue on a payjoin under way, while Send is the page
  /// already: the same screen, asked for another session.
  @override
  void didUpdateWidget(SendScreen old) {
    super.didUpdateWidget(old);
    final id = widget.payjoinId;
    if (id != null && id != old.payjoinId) _loadPayjoins(resumeId: id);
  }

  @override
  void dispose() {
    BackHandler.instance.remove(_systemBack);
    PriceService.instance.removeListener(_onPriceChanged);
    for (final o in _outputs) {
      o.dispose();
    }
    _feeCtrl.dispose();
    super.dispose();
  }

  // ── data loading ────────────────────────────────────────────────────────────

  String get _walletId => context.read<AppState>().activeWalletId ?? 'wallet-1';

  Future<void> _loadAssets() async {
    try {
      final data = await _bridge.getWalletSummary(_walletId);
      if (mounted) {
        setState(() {
          // Air-gap wallets sign by QR, and there is no Liquid PSET QR flow,
          // so their Liquid assets are not offered at all — showing them let
          // the user reach the review step before anything objected.
          //
          // USB wallets are *not* filtered here: a Jade's Liquid wallet is a
          // hardware wallet whose only assets are Liquid ones, and a
          // Bitcoin-only device never has a Liquid side to show in the first
          // place, because pairing one is refused at creation.
          _assets = _signsBitcoinOnly
              ? data.assets.where((a) => a.ticker == 'BTC').toList()
              : data.assets;
          _selectedAsset ??= _assets.isNotEmpty ? _assets.first : null;
          _loadingAssets = false;
        });
        final request = widget.coins;
        if (request != null &&
            !widget.startInCosign &&
            widget.payjoinId == null) {
          final network = _assets
              .where((a) => a.ticker == (request.liquid ? 'LBTC' : 'BTC'))
              .firstOrNull;
          if (network == null || request.walletId != _walletId) {
            setState(
              () => _error = 'Selected coins unavailable for this wallet',
            );
            return;
          }
          _selectNetwork(network);
          _requestedCoins = request;
          _chooseCoins();
        }
      }
    } catch (e) {
      if (mounted) setState(() => _loadingAssets = false);
    }
  }

  /// Air-gap wallets sign a PSBT carried by QR, and no Liquid PSET QR flow
  /// exists — on either side of the glass. So Liquid is off the table for
  /// them regardless of which device it is, Jade included.
  ///
  /// USB is deliberately *not* included: a Jade signs Liquid over serial.
  bool get _signsBitcoinOnly => _isAirgapWallet;

  Future<void> _loadUtxos() async {
    if (_loadingUtxos) return;
    setState(() {
      _loadingUtxos = true;
      _utxoLoadFailed = false;
    });
    final btc = _isBtc;
    final wallet = _walletId;
    final request = ++_coinRequest;
    bool current() =>
        mounted &&
        request == _coinRequest &&
        wallet == _walletId &&
        btc == _isBtc;
    try {
      final all = await _bridge.listUtxos(wallet, btc ? 'BTC' : 'Liquid');
      await AddressLabelStore.instance.load();
      final labels = await UtxoLabelStore.instance.getAllLabels();
      final prefs = await SharedPreferences.getInstance();
      if (!current()) return;
      final wanted = _requestedCoins?.outpoints ?? const <String>{};
      final available = spendableOf(all).map((u) => u.outpoint).toSet();
      // Never silently reduce a selection or fall back to automatic inputs.
      _selectionChanged = !available.containsAll(wanted);
      _requestedCoins = null;
      setState(() {
        _notesView = prefs.getString(utxoViewModePref) == 'notes';
        _utxos = [
          for (final u in all)
            u.copyWith(
              label: labels[u.outpoint],
              isSelected: !_selectionChanged && wanted.contains(u.outpoint),
            ),
        ];
        _loadingUtxos = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loadingUtxos = false;
        _utxoLoadFailed = true;
      });
    }
  }

  // ── derived state ───────────────────────────────────────────────────────────

  bool get _isBtc => _selectedAsset?.ticker == 'BTC';
  bool get _isBtcLike =>
      _selectedAsset?.ticker == 'BTC' || _selectedAsset?.ticker == 'LBTC';

  /// Assets spendable per-output on Liquid: LBTC first, then every token
  /// with a balance (reissuance tokens included — they are outputs too).
  List<AssetBalance> get _liquidSpendable => [
    ..._assets.where((a) => a.ticker == 'LBTC'),
    ..._assets.where(
      (a) => a.ticker != 'BTC' && a.ticker != 'LBTC' && a.amount > 0,
    ),
  ];

  /// The asset a given output row pays (LBTC when none picked).
  AssetBalance? _rowAsset(_OutputDraft o) =>
      _isBtc ? _selectedAsset : (o.asset ?? _selectedAsset);

  bool _rowIsBtcLike(_OutputDraft o) {
    final t = _rowAsset(o)?.ticker ?? 'BTC';
    return t == 'BTC' || t == 'LBTC';
  }

  String _rowTicker(_OutputDraft o) {
    final a = _rowAsset(o);
    if (a == null) return 'BTC';
    return a.ticker == 'LBTC' || a.ticker == 'BTC'
        ? a.ticker
        : AssetRegistryService.instance.displayTicker(a);
  }

  bool get _isHardwareWallet {
    final t = context.read<AppState>().activeWalletType ?? '';
    return t.startsWith('Hardware (') || t.toLowerCase().contains('hardware');
  }

  bool get _isAirgapWallet {
    final t = context.read<AppState>().activeWalletType ?? '';
    return t.toLowerCase().contains('air-gap') ||
        t.toLowerCase().contains('airgap');
  }

  bool get _isMultisigWallet {
    final t = context.read<AppState>().activeWalletType ?? '';
    return t.toLowerCase().contains('multisig');
  }

  double get _feeRate => _isBtc ? parseFeeRate(_feeCtrl.text) ?? 0 : 0.1;

  void _onPriceChanged() {
    if (mounted) setState(() {});
  }

  /// Parses one output row's amount into sats/base units for the row's asset.
  int? _amountSatsOf(_OutputDraft o) {
    final text = o.amountCtrl.text;
    if (text.trim().isEmpty) return null;
    if (_rowIsBtcLike(o)) {
      // Untouched since a ⇅ flip: the flip's exact amount, not the rounded
      // text re-parsed.
      if (o.flipSats != null && text == o.flipText) return o.flipSats;
      // BTC / LBTC: typed in coin (8 decimals) or in the selected fiat and
      // converted at the spot price — the wallet only ever sees sats.
      return o.fiatInput
          ? AmountUnits.satsFromFiat(text, PriceService.instance.btcPrice)
          : AmountUnits.satsFromCoin(text);
    }
    // Other tokens: input directly in base units.
    final v = AmountUnits.parseDecimal(text);
    return v?.round();
  }

  /// Whether a row's ⇅ can flip between coin and fiat right now: a BTC-like
  /// row, a live price, and MAX not holding the field.
  bool _canToggleFiat(_OutputDraft o) =>
      _rowIsBtcLike(o) && PriceService.instance.hasPrice && !o.maxEngaged;

  /// Flip a row between coin and fiat, re-expressing whatever is typed so
  /// the amount itself does not change — the number in the box does.
  void _toggleFiat(int i) {
    final o = _outputs[i];
    if (!_canToggleFiat(o)) return;
    final price = PriceService.instance.btcPrice;
    final toFiat = !o.fiatInput;
    // Resolve the amount in the unit the field is in *now*, exact where a
    // previous flip left it untouched.
    final sats = _amountSatsOf(o);
    setState(() {
      o.fiatInput = toFiat;
      final String? converted;
      if (o.amountCtrl.text.trim().isEmpty) {
        converted = '';
      } else if (sats == null) {
        // Unparsable: the user is mid-edit and can see it — leave it alone.
        converted = null;
      } else {
        converted = toFiat
            ? AmountUnits.fiatText(sats, price)
            : AmountUnits.coinText(sats);
      }
      if (converted != null) {
        o.amountCtrl.value = TextEditingValue(
          text: converted,
          selection: TextSelection.collapsed(offset: converted.length),
        );
      }
      o.flipSats = converted == null || converted.isEmpty ? null : sats;
      o.flipText = converted == null || converted.isEmpty ? null : converted;
    });
  }

  /// "≈ €98.40" under a coin amount, "≈ 0.00123456 BTC" under a fiat one —
  /// the other reading of the same number, so a typo in either unit is
  /// caught before Review. Null when there is nothing to say.
  String? _equivalentText(_OutputDraft o) {
    if (!_rowIsBtcLike(o) || o.sendMax) return null;
    final price = PriceService.instance;
    if (!price.hasPrice) return null;
    final sats = _amountSatsOf(o);
    if (sats == null) return null;
    return o.fiatInput
        ? '≈ ${AmountUnits.coinText(sats)} ${_rowTicker(o)}'
        : '≈ ${price.symbol}${AmountUnits.fiatText(sats, price.btcPrice)}';
  }

  List<TxOutputSpec>? get _outputSpecs {
    final specs = <TxOutputSpec>[];
    for (final o in _outputs) {
      final addr = o.addressCtrl.text.trim();
      if (addr.isEmpty) return null;
      // Per-output asset only matters on Liquid; the backend falls back to
      // the transaction-level asset (LBTC) when omitted.
      final assetId = _isBtc ? null : _rowAsset(o)?.assetId;
      if (o.sendMax) {
        specs.add(
          TxOutputSpec(
            address: addr,
            amountSats: 0,
            assetId: assetId,
            sendMax: true,
          ),
        );
        continue;
      }
      final sats = _amountSatsOf(o);
      if (sats == null || sats <= 0) return null;
      specs.add(
        TxOutputSpec(address: addr, amountSats: sats, assetId: assetId),
      );
    }
    return specs.isEmpty ? null : specs;
  }

  /// BTC-like total of the fixed rows (MAX rows excluded — their amount is
  /// only known after the preview builds).
  int get _outputsTotal => _outputs
      .where((o) => !o.sendMax && _rowIsBtcLike(o))
      .fold(0, (s, o) => s + (_amountSatsOf(o) ?? 0));

  /// One "ticker → total" line per asset across the output rows.
  Map<String, int> get _totalsByTicker {
    final totals = <String, int>{};
    for (final o in _outputs.where((o) => !o.sendMax)) {
      final sats = _amountSatsOf(o);
      if (sats == null) continue;
      final t = _rowTicker(o);
      totals[t] = (totals[t] ?? 0) + sats;
    }
    return totals;
  }

  bool get _hasMaxOutput => _outputs.any((o) => o.sendMax);

  List<Utxo> get _selectedUtxos =>
      spendableOf(_utxos.where((u) => u.isSelected).toList());
  int get _selectedInputTotal => _selectedUtxos.fold(0, (s, u) => s + u.amount);

  /// Outpoints to pass to the bridge — null means automatic selection.
  List<String>? get _spendOutpoints =>
      _manualInputs ? _selectedUtxos.map((u) => u.outpoint).toList() : null;

  // ── payjoin ─────────────────────────────────────────────────────────────────

  /// What the link a row was filled from says about payjoin, for the
  /// payment as it stands on Compose.
  PayjoinCheck _payjoinCheckOf(_OutputDraft o) {
    final link = o.linkInfo;
    if (link == null || !_isBtc) return PayjoinCheck.none;
    return PayjoinCheck.of(
      link: link,
      enabled: context.read<AppState>().payjoinEnabled,
      recipients: _outputs.length,
      address: o.addressCtrl.text.trim(),
      amountSats: _amountSatsOf(o),
      sendMax: o.sendMax,
      now: _now(),
    );
  }

  /// The row a payjoin can ride on — the only recipient, filled from a
  /// payjoin link it still matches — or null.
  _OutputDraft? get _payjoinRow {
    if (_outputs.length != 1) return null;
    final o = _outputs.single;
    return _payjoinCheckOf(o).usable ? o : null;
  }

  /// Review offers payjoin for this build: the link fits as far as this
  /// screen can tell, and the engine's preview agrees — it answers an
  /// allowance only for a build `payjoin_start` would take. Otherwise the
  /// payment is paid normally, without the row (the Compose line has said
  /// why when the reason was the user's: Max, the amount, recipients).
  bool get _payjoinOffered =>
      _payjoinRow != null && _preview?.payjoinFeeAllowanceSats != null;

  /// This payment goes through payjoin: it can, and Review's switch is on.
  bool get _payjoinActive => _payjoinOffered && _payjoinWanted;

  /// The coins Review showed, pinned, so the payment signed is the payment
  /// reviewed. Null: the engine picks (it showed none).
  List<String>? _payjoinUtxos(TxPreview preview) {
    final picked = _spendOutpoints;
    if (picked != null) return picked;
    final shown = [
      for (final i in preview.inputs)
        if (i.outpoint != null) i.outpoint!,
    ];
    return shown.isEmpty ? null : shown;
  }

  /// This wallet's payjoins still under way: the one [resumeId] names opens
  /// at once, the others are offered on Compose. Best effort: an engine
  /// without payjoin has none.
  Future<void> _loadPayjoins({String? resumeId}) async {
    final walletId = _walletId;
    final app = maybeAppState(context);
    final List<PayjoinSession> open;
    try {
      open = [
        for (final p in await _bridge.payjoinList(walletId))
          if (p.state.isOpen) p,
      ];
    } catch (_) {
      return;
    }
    app?.setPayjoinsUnderWay(walletId, [for (final p in open) p.id]);
    if (!mounted) return;
    setState(() => _openPayjoins = open);
    final resume = open.where((p) => p.id == resumeId).firstOrNull;
    if (resume != null) await _resumePayjoin(resume);
  }

  Future<void> _resumePayjoin(PayjoinSession session) async {
    await showPayjoinSendDialog(
      context,
      bridge: _bridge,
      walletId: _walletId,
      signer: _payjoinSigner(_walletId),
      resume: session,
      now: _now,
      onBroadcast: (_) => _syncAfterBroadcast(),
      onViewInActivity: _viewInActivity,
    );
    if (mounted) await _loadPayjoins();
  }

  String _fmtAmount(int sats) {
    if (_isBtcLike) {
      return '${(sats / 1e8).toStringAsFixed(8)} ${_selectedAsset?.ticker ?? 'BTC'}';
    }
    return '$sats ${_selectedAsset != null ? AssetRegistryService.instance.displayTicker(_selectedAsset!) : ''}';
  }

  // ── navigation ──────────────────────────────────────────────────────────────

  bool get _coinsReady {
    if (!_manualInputs) return true;
    if (_loadingUtxos || _selectedUtxos.isEmpty) return false;
    if (_isBtc) return _selectedInputTotal > _outputsTotal;
    final policy = _selectedAsset!.assetId;
    final needed = <String, int>{policy: 1};
    for (final o in _outputSpecs ?? const <TxOutputSpec>[]) {
      final id = o.assetId ?? policy;
      needed[id] = (needed[id] ?? 0) + (o.sendMax ? 1 : o.amountSats);
    }
    for (final coin in _selectedUtxos) {
      final id = coin.assetId;
      if (id == null || !needed.containsKey(id)) return false;
      needed[id] = needed[id]! - coin.amount;
    }
    return needed.values.every((v) => v <= 0);
  }

  bool get _canReview =>
      !_loadingAssets &&
      _selectedAsset != null &&
      _coinsReady &&
      _outputSpecs != null &&
      _feeRate > 0;

  /// The Review primary: a built preview, and nothing already in flight.
  bool get _canSign => _preview != null && !_previewing && !_sending;

  void _review() {
    if (!_canReview) return;
    setState(() {
      _stage = _Stage.review;
      _error = null;
    });
    _buildPreview();
  }

  void _previousStep() {
    setState(() {
      _previewGeneration++;
      _previewing = false;
      _stage = !_isBtc && _stage == _Stage.review
          ? _Stage.coins
          : _Stage.values[_stage.index - 1];
      _error = null;
    });
  }

  void _startCosign() => setState(() {
    _kind = _TxKind.cosign;
    _cosignFromCompose = true;
  });

  void _leaveCosign() => setState(() {
    _kind = _TxKind.standard;
    _cosignFromCompose = false;
  });

  /// The shell takes over at the network step. Never leave mid-send.
  bool _handleSystemBack() {
    // A departing Send stays mounted for the page transition; its handler
    // must not swallow a press meant for the page that replaced it.
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return false;
    if (_kind == _TxKind.cosign) {
      if (!_cosignFromCompose) return false;
      _leaveCosign();
      return true;
    }
    if (_stage == _Stage.network) return false;
    if (!_sending) _previousStep();
    return true;
  }

  void _clearInputs() {
    _coinRequest++;
    _manualInputs = false;
    _requestedCoins = null;
    _selectionChanged = false;
    _utxos = [];
    _loadingUtxos = false;
    _utxoLoadFailed = false;
  }

  void _resetWizard() {
    setState(() {
      _stage = _Stage.network;
      _feeCtrl.text = '3';
      _rates = FeeRates.defaults;
      _clearInputs();
      for (final o in _outputs) {
        o.dispose();
      }
      _outputs
        ..clear()
        ..add(_OutputDraft());
      _preview = null;
      _error = null;
      _failedBroadcast = null;
      _payjoinWanted = true;
    });
  }

  // ── preview + send ──────────────────────────────────────────────────────────

  Future<void> _buildPreview() async {
    final generation = ++_previewGeneration;
    final specs = _outputSpecs;
    final asset = _selectedAsset;
    if (specs == null || asset == null) return;

    setState(() {
      _previewing = true;
      _preview = null;
      _error = null;
      // A new build supersedes any signed transaction kept from a failed
      // broadcast — the user chose to start over.
      _failedBroadcast = null;
    });
    try {
      final preview = await _bridge.previewTransaction(
        walletId: _walletId,
        outputs: specs,
        assetId: asset.assetId,
        feeRate: _feeRate,
        utxos: _spendOutpoints,
        // A payjoin link: the preview also says how much the fee may grow
        // if the receiver joins (Review's Payjoin row).
        payjoinUri: _payjoinRow?.link,
      );
      if (mounted && generation == _previewGeneration) {
        setState(() {
          if (!_isBtc &&
              (preview.inputs.isEmpty ||
                  preview.inputs.any((i) => i.outpoint == null))) {
            _error = 'Cannot verify Liquid inputs. Update the wallet engine.';
            _previewing = false;
            return;
          }
          _preview = preview;
          _previewing = false;
        });
      }
    } catch (e) {
      if (mounted && generation == _previewGeneration) {
        setState(() {
          _previewing = false;
          _error = e.toString();
        });
      }
    }
  }

  /// Text on the confirm dialog's primary button, and the line under it.
  (String, String) get _signCopy => _isHardwareWallet
      ? (
          'Sign on device',
          'Your hardware wallet will display the transaction and ask you to approve it',
        )
      : _isAirgapWallet
      ? (
          'Export PSBT',
          'A PSBT is generated for your air-gap device; you scan the signed one back',
        )
      : _isMultisigWallet
      ? (
          'Sign and continue',
          'Signed with this wallet\'s key(s). If the policy needs more '
              'signatures, you\'ll export the PSBT to your co-signers '
              'instead of broadcasting.',
        )
      // Only Liquid reaches this branch now: a Bitcoin software send
      // skips this dialog entirely for the two-phase review, and a
      // PSET has no QR form to review it with.
      : (
          'Sign and send',
          'Signed with this wallet\'s key — you re-enter your app '
              'password first — and broadcast immediately',
        );

  /// The Review primary opens a last summary of exactly what will happen.
  /// Nothing is signed until the user confirms there.
  Future<void> _confirm() async {
    final specs = _outputSpecs;
    final asset = _selectedAsset;
    final preview = _preview;
    if (specs == null || asset == null || preview == null) return;

    // A payjoin is its own flow, start to end: its dialog shows each step,
    // both signatures and the wait between them.
    if (_isBtc && _payjoinActive) {
      await _doSendPayjoin(specs, preview);
      return;
    }

    // The two-phase path opens with its own summary of the built PSBT — the
    // same numbers, plus the QR and the signature state. Showing the confirm
    // dialog first would summarise the transaction twice in a row.
    final twoPhase =
        _isBtc && !_isHardwareWallet && !_isAirgapWallet && !_isMultisigWallet;
    if (!twoPhase) {
      final (signLabel, signHint) = _signCopy;
      final confirmed = await showTxConfirmDialog(
        context,
        preview: preview,
        ticker: _isBtc ? 'BTC' : 'LBTC',
        signLabel: signLabel,
        signHint: signHint,
      );
      if (!confirmed || !mounted) return;
    }

    // Asset decides the route before wallet type does. A Jade's Liquid wallet
    // carries the same `Hardware (fp)` label as a Ledger's Bitcoin wallet, so
    // branching on type alone would hand an Elements transaction to the
    // Bitcoin/HWI path. Liquid always goes through `sendTransaction`, where
    // the backend picks the signer — software, or the Jade over serial — and
    // refuses any device that cannot sign Liquid at all.
    if (!_isBtc) {
      // A Liquid send from a hardware wallet still needs the device: the
      // backend connects to the Jade and asks it to sign the PSET. Gate on the
      // device being there first, so the prompt is "connect and unlock your
      // Jade" rather than a serial timeout several seconds later. Air-gap
      // wallets never reach here — Liquid is not offered for them at all.
      if (_isHardwareWallet && !_isAirgapWallet) {
        if (!await _ensureDeviceConnected()) return;
        if (!mounted) return;
      }
      await _doSend(specs, asset);
    } else if (_isHardwareWallet) {
      await _doSendHw(specs, asset);
    } else if (_isAirgapWallet) {
      await _doSendAirgap(specs);
    } else if (_isMultisigWallet) {
      // Multisig keeps the one-shot path: a partial signature has to reach the
      // co-signer hand-off dialog, which `sendTransaction` already returns.
      await _doSend(specs, asset);
    } else {
      await _doSendTwoPhase(specs);
    }
  }

  /// Label of Review's primary. A device or an air-gap signer is named, as
  /// before; a multisig key only adds its signature (the co-signers finish),
  /// so it says "Sign"; everything else signs behind the password gate and
  /// broadcasts. A confirmation (or the PSBT review) still opens first.
  String get _sendButtonLabel => _isHardwareWallet
      ? 'Sign on device'
      : _isAirgapWallet
      ? 'Export PSBT'
      : _isMultisigWallet
      ? 'Sign'
      // A payjoin is signed twice: the first signature sends nothing.
      : _payjoinActive && _isBtc
      ? 'Sign'
      : 'Sign and send';

  /// Software-key Bitcoin send, in two passes — the same flow the UTXO screen
  /// uses to consolidate.
  ///
  /// `send_transaction` builds, signs and broadcasts inside one FFI call: the
  /// user never sees what was signed, and a broadcast failure throws the
  /// signature away. Here the PSBT is built first, reviewed (with its QR),
  /// signed behind the app password, reviewed again as a signed transaction,
  /// and only then broadcast.
  Future<void> _doSendTwoPhase(List<TxOutputSpec> specs) async {
    final walletId = _walletId;
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      final unsigned = await _bridge.buildUnsignedPsbt(
        walletId: walletId,
        outputs: specs,
        feeRate: _feeRate,
        utxos: _spendOutpoints,
      );
      if (!mounted) return;
      setState(() => _sending = false);
      final txid = await showPsbtSignFlow(
        context,
        walletId: walletId,
        unsignedPsbt: unsigned,
        bridge: _bridge,
        highlightSignStep: true,
        title: 'Review transaction',
        summary: specs.length == 1
            ? 'One recipient'
            : '${specs.length} recipients in one transaction',
      );
      // Backed out at the review or the password: nothing was signed, nothing
      // was sent, and the screen stays on Review.
      if (txid == null || !mounted) return;
      _showSuccess(txid);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.toString();
        });
      }
    }
  }

  /// Software-key send. Known limitation: the FFI signs and broadcasts inside
  /// one call (`send_transaction`), so when only the broadcast leg fails the
  /// signed transaction never reaches Dart and cannot be retained for retry —
  /// unlike the air-gap/multisig flows, which broadcast a PSBT they hold.
  /// Re-running the send just re-signs the same coins, so nothing is lost.
  Future<void> _doSend(List<TxOutputSpec> specs, AssetBalance asset) async {
    final walletId = _walletId;
    // Same gate as the two-phase path: a key held on this computer is only
    // ever used behind the app password. A hardware wallet approves on the
    // device instead, so asking there would protect nothing.
    if (!_isHardwareWallet) {
      final ok = await showSpendPasswordGate(
        context,
        message:
            'Templar is about to sign this transaction with the key '
            'stored on this ${AppLayout.isMobilePlatform ? 'device' : 'computer'}.',
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      final result = await _bridge.sendTransaction(
        walletId: walletId,
        outputs: specs,
        assetId: asset.assetId,
        feeRate: _feeRate,
        // Keep the reviewed inputs even when LWK selected them.
        utxos: !_isBtc
            ? _preview!.inputs.map((i) => i.outpoint!).toList()
            : _spendOutpoints,
      );
      if (!mounted) return;
      setState(() => _sending = false);
      // A multisig send needing external co-signatures returns a JSON object
      // instead of a txid (see FfiWalletBridge.sendTransaction).
      if (result.startsWith('{')) {
        final j = jsonDecode(result) as Map<String, dynamic>;
        final partial = j['partial_psbt'] as String?;
        if (partial != null) {
          _showPartialSignDialog(
            walletId,
            partial,
            j['sigs_have'] as int? ?? 0,
            j['sigs_needed'] as int?,
          );
          return;
        }
        // The Liquid form of the same outcome. Kept apart from the PSBT path
        // because the transports differ: a PSET has no BC-UR QR encoding, so
        // it travels as text or a file only.
        final partialPset = j['partial_pset'] as String?;
        if (partialPset != null) {
          _showLiquidCosignDialog(
            walletId,
            partialPset,
            j['sigs_have'] as int? ?? 0,
            j['sigs_needed'] as int? ?? 0,
          );
          return;
        }
      }
      _showSuccess(result);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.toString();
        });
      }
    }
  }

  /// A payjoin send (BIP 77), every wallet kind. The dialog drives the
  /// steps; how this wallet signs — twice — is [_payjoinSigner]'s.
  Future<void> _doSendPayjoin(
    List<TxOutputSpec> specs,
    TxPreview preview,
  ) async {
    final o = _payjoinRow;
    final link = o?.link;
    final sats = o == null ? null : _amountSatsOf(o);
    if (o == null || link == null || sats == null) return;
    if (_isHardwareWallet) {
      if (!await _ensureDeviceConnected()) return;
      if (!mounted) return;
    }
    final walletId = _walletId;
    final utxos = _payjoinUtxos(preview);
    setState(() {
      _error = null;
      _sending = true;
      _payjoinSettled = false;
    });
    final result = await showPayjoinSendDialog(
      context,
      bridge: _bridge,
      walletId: walletId,
      signer: _payjoinSigner(walletId, specs: specs, utxos: utxos),
      start: PayjoinStartRequest(
        uri: link,
        feeRate: _feeRate,
        amountSats: sats,
        utxos: utxos,
      ),
      now: _now,
      onBroadcast: (_) => _syncAfterBroadcast(),
      onSettled: () {
        if (mounted) setState(() => _payjoinSettled = true);
      },
      onViewInActivity: _viewInActivity,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    // Null: nothing was handed to the receiver, Review stays as it was.
    if (result == null) return;
    // Sent, or left for later: either way this payment is no longer a
    // draft.
    _resetWizard();
    await _loadPayjoins();
  }

  /// How this wallet makes the two signatures of a payjoin. [specs] and
  /// [utxos] describe the payment as reviewed; a resumed session never
  /// signs it again.
  PayjoinSigner _payjoinSigner(
    String walletId, {
    List<TxOutputSpec>? specs,
    List<String>? utxos,
  }) {
    final assetId = _selectedAsset?.assetId ?? 'BTC';
    List<TxOutputSpec> payment() =>
        specs ?? (throw StateError('No payment to sign'));
    Future<String> unsigned() => _bridge.buildUnsignedPsbt(
      walletId: walletId,
      outputs: payment(),
      feeRate: _feeRate,
      assetId: assetId,
      utxos: utxos,
    );
    if (_isHardwareWallet) {
      return PayjoinSigner.external(
        kind: PayjoinSignerKind.device,
        signOriginal: () => showLedgerSigningDialog(
          context,
          verifyTask: () => _bridge.verifyHwAddress(walletId),
          verifyAddress: () async =>
              (await _bridge.generateReceiveAddress(walletId, 'BTC')).address,
          task: () => _bridge.signTransactionHw(
            walletId: walletId,
            outputs: payment(),
            assetId: assetId,
            feeRate: _feeRate,
            utxos: utxos,
          ),
          formatError: _friendlyHwError,
          signOnly: true,
          approveLabel: 'Approve on the device · 1 of 2',
        ),
        signProposal: (psbt) =>
            _signPayjoinOnDevice(psbt, _PayjoinSig.proposal),
        signCancel: (psbt) => _signPayjoinOnDevice(psbt, _PayjoinSig.cancel),
      );
    }
    if (_isAirgapWallet) {
      return PayjoinSigner.external(
        kind: PayjoinSignerKind.airgap,
        signOriginal: () async {
          final psbt = await unsigned();
          if (!mounted) return null;
          return _payjoinHandoff(psbt, _PayjoinSig.payment);
        },
        signProposal: (psbt) => _payjoinHandoff(psbt, _PayjoinSig.proposal),
        signCancel: (psbt) => _payjoinHandoff(psbt, _PayjoinSig.cancel),
      );
    }
    if (_isMultisigWallet) {
      return PayjoinSigner.external(
        kind: PayjoinSignerKind.multisig,
        signOriginal: () async {
          final psbt = await unsigned();
          if (!mounted) return null;
          return _payjoinQuorum(walletId, psbt, _PayjoinSig.payment);
        },
        signProposal: (psbt) =>
            _payjoinQuorum(walletId, psbt, _PayjoinSig.proposal),
        signCancel: (psbt) =>
            _payjoinQuorum(walletId, psbt, _PayjoinSig.cancel),
      );
    }
    return const PayjoinSigner.software();
  }

  /// The device's approval of the receiver's proposal, or of the
  /// cancellation. The device may have been unplugged since the first (a
  /// session picked up after a restart), so it is asked for again when it
  /// is not known to be there.
  Future<String?> _signPayjoinOnDevice(String psbt, _PayjoinSig sig) async {
    final app = context.read<AppState>();
    var fingerprint = fingerprintFromTypeLabel(app.activeWalletType);
    if (fingerprint == null || app.hwWatchOnly) {
      final device = await showHwDevicePickerDialog(
        context,
        expectedFingerprint: fingerprint,
        title: sig == _PayjoinSig.cancel
            ? 'Connect your device to sign the cancellation'
            : 'Connect your device to sign again',
        confirmLabel: 'Continue',
      );
      if (device == null || !mounted) return null;
      fingerprint = device.fingerprint;
    }
    if (!mounted) return null;
    final fp = fingerprint;
    return showLedgerSigningDialog(
      context,
      task: () => _bridge.signPsbtHw(fp, psbt),
      formatError: _friendlyHwError,
      signOnly: true,
      approveLabel: sig == _PayjoinSig.cancel
          ? 'Approve the cancellation on the device'
          : 'Approve on the device · 2 of 2',
    );
  }

  /// This wallet's key behind the password gate, then — when the policy
  /// needs more — the co-signers through the hand-off sheet. The payment
  /// goes to the receiver only once the quorum has signed it, and so do the
  /// proposal and the cancellation to the network.
  Future<String?> _payjoinQuorum(
    String walletId,
    String psbt,
    _PayjoinSig sig,
  ) async {
    final ok = await showSpendPasswordGate(
      context,
      message: switch (sig) {
        _PayjoinSig.payment =>
          'Templar is about to sign this payment with this wallet\'s '
              'key. It goes to the receiver once the quorum has signed; you '
              'sign once more after they answer.',
        _PayjoinSig.proposal =>
          'Templar is about to sign the receiver\'s proposal with this '
              'wallet\'s key: your payment, with their coin added. It is '
              'sent once the quorum has signed.',
        _PayjoinSig.cancel =>
          'Templar is about to sign, with this wallet\'s key, a transaction '
              'that sends this payment\'s coins back to you. It is sent once '
              'the quorum has signed; once it confirms, the payment you '
              'signed can no longer go out.',
      },
    );
    if (!ok || !mounted) return null;
    final signed = await _bridge.signPsbt(walletId, psbt);
    final inspection = await _bridge.inspectPsbt(signed);
    final needed = inspection.sigsRequired;
    if (inspection.finalized ||
        (needed != null && inspection.sigsPresent >= needed)) {
      return signed;
    }
    if (!mounted) return null;
    return _payjoinHandoff(
      signed,
      sig,
      have: inspection.sigsPresent,
      needed: needed,
    );
  }

  /// The QR round trip (air-gap) or the co-signers' (multisig, with [have]
  /// of [needed]) for one of a payjoin's signatures. Null when the sheet
  /// was closed without a signed copy.
  Future<String?> _payjoinHandoff(
    String psbt,
    _PayjoinSig sig, {
    int? have,
    int? needed,
  }) {
    final done = Completer<String?>();
    final quorum = needed != null;
    final first = sig == _PayjoinSig.payment;
    final what = switch (sig) {
      _PayjoinSig.payment => 'the payment as you reviewed it',
      _PayjoinSig.proposal =>
        'the receiver\'s proposal: your payment, with their coin added',
      _PayjoinSig.cancel =>
        'the transaction that sends this payment\'s coins back to you',
    };
    showAppDialog<void>(
      context,
      builder: (ctx) => PsbtHandoffSheet(
        unsignedPsbt: psbt,
        bridge: _bridge,
        title: quorum
            ? 'Co-signatures needed'
            : switch (sig) {
                _PayjoinSig.payment => 'Sign the payment',
                _PayjoinSig.proposal => 'Sign the proposal',
                _PayjoinSig.cancel => 'Sign the cancellation',
              },
        progressNote: quorum
            ? '$have of $needed signatures. The quorum signs $what'
                  '${first ? ' before it goes to the receiver' : ' before it is sent'}; '
                  'nothing is broadcast yet.'
            : null,
        exportEyebrow: quorum
            ? 'Hand it to your co-signers'
            : 'Export the transaction',
        intro: quorum
            ? 'Send them this PSBT — by QR, clipboard or file. Each one '
                  'loads it under Send › Cosign a transaction, signs, and '
                  'returns it.'
            : 'Scan this QR with your signer — it carries $what. Copy or '
                  'save the file instead if your signer takes one.',
        quorumHave: have,
        quorumNeeded: needed,
        finishLabel: first ? 'Review and hand over' : 'Review and send',
        confirmLabel: first ? 'Hand to the receiver' : 'Send',
        onBroadcast: (signed) {
          Navigator.of(ctx).pop();
          if (!done.isCompleted) done.complete(signed);
        },
      ),
    ).then((_) {
      if (!done.isCompleted) done.complete(null);
    });
    return done.future;
  }

  void _viewInActivity(String txid) {
    if (mounted) context.go('${AppRoutes.history}?tx=$txid');
  }

  /// Make sure the wallet's own device is plugged in and unlocked before
  /// signing, on either chain. Shows the connect gate (no watch-only escape
  /// hatch here — we need to sign) and checks the device reports the
  /// fingerprint this wallet was created from, so a second device on the desk
  /// cannot be asked to sign for a wallet it has no key for.
  ///
  /// This is what makes "browse with the device unplugged, connect it to send"
  /// work: the wallet opens watch-only, and the device is only ever required
  /// here.
  Future<bool> _ensureDeviceConnected() async {
    final appState = context.read<AppState>();
    final result = await showLedgerConnectDialog(
      context,
      expectedFingerprint: fingerprintFromTypeLabel(appState.activeWalletType),
      allowWatchOnly: false,
      title: 'Connect your device to sign',
    );
    if (!mounted) return false;
    if (result == LedgerConnectResult.connected) {
      appState.setHwWatchOnly(false);
      return true;
    }
    return false;
  }

  /// Hardware-wallet send. Same limitation as [_doSend]: build, device
  /// signing, and broadcast happen inside one FFI call
  /// (`send_transaction_hw`), so a broadcast-only failure surfaces as an
  /// error string and the device-signed PSBT is not retained on the Dart
  /// side. The user re-approves on the device to try again.
  /// Identifies the exact transaction a retained signature belongs to.
  String _txKey(List<TxOutputSpec> specs, AssetBalance asset) => jsonEncode({
    'wallet': _walletId,
    'asset': asset.assetId,
    'fee': _feeRate,
    'utxos': _spendOutpoints,
    'outputs': specs.map((o) => o.toJson()).toList(),
  });

  Future<void> _doSendHw(List<TxOutputSpec> specs, AssetBalance asset) async {
    if (!_assertBitcoinOnly(asset)) return;
    // No platform gate here any more: Ledger and Jade are driven in-process
    // on every OS. A device that genuinely has no path on this platform is
    // refused by the backend with the reason and the way round it, which
    // arrives through the normal error banner.
    final key = _txKey(specs, asset);
    // Signing and broadcasting are two backend calls, not one. A PSBT the
    // device already signed is reused *only* for the identical transaction,
    // so a broadcast that failed on its own (no connectivity, a node hiccup)
    // is retried without a second on-device approval — while any edit to the
    // draft invalidates it and forces a fresh signature.
    final retry = _pendingSignedPsbt != null && _pendingSignedKey == key;
    if (!retry) {
      _pendingSignedPsbt = null;
      _pendingSignedKey = null;
      // Confirm the device is actually present before building/signing — gives
      // a clear "plug in your device" prompt instead of a deep driver error.
      if (!await _ensureDeviceConnected()) return;
      if (!mounted) return;
    }

    setState(() {
      _error = null;
      _sending = true;
    });

    final walletId = _walletId;
    final txid = await showLedgerSigningDialog(
      context,
      // Pre-sign guard: the device displays a wallet address, the dialog
      // shows the same one beside it, and the user confirms on the device
      // that they match — proving the connected device controls this wallet
      // before we build and sign. Skipped on a broadcast-only retry: nothing
      // is being signed, and the device may be unplugged again.
      verifyTask: retry ? null : () => _bridge.verifyHwAddress(walletId),
      // The address `verify_hw_address` puts on the device: the wallet's
      // current receive address (the engine reads the same one).
      verifyAddress: retry
          ? null
          : () async =>
                (await _bridge.generateReceiveAddress(walletId, 'BTC')).address,
      task: () async {
        if (_pendingSignedPsbt == null) {
          _pendingSignedPsbt = await _bridge.signTransactionHw(
            walletId: walletId,
            outputs: specs,
            assetId: asset.assetId,
            feeRate: _feeRate,
            utxos: _spendOutpoints,
          );
          _pendingSignedKey = key;
        }
        final id = await _bridge.broadcastSignedPsbt(
          walletId: walletId,
          psbtBase64: _pendingSignedPsbt!,
        );
        // Only drop the retained PSBT once it is irreversibly on the network.
        _pendingSignedPsbt = null;
        _pendingSignedKey = null;
        return id;
      },
      formatError: _friendlyHwError,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (txid != null) {
      _showSuccess(txid);
    } else if (_pendingSignedPsbt != null) {
      // The device signed but the transaction never reached the network. Say
      // so plainly and keep the PSBT: the primary now retries the broadcast
      // alone.
      setState(
        () => _error =
            'The device signed, but broadcasting failed. Your transaction is '
            'not on the network. Press $_sendButtonLabel again to retry the '
            'broadcast — you will not have to approve on the device again.',
      );
    }
  }

  /// Translate raw FFI/Electrum errors into actionable guidance.
  String _friendlyHwError(String raw) {
    final lower = raw.toLowerCase();
    // Network-level rejection: not a hardware problem, so it is not part of
    // the shared hardware classifier.
    if (lower.contains('witness program') ||
        lower.contains('hash mismatch') ||
        lower.contains('stack size') ||
        lower.contains('script-verify')) {
      return 'The signed transaction was rejected by the network. Make sure '
          'the wallet was imported as native segwit and re-import if needed.';
    }
    return friendlyHwError(raw);
  }

  /// Air-gap signing is Bitcoin-only: it builds a BDK PSBT and moves it by QR,
  /// and there is no Liquid equivalent of that transport. The asset step
  /// already hides Liquid for air-gap wallets and the backend rejects it too;
  /// this is the middle guard, so no route can reach the QR flow with an
  /// asset it cannot carry.
  bool _assertBitcoinOnly(AssetBalance asset) {
    if (asset.ticker == 'BTC') return true;
    setState(() {
      _sending = false;
      _error =
          'Air-gap wallets can only send Bitcoin: signing happens over QR '
          'codes, and there is no Liquid equivalent of that flow. To spend '
          'Liquid from a hardware wallet, connect a Blockstream Jade over USB.';
    });
    return false;
  }

  Future<void> _doSendAirgap(List<TxOutputSpec> specs) async {
    final asset = _selectedAsset;
    if (asset != null && !_assertBitcoinOnly(asset)) return;
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      final walletId = _walletId;
      final unsignedPsbt = await _bridge.buildUnsignedPsbt(
        walletId: walletId,
        outputs: specs,
        feeRate: _feeRate,
        assetId: asset?.assetId ?? 'BTC',
        utxos: _spendOutpoints,
      );
      if (!mounted) return;
      setState(() => _sending = false);
      _showAirgapSignDialog(walletId, unsignedPsbt);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.toString();
        });
      }
    }
  }

  void _showAirgapSignDialog(String walletId, String unsignedPsbt) {
    showAppDialog<void>(
      context,
      builder: (ctx) => PsbtHandoffSheet(
        unsignedPsbt: unsignedPsbt,
        onBroadcast: (signedPsbt) =>
            _broadcastFromDialog(ctx, walletId, signedPsbt),
      ),
    );
  }

  /// Multisig outcome: this wallet's key(s) signed, but the policy needs more
  /// signatures. Same export/import surface as the air-gap dialog, with the
  /// quorum charted at the top — nothing was broadcast.
  void _showPartialSignDialog(
    String walletId,
    String partialPsbt,
    int have,
    int? needed,
  ) {
    final quorum = needed != null ? '$have of $needed' : '$have';
    showAppDialog<void>(
      context,
      builder: (ctx) => PsbtHandoffSheet(
        unsignedPsbt: partialPsbt,
        title: 'Co-signatures needed',
        progressNote:
            'Partially signed — $quorum signatures collected. This '
            'wallet\'s key alone cannot satisfy the spending policy, so '
            'nothing was broadcast.',
        exportEyebrow: 'Hand it to your co-signers',
        intro:
            'Send them this PSBT — by QR, clipboard or file. Each one '
            'loads it under Send › Cosign a transaction, signs, and returns '
            'it.',
        returnEyebrow: 'Collect the signatures',
        returnLabel:
            'Paste each signed copy with the button above, or scan '
            'or load it here. Its signatures join the copy you hand out, and '
            'the chart follows.',
        quorumHave: have,
        quorumNeeded: needed,
        onBroadcast: (signedPsbt) =>
            _broadcastFromDialog(ctx, walletId, signedPsbt),
      ),
    );
  }

  /// Liquid multisig outcome: this wallet signed what it could, and the PSET
  /// now needs the other co-signers.
  void _showLiquidCosignDialog(
    String walletId,
    String pset,
    int have,
    int needed,
  ) {
    showAppDialog<void>(
      context,
      builder: (ctx) => PsetHandoffSheet(
        pset: pset,
        have: have,
        needed: needed,
        onBroadcast: (signed) =>
            _broadcastPsetFromDialog(ctx, walletId, signed),
      ),
    );
  }

  Future<void> _broadcastPsetFromDialog(
    BuildContext ctx,
    String walletId,
    String signedPset,
  ) async {
    Navigator.of(ctx).pop();
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      final txid = await _bridge.broadcastPset(walletId, signedPset);
      if (!mounted) return;
      setState(() => _sending = false);
      _showSuccess(txid);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _broadcastFromDialog(
    BuildContext ctx,
    String walletId,
    String signedPsbt,
  ) async {
    Navigator.of(ctx).pop();
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      final txid = await _bridge.broadcastSignedPsbt(
        walletId: walletId,
        psbtBase64: signedPsbt,
      );
      if (!mounted) return;
      setState(() {
        _sending = false;
        _failedBroadcast = null;
      });
      _showSuccess(txid);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.toString();
          // The signatures are still valid — keep the signed PSBT so the
          // user can retry or export it instead of re-signing from scratch.
          _failedBroadcast = (walletId, signedPsbt);
        });
      }
    }
  }

  /// Retry broadcasting the signed transaction kept from a failed attempt.
  Future<void> _retryBroadcast() async {
    final failed = _failedBroadcast;
    if (failed == null) return;
    final (walletId, signedPsbt) = failed;
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      final txid = await _bridge.broadcastSignedPsbt(
        walletId: walletId,
        psbtBase64: signedPsbt,
      );
      if (!mounted) return;
      setState(() {
        _sending = false;
        _failedBroadcast = null;
      });
      _showSuccess(txid);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _copyFailedBroadcastPsbt() async {
    final failed = _failedBroadcast;
    if (failed == null) return;
    await Clipboard.setData(ClipboardData(text: failed.$2));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Signed transaction copied'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _showSuccess(String txid) {
    _syncAfterBroadcast();

    // Capture before the reset wipes it — the recap needs the preview data.
    final preview = _preview;
    _showSuccessDialog(txid, preview);
    _resetWizard();
  }

  /// The wallet is stale the instant a broadcast succeeds — balances read
  /// wrong and the spent UTXOs could be re-selected on the next send. Kick
  /// off a background sync on the shell's footer/bumpSync path; a failure is
  /// tolerated (the footer shows the sync state).
  void _syncAfterBroadcast() {
    if (!mounted) return;
    final appState = context.read<AppState>();
    final syncWalletId = appState.activeWalletId;
    if (syncWalletId != null) {
      appState.setSyncState(SyncState.syncing);
      unawaited(
        _bridge
            .syncWallet(syncWalletId)
            .then((o) => applyWalletSync(appState, _bridge, syncWalletId, o))
            .catchError((Object e) {
              debugPrint('[send] post-broadcast sync failed: $e');
              appState.setSyncState(SyncState.error);
              appState.bumpSync();
            }),
      );
    }
  }

  void _showSuccessDialog(String txid, TxPreview? preview) {
    if (preview != null) {
      showTxSuccessDialog(
        context,
        txid: txid,
        preview: preview,
        ticker: _isBtc ? 'BTC' : 'LBTC',
        // Activity opens this transaction's detail as soon as a sync lists
        // it (the one started just above).
        onViewInActivity: () {
          if (mounted) context.go('${AppRoutes.history}?tx=$txid');
        },
      );
    } else {
      // No preview available (should not happen) — minimal fallback.
      final phone = AppLayout.isPhone(context);
      showAppDialog<void>(
        context,
        builder: (ctx) => AppDialog(
          title: const Text('Sent'),
          content: SizedBox(
            width: phone ? double.infinity : 480,
            child: CodeBox(value: txid, label: 'TxID'),
          ),
          actions: [
            PrimaryButton(
              label: 'Done',
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      );
    }
  }

  // ── build ───────────────────────────────────────────────────────────────────

  static const double _columnMaxWidth = 720;

  @override
  Widget build(BuildContext context) {
    final phone = AppLayout.isPhone(context);
    final cosign = _kind == _TxKind.cosign;
    final pad = AppSpacing.pagePadding(context);
    final app = context.watch<AppState>();
    final watchOnly = app.isActiveWalletHardware && app.hwWatchOnly;
    final chain = _isBtc ? 'Bitcoin' : 'Liquid';
    final steps = _Stage.values
        .where(
          (step) => _stage == _Stage.network || _isBtc || step != _Stage.fees,
        )
        .toList();
    String subtitle(_Stage step) => switch (step) {
      _Stage.network => 'Send a payment or add your signature.',
      _Stage.recipients => '$chain · Who are you paying?',
      _Stage.coins =>
        _isBtc
            ? 'Bitcoin · You decide which coins to spend.'
            : 'Liquid · Choose coins for payments and the LBTC fee.',
      _Stage.fees => '$chain · Network fee',
      _Stage.review => '$chain · Check every address before you sign',
    };
    final body = cosign
        ? _cosignChildren(phone, watchOnly)
        : _stage == _Stage.review
        ? _reviewChildren(phone)
        : _composeChildren(phone, watchOnly);

    final header = cosign
        ? null
        : StepHeader(
            currentStep: steps.indexOf(_stage) + 1,
            totalSteps: steps.length,
            title: _stage.title,
            subtitle: subtitle(_stage),
            variants: [
              for (final step in steps)
                StepHeaderVariant(step.title, subtitle(step)),
            ],
          );
    final gap = phone ? AppSpacing.lg : AppSpacing.xl;
    final footer = cosign || _stage == _Stage.network ? null : _footer(phone);

    return Scaffold(
      body: PageBackground.flat(
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: pad),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _columnMaxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        // Leave space for the focused field on a small phone
                        // with its keyboard up. Otherwise only the body scrolls.
                        final pin = constraints.maxHeight >= 280;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (pin) ...[SizedBox(height: pad), ?header],
                            Expanded(
                              child: SingleChildScrollView(
                                key: ValueKey((_stage, cosign)),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (!pin) ...[
                                      SizedBox(height: pad),
                                      ?header,
                                    ],
                                    if (!cosign) SizedBox(height: gap),
                                    ...body,
                                    SizedBox(height: gap),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  if (footer != null) ...[
                    Divider(height: 1, color: AppScheme.of(context).edge),
                    Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: phone ? AppSpacing.md : AppSpacing.xl,
                      ),
                      child: footer,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// "Watch-only mode": the device is not connected, so nothing can be
  /// signed until it is.
  Widget _watchOnlyBanner() => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.lg),
    child: WarningBanner(
      title: 'Watch-only mode',
      message:
          'This wallet was opened without its device. Browsing works '
          'offline; connect and unlock the device to sign and send.',
      action: SecondaryButton(
        label: 'Connect',
        icon: Icons.usb_outlined,
        onPressed: () => _ensureDeviceConnected(),
      ),
    ),
  );

  /// A payjoin of this wallet still under way, and the way back to it.
  Widget _payjoinBanner(PayjoinSession p) {
    // The same words as its row in Activity.
    final state = payjoinStateWords(p);
    final where = '${state[0].toLowerCase()}${state.substring(1)}';
    final to = p.address.length > 20
        ? '${p.address.substring(0, 12)}…${p.address.substring(p.address.length - 6)}'
        : p.address;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: InfoBanner(
        title: 'A payjoin is under way',
        message:
            'Payjoin · ${PriceService.formatUnit(p.amountSats, sat: context.read<AppState>().useSats)} '
            'to $to · $where',
        action: SecondaryButton(
          label: 'Continue',
          onPressed: _sending ? null : () => _resumePayjoin(p),
        ),
      ),
    );
  }

  // ── Cosign ──────────────────────────────────────────────────────────────────

  /// What the co-sign mode is called. One name on every wallet and both
  /// chains: it takes a Bitcoin PSBT or a Liquid PSET alike, and asks which
  /// inside.
  String get _cosignTitle => 'Cosign a transaction';

  List<Widget> _cosignChildren(bool phone, bool watchOnly) => [
    // Desktop only: on a phone the shell header's arrow leaves the mode.
    if (!phone) ...[
      Align(
        alignment: Alignment.centerLeft,
        child: GhostButton(
          label: 'Back to send',
          icon: Icons.arrow_back_outlined,
          onPressed: _leaveCosign,
        ),
      ),
      const SizedBox(height: AppSpacing.md),
    ],
    PageHeader(
      title: _cosignTitle,
      subtitle: phone ? null : 'Review and sign a partially signed transaction',
    ),
    if (watchOnly) _watchOnlyBanner(),
    // Keyed so leaving and re-entering the mode rebuilds the view rather
    // than carrying a loaded PSBT — and its Sign buttons — across the change.
    CosignView(key: ValueKey(_kind), bridge: _bridge),
  ];

  // ── Compose ─────────────────────────────────────────────────────────────────

  List<Widget> _composeChildren(bool phone, bool watchOnly) {
    final s = AppScheme.of(context);
    final network = _stage == _Stage.network;
    final recipients = _stage == _Stage.recipients;
    return [
      if (watchOnly) _watchOnlyBanner(),
      if (network) ...[
        for (final p in _openPayjoins) _payjoinBanner(p),
        if (_isMultisigWallet)
          Text(
            'Builds a partial transaction for your co-signers',
            style: AppTypography.caption.copyWith(color: s.inkSecondary),
          ),
        if (_loadingAssets)
          const Center(child: CircularProgressIndicator())
        else if (_selectedAsset == null)
          const Text('This wallet holds nothing that can be sent from here')
        else
          for (final ticker in ['BTC', 'LBTC'])
            if (_assets.where((a) => a.ticker == ticker).firstOrNull
                case final asset?)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: _SendChoice(
                  leading: AssetLogo(
                    ticker: ticker,
                    size: AssetLogo.networkSize,
                  ),
                  title: ticker == 'BTC' ? 'Bitcoin' : 'Liquid',
                  subtitle: maskAmount(context, _balanceDisplay(asset)),
                  onTap: () => _selectNetwork(asset),
                ),
              ),
        Divider(color: s.edge, height: AppSpacing.xl),
        const SizedBox(height: AppSpacing.md),
        _SendChoice(
          icon: Icons.draw_outlined,
          title: _cosignTitle,
          subtitle: 'Add your signature to a PSBT or PSET',
          onTap: _startCosign,
        ),
      ] else if (recipients) ...[
        if (_manualInputs && !_loadingUtxos) ...[
          if (_selectionChanged || _utxoLoadFailed)
            const Text(
              'Selected coins unavailable. Choose inputs again in Coins.',
            )
          else if (_selectedUtxos.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SelectionFigure(count: SelectionCount(_selectedUtxos)),
              ),
            ),
          const SizedBox(height: AppSpacing.md),
        ],
        for (var i = 0; i < _outputs.length; i++) ...[
          _recipientCard(i, phone),
          const SizedBox(height: AppSpacing.md),
        ],
        SecondaryButton(
          label: 'Add recipient',
          isFullWidth: true,
          icon: Icons.person_add_alt_1_outlined,
          onPressed: () => setState(() => _outputs.add(_OutputDraft())),
        ),
        if (_outputs.length > 1) ...[
          const SizedBox(height: AppSpacing.sm),
          ..._totalLines(phone),
        ],
      ] else if (_stage == _Stage.coins)
        ..._coinsStep()
      else if (_isBtc)
        FeeSelector(
          controller: _feeCtrl,
          network: _feeNetwork,
          rates: _feeRates,
          onRates: (rates) => setState(() {
            _rates = rates;
            _ratesNetwork = _feeNetwork;
          }),
          onChanged: () => setState(() {}),
          // Approximate a native SegWit payment until the engine builds
          // the real inputs, scripts and change output at Review.
          estimatedVsize:
              11 +
              68 * (_manualInputs ? _selectedUtxos.length : 1) +
              31 * (_outputs.length + (_hasMaxOutput ? 0 : 1)),
        ),
      if (_error != null) ...[
        const SizedBox(height: AppSpacing.lg),
        DangerBanner(message: _error!),
      ],
    ];
  }

  /// Switch the chain the transaction is built on — what the old Network
  /// step did.
  void _selectNetwork(AssetBalance a) {
    setState(() {
      if (_selectedAsset?.assetId != a.assetId) {
        _feeCtrl.text = '3';
        // Chain changed: coin selection, output assets, and previews no
        // longer apply — start the recipient list fresh.
        _clearInputs();
        _preview = null;
        for (final o in _outputs) {
          o.dispose();
        }
        _outputs
          ..clear()
          ..add(_OutputDraft());
      }
      _selectedAsset = a;
      _stage = _Stage.recipients;
      _error = null;
    });
  }

  /// Why an amount that has been typed cannot be sent, or null.
  String? _amountProblem(_OutputDraft o) {
    if (o.sendMax || o.amountCtrl.text.trim().isEmpty) return null;
    final sats = _amountSatsOf(o);
    if (sats == null) return 'Not a valid amount';
    if (sats <= 0) return 'Enter an amount above zero';
    return null;
  }

  // The backend can format LBTC amounts with a plain BTC suffix.
  String _balanceDisplay(AssetBalance asset) => asset.ticker == 'LBTC'
      ? asset.displayAmount.replaceFirst(RegExp(r'\bBTC\b'), 'LBTC')
      : asset.displayAmount;

  /// The row asset's balance, for BTC / LBTC rows. A token's field takes base
  /// units while its balance is shown in display units, so a token row says
  /// nothing here rather than put two scales side by side.
  String? _availableText(_OutputDraft o) {
    final a = _rowAsset(o);
    if (a == null || !_rowIsBtcLike(o)) return null;
    return 'Available ${_balanceDisplay(a)}';
  }

  Widget _recipientCard(int i, bool phone) {
    final s = AppScheme.of(context);
    final o = _outputs[i];
    final multi = _outputs.length > 1;
    final problem = _amountProblem(o);
    final approx = problem == null ? _equivalentText(o) : null;

    return FormCard(
      title: multi ? 'Recipient ${i + 1}' : 'Recipient',
      trailing: multi
          ? _IconAction(
              icon: Icons.close_outlined,
              tooltip: 'Remove recipient',
              onTap: () => setState(() {
                _outputs[i].dispose();
                _outputs.removeAt(i);
              }),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Per-output asset — Liquid only: one transaction can pay LBTC and
          // tokens to different recipients at once.
          if (!_isBtc && _liquidSpendable.length > 1) ...[
            const _FieldLabel('Asset'),
            _assetSelector(i),
            const SizedBox(height: AppSpacing.lg),
          ],
          const _FieldLabel('Address'),
          TextField(
            controller: o.addressCtrl,
            style: AppTypography.mono,
            // An address is not prose: no autocorrect, no suggestions, no
            // capitalisation — a "corrected" bech32 string is a different
            // address. No-ops on desktop.
            keyboardType: TextInputType.visiblePassword,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.none,
            // Phone: let the whole address show, wrapped, so it can be
            // checked in place; Enter never inserts a newline.
            maxLines: phone ? null : 1,
            textInputAction: phone ? TextInputAction.done : null,
            inputFormatters: phone
                ? [FilteringTextInputFormatter.deny(RegExp(r'[\r\n]'))]
                : null,
            decoration: InputDecoration(
              hintText: 'Paste, scan or type',
              suffixIcon: phone ? null : _addressActions(i),
            ),
            // A payment link pasted straight into the field (⌘V never goes
            // through the paste button) resolves to address + amount on the
            // spot. Setting the controller does not re-enter onChanged, so
            // this runs once: after it the field holds a bare address.
            onChanged: (v) {
              if (PaymentUri.isPaymentUri(v)) return _applyAddressInput(i, v);
              setState(() {
                // Edited away from the link's address: the link — and its
                // payjoin — no longer applies.
                if (o.linkInfo case final link? when v.trim() != link.address) {
                  o.dropLink();
                }
              });
            },
          ),
          // What the link's payjoin will do with this payment — or why not.
          if (_payjoinCheckOf(o).line case final line?) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              line,
              style: AppTypography.caption.copyWith(color: s.inkSecondary),
            ),
          ],
          if (phone) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: _addressActionStrip(i),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          _FieldLabel('Amount', trailing: _availableText(o)),
          TextField(
            controller: o.amountCtrl,
            // Max owns the field while engaged — tap it again to edit.
            enabled: !o.maxEngaged,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: AppTypography.numeric,
            decoration: InputDecoration(
              hintText: o.sendMax
                  ? 'Everything after the fee'
                  : o.fiatInput
                  ? '0.00'
                  : (_rowIsBtcLike(o) ? '0.00000000' : '0'),
              suffixIcon: Padding(
                padding: const EdgeInsets.only(left: AppSpacing.xs),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MaxToggle(
                      engaged: o.maxEngaged,
                      onTap: () => _toggleMax(i),
                    ),
                    // The unit — and, on a BTC/LBTC row with a price, the
                    // flip to fiat and back.
                    UnitChip(
                      label: o.fiatInput
                          ? PriceService.instance.currency
                          : _rowTicker(o),
                      other: _canToggleFiat(o)
                          ? (o.fiatInput
                                ? _rowTicker(o)
                                : PriceService.instance.currency)
                          : null,
                      onTap: _canToggleFiat(o) ? () => _toggleFiat(i) : null,
                    ),
                  ],
                ),
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (problem != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              problem,
              style: AppTypography.caption.copyWith(color: s.danger),
            ),
          ] else if (approx != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              approx,
              style: AppTypography.numericSmall.copyWith(color: s.inkFaint),
            ),
          ],
        ],
      ),
    );
  }

  /// The Liquid asset a row pays: logo, name and balance per option.
  Widget _assetSelector(int i) {
    final s = AppScheme.of(context);
    String nameOf(AssetBalance a) => a.ticker == 'LBTC'
        ? 'LBTC'
        : AssetRegistryService.instance.displayTicker(a);
    return DropdownButtonFormField<String>(
      initialValue: _rowAsset(_outputs[i])?.assetId,
      decoration: const InputDecoration(hintText: 'Choose asset'),
      // The value fills the field and a long ticker + amount ellipsises
      // instead of overflowing.
      isExpanded: true,
      items: [
        for (final a in _liquidSpendable)
          DropdownMenuItem(
            value: a.assetId,
            child: Row(
              children: [
                AssetLogo(ticker: a.ticker, size: 20),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    nameOf(a),
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.body.copyWith(color: s.ink),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: Text(
                    a.displayAmount,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.numericSmall.copyWith(
                      color: s.inkSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
      onChanged: (id) => setState(() {
        _outputs[i].asset = _liquidSpendable
            .where((a) => a.assetId == id)
            .firstOrNull;
        // Units changed meaning — the old amount no longer applies.
        _clearMax(_outputs[i]);
        _outputs[i].fiatInput = false;
        _outputs[i].amountCtrl.clear();
      }),
    );
  }

  /// One "Total BTC" (or other ticker) line per asset across the recipients, and a note
  /// for a Max recipient, whose amount only the preview knows.
  List<Widget> _totalLines(bool phone) {
    final s = AppScheme.of(context);
    final labelStyle = AppTypography.caption.copyWith(color: s.inkSecondary);
    final valueStyle = AppTypography.numericSmall.copyWith(color: s.ink);
    return [
      for (final entry in _totalsByTicker.entries)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Total ${entry.key}', style: labelStyle),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: phone
                    // Coin on one line, the fiat reading under it: side by
                    // side they wrapped at "· ≈" on a phone column.
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            _totalCoinText(entry.key, entry.value),
                            textAlign: TextAlign.end,
                            style: valueStyle,
                          ),
                          if (_totalFiatText(entry.key, entry.value)
                              case final fiat?)
                            Text(
                              fiat,
                              textAlign: TextAlign.end,
                              style: AppTypography.numericSmall.copyWith(
                                color: s.inkFaint,
                              ),
                            ),
                        ],
                      )
                    : Text(
                        switch (_totalFiatText(entry.key, entry.value)) {
                          final fiat? =>
                            '${_totalCoinText(entry.key, entry.value)} · $fiat',
                          null => _totalCoinText(entry.key, entry.value),
                        },
                        textAlign: TextAlign.end,
                        style: valueStyle,
                      ),
              ),
            ],
          ),
        ),
      if (_hasMaxOutput)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            children: [
              Text('Max recipient', style: labelStyle),
              const Spacer(),
              Text(
                'Set at review',
                style: AppTypography.caption.copyWith(color: s.inkFaint),
              ),
            ],
          ),
        ),
    ];
  }

  // ── Coins ───────────────────────────────────────────────────────────────────

  void _afterCoins() {
    if (_isBtc) {
      setState(() => _stage = _Stage.fees);
    } else {
      _review();
    }
  }

  void _chooseCoins() {
    setState(() => _manualInputs = true);
    if (_utxos.isEmpty) _loadUtxos();
  }

  List<Widget> _coinsStep() {
    final s = AppScheme.of(context);
    if (!_manualInputs) {
      return [
        _SendChoice(
          icon: Icons.auto_awesome_outlined,
          title: 'Select automatically',
          subtitle: _isBtc
              ? 'Templar picks the coins to cover your payment and fee.'
              : 'Liquid selects the coins for this payment automatically.',
          selected: true,
          onTap: _afterCoins,
        ),
        const SizedBox(height: AppSpacing.md),
        _SendChoice(
          leading: const _CoinStack(),
          title: 'Choose coins',
          subtitle:
              'Pick your own UTXOs to keep funds from different addresses separate.',
          onTap: _chooseCoins,
        ),
      ];
    }
    final selection = SelectionCount(_selectedUtxos);
    return [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: AppSpacing.sm,
        children: [
          Text(
            !_isBtc
                ? 'Include LBTC for the network fee'
                : _hasMaxOutput
                ? 'Spend the selected coins'
                : 'Needed · ${_fmtAmount(_outputsTotal)} + fee',
            style: AppTypography.numeric.copyWith(color: s.ink),
          ),
          GhostButton(
            label: 'Back to automatic',
            icon: Icons.auto_awesome_outlined,
            onPressed: () => setState(() => _manualInputs = false),
          ),
        ],
      ),
      if (_selectionChanged)
        const Text('The selection has changed. Choose coins again.'),
      LinkedAddressesLine(addresses: selection.addresses),
      const SizedBox(height: AppSpacing.lg),
      if (_loadingUtxos)
        const Center(child: CircularProgressIndicator())
      else if (_utxoLoadFailed)
        DangerBanner(
          message: 'Could not load coins',
          action: SecondaryButton(label: 'Retry', onPressed: _loadUtxos),
        )
      else if (_utxos.isEmpty)
        Text(
          'No spendable coins found',
          style: AppTypography.body.copyWith(color: s.inkSecondary),
        )
      else
        UtxoPicker(
          utxos: _utxos,
          initialNotes: _notesView,
          onViewChanged: (notes) => _notesView = notes,
          maxHeight: double.infinity,
          onToggle: (i) {
            final coin = _utxos[i];
            if (coin.isFrozen || coin.isPending || coin.reserved) return;
            setState(() {
              _selectionChanged = false;
              _utxos[i] = coin.copyWith(isSelected: !coin.isSelected);
            });
          },
        ),
    ];
  }

  // ── Footer ──────────────────────────────────────────────────────────────────

  String? get _composeHint {
    if (_stage == _Stage.coins && _manualInputs) {
      if (_loadingUtxos || _utxoLoadFailed || _utxos.isEmpty) return null;
      if (_selectedUtxos.isEmpty) return 'Select at least one coin';
      if (!_coinsReady) return 'Select more coins to cover the amount and fee';
      return null;
    }
    if (_stage != _Stage.recipients) return null;
    for (var i = 0; i < _outputs.length; i++) {
      final o = _outputs[i];
      final who = _outputs.length == 1 ? '' : ' for recipient ${i + 1}';
      if (o.addressCtrl.text.trim().isEmpty) return 'Add an address$who';
      if (!o.sendMax) {
        final sats = _amountSatsOf(o);
        if (sats == null || sats <= 0) return 'Enter an amount$who';
      }
    }
    return null;
  }

  Widget _footer(bool phone) {
    final retry = _failedBroadcast != null;
    final reviewing = _stage == _Stage.review;
    final label = switch (_stage) {
      _Stage.review when retry =>
        _sending ? 'Broadcasting…' : 'Retry broadcast',
      _Stage.review => _sending ? 'Preparing…' : _sendButtonLabel,
      _Stage.coins when !_isBtc => 'Review',
      _Stage.fees => 'Review',
      _ => 'Continue',
    };
    final VoidCallback? advance = switch (_stage) {
      _Stage.network => null,
      _Stage.recipients =>
        _outputSpecs == null
            ? null
            : () => setState(() => _stage = _Stage.coins),
      _Stage.coins => _coinsReady ? _afterCoins : null,
      _Stage.fees => _canReview ? _review : null,
      _Stage.review when retry => _sending ? null : _retryBroadcast,
      _Stage.review => _canSign ? _confirm : null,
    };
    final hint = _composeHint;
    final picking =
        _stage == _Stage.coins && _manualInputs && _selectedUtxos.isNotEmpty;
    final hintText = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (picking)
          FittedBox(
            fit: BoxFit.scaleDown,
            child: SelectionFigure(count: SelectionCount(_selectedUtxos)),
          ),
        if (hint != null)
          Text(
            hint,
            textAlign: TextAlign.center,
            style: AppTypography.caption.copyWith(
              color: AppScheme.of(context).inkSecondary,
            ),
          ),
      ],
    );
    final primary = PrimaryButton(
      label: label,
      large: true,
      isFullWidth: true,
      icon: reviewing ? null : Icons.arrow_forward_outlined,
      onPressed: advance,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (phone && (hint != null || picking)) ...[
          hintText,
          const SizedBox(height: AppSpacing.sm),
        ],
        Row(
          children: [
            SecondaryButton(
              label: 'Back',
              icon: Icons.arrow_back_outlined,
              large: true,
              onPressed: _sending ? null : _previousStep,
            ),
            const SizedBox(width: AppSpacing.md),
            if (phone)
              Expanded(child: primary)
            else ...[
              Expanded(child: hintText),
              const SizedBox(width: AppSpacing.md),
              SizedBox(width: 212, child: primary),
            ],
          ],
        ),
      ],
    );
  }

  // ── Review ──────────────────────────────────────────────────────────────────

  List<Widget> _reviewChildren(bool phone) {
    final s = AppScheme.of(context);
    if (_previewing) {
      return [
        const Padding(
          padding: EdgeInsets.all(AppSpacing.xl),
          child: Center(child: CircularProgressIndicator()),
        ),
        Center(
          child: Text(
            'Building transaction…',
            style: AppTypography.caption.copyWith(color: s.inkSecondary),
          ),
        ),
      ];
    }

    // A broadcast failure after signing is recoverable without re-signing:
    // the signed PSBT was retained, so the footer offers the retry and this
    // offers the copy.
    if (_failedBroadcast != null) {
      return [
        if (_error != null) ...[
          DangerBanner(message: _error!),
          const SizedBox(height: AppSpacing.lg),
        ],
        Text(
          'The transaction is signed — only the broadcast failed. Your '
          'signatures were kept: retry when the network is reachable, or '
          'copy the signed transaction and broadcast it elsewhere.',
          style: AppTypography.body.copyWith(color: s.inkSecondary),
        ),
        const SizedBox(height: AppSpacing.md),
        Align(
          alignment: Alignment.centerLeft,
          child: SecondaryButton(
            label: 'Copy signed transaction',
            icon: Icons.content_copy_outlined,
            isFullWidth: phone,
            onPressed: _copyFailedBroadcastPsbt,
          ),
        ),
      ];
    }

    final preview = _preview;
    if (preview == null) {
      // The preview itself failed: say why and offer to build it again.
      return [
        if (_error != null) ...[
          DangerBanner(message: _error!),
          const SizedBox(height: AppSpacing.lg),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: SecondaryButton(
            label: 'Retry',
            icon: Icons.refresh_outlined,
            onPressed: _buildPreview,
          ),
        ),
      ];
    }

    return [
      // A signing or broadcast error keeps the transaction on screen: the
      // primary below tries again.
      if (_error != null) ...[
        DangerBanner(message: _error!),
        const SizedBox(height: AppSpacing.lg),
      ],
      if (!_isBtc) ...[
        FormCard(
          title: 'Confidential',
          child: Text(
            'Your wallet shows the amounts and assets below. On chain, the spent outpoints, output scripts and LBTC fee are public. Payment and change amounts and assets are hidden.',
            style: AppTypography.bodyOf(
              context,
            ).copyWith(color: s.inkSecondary),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
      // While the transaction is being signed and sent, a stroke in the
      // wallet's colour runs round the flow: this is the thing being worked
      // on. Green is for what landed (the receipt); once it did, nothing
      // runs here behind it.
      LiveEdge(
        mode: _sending && !_payjoinSettled
            ? LiveEdgeMode.working
            : LiveEdgeMode.off,
        color: s.accent,
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
        width: 2,
        child: _TxDiagram(
          preview: preview,
          isBtcLike: _isBtcLike,
          ticker: _selectedAsset?.ticker ?? 'BTC',
          liquid: !_isBtc,
          payjoin: _isBtc && _payjoinActive,
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      if (!_isBtc && preview.outputs.isNotEmpty) ...[
        Material(
          type: MaterialType.transparency,
          child: ExpansionTile(
            title: const Text('On-chain outputs'),
            subtitle: const Text(
              'Public addresses · amounts and assets hidden',
            ),
            children: [
              for (final (index, output) in preview.outputs.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: CodeBox(
                    label: 'Output #$index · Confidential',
                    value: output.publicAddress ?? 'Script unavailable',
                  ),
                ),
              KvRow(label: 'Public network fee', value: preview.feeDisplay),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
      _ReviewSummary(
        rates: _feeRates,
        preview: preview,
        isBtc: _isBtc,
        payjoin: _isBtc && _payjoinOffered
            ? _PayjoinRow(
                on: _payjoinWanted,
                allowanceSats: preview.payjoinFeeAllowanceSats,
                deviceAsksTwice: _isHardwareWallet,
                onChanged: _sending
                    ? null
                    : (v) => setState(() => _payjoinWanted = v),
              )
            : null,
      ),
    ];
  }

  // ── Address helpers ─────────────────────────────────────────────────────────

  /// Toggle Max on a row — engaging and disengaging both work, for tokens as
  /// well as BTC/LBTC. Disengaging restores the amount that Max replaced.
  void _toggleMax(int i) {
    final o = _outputs[i];
    setState(() {
      if (o.maxEngaged) {
        _clearMax(o);
        return;
      }
      if (_rowIsBtcLike(o)) {
        // Only one row can drain the wallet: a second would have nothing left
        // to take. Disengaging the others restores their amounts.
        for (final other in _outputs) {
          if (!identical(other, o) &&
              other.maxEngaged &&
              _rowIsBtcLike(other)) {
            _clearMax(other);
          }
        }
      }
      o.amountBeforeMax = o.amountCtrl.text;
      o.maxEngaged = true;
      if (_rowIsBtcLike(o)) {
        // Drain: the backend resolves the amount once it knows the fee.
        o.sendMax = true;
        o.amountCtrl.clear();
      } else {
        // The fee is paid in LBTC, so a token Max is just the whole balance —
        // a number we can show right now.
        o.sendMax = false;
        o.amountCtrl.text = '${_rowAsset(o)?.amount ?? 0}';
      }
    });
  }

  /// Disengage Max on a row and put back whatever it replaced. Call inside a
  /// [setState]; it only mutates.
  void _clearMax(_OutputDraft o) {
    o.maxEngaged = false;
    o.sendMax = false;
    o.amountCtrl.text = o.amountBeforeMax ?? '';
    o.amountBeforeMax = null;
  }

  /// Fills a row from text that arrived whole — pasted, scanned, or dropped
  /// into the field in one go.
  ///
  /// A `bitcoin:` / `liquidtestnet:` payment link carries the amount beside
  /// the address, so the row takes both and the field is left holding the
  /// address alone: the recipient asked for a figure, and copying it across
  /// by eye is the step that puts a digit in the wrong place. A Max still
  /// engaged is stood down — an amount was named, so "everything" is no
  /// longer what is being sent.
  void _applyAddressInput(int i, String text) {
    final o = _outputs[i];
    final req = PaymentUri.parse(text);
    setState(() {
      o.dropLink();
      if (req == null) {
        o.addressCtrl.text = text.trim();
        return;
      }
      o.addressCtrl.text = req.address;
      if (req.amountSats case final sats?) {
        _clearMax(o);
        o.fiatInput = false;
        o.amountCtrl.text = AmountUnits.coinText(sats);
      }
    });
    // A bitcoin: link can carry more than the address and the amount — a
    // payjoin endpoint above all. The engine reads it whole, the way it
    // will when the payment starts, and the row keeps the link as it came.
    final raw = text.trim();
    if (req != null &&
        raw.toLowerCase().startsWith('${PaymentUri.bitcoinScheme}:')) {
      unawaited(_readLink(o, raw));
    }
  }

  /// The engine's reading of a bitcoin: link, kept on its row while the row
  /// still pays the link's address. An engine that cannot read it leaves
  /// the row a plain payment, as before.
  Future<void> _readLink(_OutputDraft o, String raw) async {
    final PaymentLink link;
    try {
      link = await _bridge.parseBitcoinUri(raw);
    } catch (_) {
      return;
    }
    if (!mounted || !_outputs.contains(o)) return;
    if (o.addressCtrl.text.trim() != link.address) return;
    setState(() {
      o.link = raw;
      o.linkInfo = link;
      _payjoinWanted = true;
    });
  }

  Future<void> _pasteAddress(int i) async {
    final data = await Clipboard.getData('text/plain');
    if (data?.text != null && mounted) {
      _applyAddressInput(i, data!.text!);
    }
  }

  /// Camera scan into a row's address field. Plain-text QRs (addresses and
  /// payment links) come back as `descriptor`.
  Future<void> _scanAddress(int i) async {
    final outcome = await showUrScannerDialog(
      context,
      expectPsbt: false,
      title: 'Scan recipient address',
    );
    final value = outcome?.descriptor ?? outcome?.psbtBase64;
    if (value == null || value.isEmpty || !mounted) return;
    _applyAddressInput(i, value);
  }

  /// "Use my own address": one window — the next unused address and every
  /// one that already received, each under the label Receive gave it (handy
  /// when steering change to yourself). A sheet on a phone.
  Future<void> _pickMyAddress(int i) async {
    final address = await showOwnAddressPicker(
      context,
      bridge: _bridge,
      walletId: _walletId,
      asset: _isBtc ? 'BTC' : 'LBTC',
      useSats: context.read<AppState>().useSats,
    );
    if (address == null || !mounted) return;
    setState(() {
      _outputs[i]
        ..addressCtrl.text = address
        ..dropLink();
    });
  }

  /// Phone: the address field keeps its whole width for the address and the
  /// actions sit under it as labelled buttons — tooltips do not exist on
  /// touch, and three 48 dp icon buttons would eat half the field.
  Widget _addressActionStrip(int i) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        if (cameraScanSupported)
          SecondaryButton(
            label: 'Scan',
            icon: Icons.qr_code_scanner_outlined,
            dense: true,
            onPressed: () => _scanAddress(i),
          ),
        SecondaryButton(
          label: 'Paste',
          icon: Icons.content_paste_outlined,
          dense: true,
          onPressed: () => _pasteAddress(i),
        ),
        SecondaryButton(
          label: 'My address',
          icon: Icons.account_balance_wallet_outlined,
          dense: true,
          onPressed: () => _pickMyAddress(i),
        ),
      ],
    );
  }

  /// Desktop: scan, paste and use-my-address as small icon buttons at the
  /// field's trailing edge, each with its tooltip.
  Widget _addressActions(int i) {
    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.xs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cameraScanSupported)
            _IconAction(
              icon: Icons.qr_code_scanner_outlined,
              tooltip: 'Scan QR',
              onTap: () => _scanAddress(i),
            ),
          _IconAction(
            icon: Icons.content_paste_outlined,
            tooltip: 'Paste',
            onTap: () => _pasteAddress(i),
          ),
          _IconAction(
            icon: Icons.account_balance_wallet_outlined,
            tooltip: 'Use my own address',
            onTap: () => _pickMyAddress(i),
          ),
        ],
      ),
    );
  }

  /// A "Total BTC" figure: the coin amount; tokens are their base units.
  String _totalCoinText(String ticker, int amount) =>
      (ticker == 'BTC' || ticker == 'LBTC')
      ? '${AmountUnits.coinText(amount)} $ticker'
      : '$amount $ticker';

  /// The fiat reading of a BTC/LBTC total, when a price is known.
  String? _totalFiatText(String ticker, int amount) {
    if (ticker != 'BTC' && ticker != 'LBTC') return null;
    final price = PriceService.instance;
    if (!price.hasPrice) return null;
    return '≈ ${price.symbol}${AmountUnits.fiatText(amount, price.btcPrice)}';
  }
}

/// A miniature of the banknotes in the picker.
class _CoinStack extends StatelessWidget {
  const _CoinStack();

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: AppLayout.isPhone(context) ? 44 : 52,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Transform.translate(
          offset: const Offset(-2, -6),
          child: Transform.rotate(
            angle: -0.22,
            child: const MiniNote(
              tier: BanknoteTier.small,
              seed: 1,
              tight: true,
            ),
          ),
        ),
        Transform.translate(
          offset: const Offset(2, 6),
          child: Transform.rotate(
            angle: 0.12,
            child: const MiniNote(tier: BanknoteTier.big, seed: 2, tight: true),
          ),
        ),
      ],
    ),
  );
}

/// The whole row is a target, including the space around the logo.
class _SendChoice extends StatelessWidget {
  const _SendChoice({
    this.leading,
    this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.selected = false,
  }) : assert((leading == null) != (icon == null));

  final Widget? leading;
  final IconData? icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    const size = AssetLogo.networkSize;
    final radius = BorderRadius.circular(AppSpacing.radiusLg);
    return Semantics(
      button: true,
      selected: selected ? true : null,
      child: Material(
        color: s.panel,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: selected ? s.accent : s.edge),
          borderRadius: radius,
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          hoverColor: s.hover,
          child: Padding(
            padding: EdgeInsets.all(phone ? AppSpacing.lg : AppSpacing.xl),
            child: Row(
              children: [
                leading ??
                    Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        color: s.wash(s.accent),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, size: 22, color: s.accentGlyph),
                    ),
                SizedBox(width: phone ? AppSpacing.md : AppSpacing.cardPadding),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style:
                            (phone
                                    ? AppTypography.sectionTitle
                                    : AppTypography.galleryTitle)
                                .copyWith(color: s.ink),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        subtitle,
                        style:
                            (phone
                                    ? AppTypography.body
                                    : AppTypography.bodyLarge)
                                .copyWith(color: s.inkSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Icon(
                  selected ? Icons.check_circle_outline : Icons.chevron_right,
                  color: selected ? s.accentGlyph : s.inkSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Formatting ────────────────────────────────────────────────────────────────

/// `3` for a whole rate, `2.5` otherwise.
String _fmtRate(double rate) => rate == rate.roundToDouble()
    ? rate.toStringAsFixed(0)
    : rate.toStringAsFixed(1);

/// `1,734,567` — sats are grouped (design.md, "Type").
String _groupDigits(int n) {
  final digits = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

// ── Field label ───────────────────────────────────────────────────────────────

/// A field's label: an `eyebrow` above it, never floating inside, with an
/// optional quiet fact on the right (the balance above an amount).
class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label, {this.trailing});

  final String label;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final t = trailing;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            label,
            style: AppTypography.eyebrow.copyWith(color: s.inkSecondary),
          ),
          if (t != null) ...[
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                t,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.numericSmall.copyWith(color: s.inkFaint),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── Small icon action ─────────────────────────────────────────────────────────

/// An icon button at a field's edge or a card's corner: 32 square on the
/// desktop with a 16 px glyph, a 48 dp target on a phone. Hover is a surface
/// step and the accent on the glyph, keyboard focus a ring, and the tooltip
/// names the action.
class _IconAction extends StatefulWidget {
  const _IconAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_IconAction> createState() => _IconActionState();
}

class _IconActionState extends State<_IconAction> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final side = phone ? AppLayout.minTouchTarget : AppSpacing.xxl;
    final button = AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.instant),
      curve: AppMotion.settle,
      width: side,
      height: side,
      decoration: BoxDecoration(
        color: _hover ? s.hover : Colors.transparent,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      ),
      foregroundDecoration: _focus
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
              border: Border.all(color: s.focus, width: 2),
            )
          : null,
      child: Icon(
        widget.icon,
        size: phone ? 20 : AppSpacing.iconSmall,
        // Under the pointer the glyph takes the accent, as every icon
        // control does.
        color: _hover ? s.accentGlyph : s.inkSecondary,
      ),
    );
    final tappable = Semantics(
      button: true,
      label: widget.tooltip,
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: button,
        ),
      ),
    );
    if (phone) return tappable;
    return Tooltip(message: widget.tooltip, child: tappable);
  }
}

// ── Max toggle ────────────────────────────────────────────────────────────────

/// The Max affordance on an amount field: a quiet text button that is a real
/// two-state toggle. Engaged it takes the selected surface and the primary
/// ink, so "is Max on?" is answerable at a glance; tapping again turns it
/// off.
class _MaxToggle extends StatefulWidget {
  const _MaxToggle({required this.engaged, required this.onTap});

  final bool engaged;
  final VoidCallback onTap;

  @override
  State<_MaxToggle> createState() => _MaxToggleState();
}

class _MaxToggleState extends State<_MaxToggle> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final on = widget.engaged;
    final phone = AppLayout.isPhone(context);
    final chip = AnimatedContainer(
      duration: AppMotion.of(context, AppMotion.instant),
      curve: AppMotion.settle,
      height: AppSpacing.xl,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      decoration: BoxDecoration(
        color: on ? s.selected : (_hover ? s.hover : Colors.transparent),
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(color: on ? s.edgeStrong : Colors.transparent),
      ),
      foregroundDecoration: _focus
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
              border: Border.all(color: s.focus, width: 2),
            )
          : null,
      child: Text(
        'Max',
        style: AppTypography.label.copyWith(
          color: on || _hover ? s.ink : s.inkSecondary,
        ),
      ),
    );
    final tappable = Semantics(
      button: true,
      toggled: on,
      label: 'Max',
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hover = v),
        onShowFocusHighlight: (v) => setState(() => _focus = v),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          // Touch: the whole 48 dp slot taps, not just the 24 dp chip.
          child: phone
              ? ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: AppLayout.minTouchTarget,
                    minHeight: AppLayout.minTouchTarget,
                  ),
                  child: Center(child: chip),
                )
              : chip,
        ),
      ),
    );
    if (phone) return tappable;
    return Tooltip(
      message: on
          ? 'Max is on — tap to type an amount'
          : 'Send the whole balance',
      child: tappable,
    );
  }
}

// ── Transaction diagram (the flow) ────────────────────────────────────────────

/// The previewed transaction as a [TxFlowDiagram]: the coins it spends, each
/// payment, the change, the fee.
class _TxDiagram extends StatelessWidget {
  const _TxDiagram({
    required this.preview,
    required this.isBtcLike,
    required this.ticker,
    required this.liquid,
    this.payjoin = false,
  });

  final TxPreview preview;
  final bool isBtcLike;
  final String ticker;
  final bool liquid;

  /// A payjoin: the receiver's coin, which joins after the payment is
  /// signed, keeps its place among the inputs — dashed, not yet there.
  final bool payjoin;

  String _fmt(int sats) {
    if (isBtcLike) return '${(sats / 1e8).toStringAsFixed(8)} $ticker';
    return '$sats $ticker';
  }

  /// Per-output amount: the backend's precision-aware display when present
  /// (Liquid multi-asset), else the transaction-level format.
  String _fmtIo(TxIo io) {
    if (io.amountDisplay != null) return io.amountDisplay!;
    if (io.ticker != null) return '${io.amountSats} ${io.ticker}';
    return _fmt(io.amountSats);
  }

  @override
  Widget build(BuildContext context) => TxFlowDiagram(
    liquid: liquid,
    inputs: preview.inputs.isEmpty
        ? const [
            TxFlowEntry(
              role: TxFlowRole.autoInput,
              title: 'Chosen automatically',
              amount: 'Confidential',
              mono: false,
            ),
          ]
        : [
            for (final i in preview.inputs)
              TxFlowEntry(
                role: TxFlowRole.input,
                title: liquid ? i.outpoint ?? i.address : i.address,
                amount: _fmtIo(i),
              ),
            if (payjoin)
              const TxFlowEntry(
                role: TxFlowRole.input,
                tag: 'Receiver',
                title: 'The receiver\'s coin',
                amount: 'Joins after you sign',
                mono: false,
                placeholder: true,
              ),
          ],
    outputs: [
      for (final o in preview.outputs)
        TxFlowEntry(
          role: o.isChange ? TxFlowRole.change : TxFlowRole.recipient,
          title: o.address,
          amount: _fmtIo(o),
        ),
      TxFlowEntry(
        role: TxFlowRole.fee,
        title: 'Network fee',
        amount: preview.feeDisplay,
        mono: false,
      ),
    ],
  );
}

// ── Review summary ────────────────────────────────────────────────────────────

/// The figures under the flow, one per row: amount, fee and its rate, size,
/// the confirmation target, and the total set apart under a hairline.
class _ReviewSummary extends StatelessWidget {
  const _ReviewSummary({
    required this.rates,
    required this.preview,
    required this.isBtc,
    this.payjoin,
  });
  final FeeRates rates;
  final TxPreview preview;
  final bool isBtc;

  /// The Payjoin row, when the payment's link asks for one.
  final Widget? payjoin;

  /// The same thresholds as the fee presets: a target, not a promise.
  String get _eta {
    if (!isBtc) return '~1 min';
    if (preview.feeRate >= rates.fast) return '~10 min';
    if (preview.feeRate >= rates.normal) return '~30 min';
    return '~60 min or more';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return FormCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (payjoin != null) ...[
            payjoin!,
            const SizedBox(height: AppSpacing.sm),
            Divider(height: 1, thickness: 1, color: s.edge),
            const SizedBox(height: AppSpacing.sm),
          ],
          _SummaryRow(label: 'Amount', value: preview.amountDisplay),
          _SummaryRow(
            label: 'Fee',
            value: isBtc
                ? '${_groupDigits(preview.feeSats)} sats · ${_fmtRate(preview.feeRate)} sat/vB'
                : preview.feeDisplay,
          ),
          if (isBtc)
            _SummaryRow(label: 'Size', value: '~${preview.vsizeEst} vB'),
          _SummaryRow(label: 'Confirmation target', value: _eta),
          const SizedBox(height: AppSpacing.sm),
          Divider(height: 1, thickness: 1, color: s.edge),
          const SizedBox(height: AppSpacing.sm),
          _SummaryRow(label: 'Total', value: preview.totalDisplay, total: true),
        ],
      ),
    );
  }
}

/// Review's Payjoin row: the per-payment switch and what payjoin does to
/// this payment — the receiver's coin, how much the fee may grow, and on a
/// device, that it asks twice.
class _PayjoinRow extends StatelessWidget {
  const _PayjoinRow({
    required this.on,
    required this.allowanceSats,
    required this.deviceAsksTwice,
    required this.onChanged,
  });

  final bool on;

  /// From the engine; null when it did not say.
  final int? allowanceSats;
  final bool deviceAsksTwice;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    final allowance = allowanceSats;
    final facts = on
        ? [
            'The receiver can add one of their coins',
            if (allowance != null && allowance > 0)
              'if they join: fee up to +${_groupDigits(allowance)} sats'
            // No change to take it from: the receiver pays for their coin.
            else if (allowance == 0)
              'your fee stays as it is',
          ].join(' · ')
        : 'Off for this payment · paid as a normal payment';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Payjoin',
                  style: AppTypography.label.copyWith(color: s.inkSecondary),
                ),
              ),
              ListSwitch(
                value: on,
                onChanged: onChanged,
                semanticLabel: 'Payjoin for this payment',
              ),
            ],
          ),
        ),
        Text(facts, style: caption),
        if (on && deviceAsksTwice) ...[
          const SizedBox(height: AppSpacing.xs),
          Text('Your device asks twice', style: caption),
        ],
      ],
    );
  }
}

/// A key on the left in the secondary ink, its figure right-aligned in the
/// primary ink. 40 tall; the total takes the larger figure.
class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.total = false,
  });

  final String label;
  final String value;
  final bool total;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(
        children: [
          Text(
            label,
            style: AppTypography.label.copyWith(color: s.inkSecondary),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style:
                  (total
                          ? AppTypography.numericLargeOf(context)
                          : AppTypography.numeric)
                      .copyWith(color: s.ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// Which of a payjoin's signatures a signer outside the engine is asked
/// for: the payment, the receiver's proposal, or the cancellation.
enum _PayjoinSig { payment, proposal, cancel }
