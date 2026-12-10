// "Receive with Payjoin": a row of its own on the Bitcoin Receive screen,
// under "Request an amount", with its own switch.
//
// On: the password once, then a payjoin link (the engine's session) in the
// QR and the link, which the app answers by itself (`PayjoinReceiver`) —
// on this screen or any other. A line says where it stands; once it ends,
// what happened, as facts. Software wallets only for now: on any other the
// row is there, switched off, and says why.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../bridge/wallet_bridge.dart';
import '../../services/price_service.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_password_gate.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/hybrid_kit.dart';
import '../../shared/widgets/list_rows.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../history/activity_rows.dart' show activityDotSpan;
import '../send/models/payjoin.dart';
import '../send/payjoin_send_dialog.dart' show groupSats;
import 'payjoin_receiver.dart';

/// The payjoin link the QR, Copy and Share carry for [walletId], while a
/// session made for it waits for the payer; null otherwise.
String? payjoinReceiveLink(String walletId) {
  final s = PayjoinReceiver.instance.shownOf(walletId);
  return s != null && s.state == PayjoinReceiveState.waiting && s.uri.isNotEmpty
      ? s.uri
      : null;
}

/// How long the row waits after the last keystroke in "Request an amount"
/// before it remakes a link nobody paid yet for the new amount or note.
const Duration kPayjoinRemakeAfter = Duration(milliseconds: 700);

class PayjoinReceiveRow extends StatefulWidget {
  const PayjoinReceiveRow({
    super.key,
    required this.bridge,
    required this.walletId,
    required this.shownAddress,
    required this.amountSats,
    required this.label,
  });

  final WalletBridge bridge;
  final String walletId;

  /// The address the screen shows above: a link paying another one says so.
  final String shownAddress;

  /// What "Request an amount" asks for: the link carries it.
  final int? amountSats;
  final String label;

  @override
  State<PayjoinReceiveRow> createState() => _PayjoinReceiveRowState();
}

class _PayjoinReceiveRowState extends State<PayjoinReceiveRow> {
  final PayjoinReceiver _receiver = PayjoinReceiver.instance;

  /// Making a link (the password passed, `payjoin_receive_start` running).
  bool _starting = false;

  /// Why the last start, stop or update failed.
  String? _error;
  Timer? _remake;

  /// "Receive as a normal payment now", once the payer has the answer: the
  /// payer may be signing the payjoin right now, and this would beat it.
  /// Asked first; nothing happens unless the user says so.
  Future<void> _askReceiveNow(String id) async {
    final ok = await showAppDialog<bool>(
      context,
      builder: (dialog) {
        final s = AppScheme.of(dialog);
        return AppDialog(
          title: const Text('Receive it as a normal payment?'),
          content: Text(
            'The payer has your coin and may be signing the payjoin now. '
            'Receiving their payment as they signed it ends the payjoin: '
            'their second signature can no longer go out',
            style: AppTypography.bodyOf(dialog).copyWith(color: s.ink),
          ),
          actions: [
            GhostButton(
              label: 'Keep waiting',
              onPressed: () => Navigator.of(dialog).pop(false),
            ),
            SecondaryButton(
              label: 'Receive it now',
              onPressed: () => Navigator.of(dialog).pop(true),
            ),
          ],
        );
      },
    );
    if (ok == true && mounted) _receiver.receiveAsNormal(id);
  }

  @override
  void initState() {
    super.initState();
    unawaited(
      _receiver.open(widget.bridge, context.read<AppState>(), widget.walletId),
    );
  }

  @override
  void didUpdateWidget(PayjoinReceiveRow old) {
    super.didUpdateWidget(old);
    if (old.amountSats != widget.amountSats || old.label != widget.label) {
      _remake?.cancel();
      _remake = Timer(kPayjoinRemakeAfter, _remakeIfAuthorised);
    }
  }

  @override
  void dispose() {
    _remake?.cancel();
    super.dispose();
  }

  String get _device =>
      AppLayout.isMobilePlatform ? 'this device' : 'this computer';

  String _coin(int sats) => PriceService.formatUnit(
    sats,
    sat: maybeAppState(context)?.useSats ?? false,
  );

  /// The link asks for what "Request an amount" says.
  bool _matches(PayjoinReceiveSession s) =>
      s.amountSats == widget.amountSats && (s.label ?? '') == widget.label;

  Future<bool> _password({required bool answer}) => showSpendPasswordGate(
    context,
    message: answer
        ? 'A payment arrived on a payjoin link made before Templar was '
              'closed or locked. Answering adds one of your coins to it and '
              'signs that coin with the key stored on $_device.'
        : 'Templar will answer a payment to this link by itself: it adds one '
              'of your coins to the payment and signs that coin with the key '
              'stored on $_device. It signs nothing else.',
    confirmLabel: answer ? 'Answer' : 'Turn on',
  );

  Future<void> _turnOn() async {
    setState(() => _error = null);
    if (!await _password(answer: false) || !mounted) return;
    await _make();
  }

  Future<void> _make() async {
    final app = context.read<AppState>();
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      await _receiver.start(
        bridge: widget.bridge,
        app: app,
        walletId: widget.walletId,
        amountSats: widget.amountSats,
        label: widget.label,
      );
    } catch (e) {
      if (mounted) setState(() => _error = _startError(e));
    }
    if (mounted) setState(() => _starting = false);
  }

  Future<void> _turnOff(PayjoinReceiveSession s) async {
    setState(() => _error = null);
    try {
      await _receiver.cancel(s.id);
    } catch (e) {
      // A payment came in the last poll: the status line says so, and it
      // is answered — nothing went wrong.
      if (PayjoinErrors.hasTag(e, PayjoinErrors.state)) return;
      if (mounted) setState(() => _error = PayjoinErrors.text(e));
    }
  }

  /// "Request an amount" changed under a link nobody paid yet: remake it,
  /// under the password given when it was made. A link found without one
  /// waits for "Update link".
  Future<void> _remakeIfAuthorised() async {
    final s = _receiver.shownOf(widget.walletId);
    if (s == null ||
        s.state != PayjoinReceiveState.waiting ||
        _matches(s) ||
        !_receiver.isAuthorised(s.id)) {
      return;
    }
    setState(() => _starting = true);
    try {
      await _receiver.remake(
        s.id,
        amountSats: widget.amountSats,
        label: widget.label,
      );
    } catch (e) {
      if (mounted) setState(() => _error = _startError(e));
    }
    if (mounted) setState(() => _starting = false);
  }

  Future<void> _update(PayjoinReceiveSession s) async {
    if (!await _password(answer: false) || !mounted) return;
    try {
      await _receiver.cancel(s.id);
    } catch (e) {
      if (mounted) setState(() => _error = PayjoinErrors.text(e));
      return;
    }
    if (mounted) await _make();
  }

  Future<void> _answer(PayjoinReceiveSession s) async {
    if (!await _password(answer: true) || !mounted) return;
    _receiver.answer(s.id);
  }

  static String _startError(Object e) {
    if (PayjoinErrors.hasTag(e, PayjoinErrors.unsupportedWallet)) {
      return _unsupported;
    }
    if (PayjoinErrors.hasTag(e, PayjoinErrors.unreachable)) {
      return 'The payjoin directory could not be reached · try again';
    }
    if (PayjoinErrors.hasTag(e, PayjoinErrors.noRelay)) {
      return 'No payjoin relay is set';
    }
    if (PayjoinErrors.hasTag(e, PayjoinErrors.amount)) {
      return 'This amount cannot be asked for with payjoin';
    }
    return PayjoinErrors.text(e);
  }

  static const String _unsupported =
      'Not with this wallet yet: answering a payjoin needs a key on this '
      'device';

  @override
  Widget build(BuildContext context) {
    final supported = context.select<AppState, bool>(
      (st) => st.isActiveWalletSoftware,
    );
    return ListenableBuilder(
      listenable: _receiver,
      builder: (context, _) => _build(context, supported),
    );
  }

  Widget _build(BuildContext context, bool supported) {
    final s = AppScheme.of(context);
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    final session = supported ? _receiver.shownOf(widget.walletId) : null;
    final open = session != null && session.state.isOpen;
    final on = _starting || open;
    final cancelling = _receiver.cancellingIn(widget.walletId);

    final ValueChanged<bool>? onChanged;
    if (!supported || _starting || cancelling) {
      onChanged = null;
    } else if (session != null && session.state.requestLive) {
      // A payment is in it: it cannot be dropped now.
      onChanged = null;
    } else if (open) {
      onChanged = (v) => v ? null : _turnOff(session);
    } else {
      onChanged = (v) => v ? _turnOn() : null;
    }

    final lines = <Widget>[
      if (!supported)
        Text(_unsupported, style: caption)
      else if (_starting)
        Text('Making the payjoin link…', style: caption)
      else if (cancelling)
        Text('Cancelling the payjoin link…', style: caption)
      else if (session != null)
        ..._sessionLines(context, session),
      if (_error case final error?)
        Text(error, style: AppTypography.caption.copyWith(color: s.danger)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: AppLayout.isPhone(context)
                ? AppLayout.minTouchTarget
                : 0,
          ),
          child: Row(
            children: [
              Icon(
                Icons.call_merge_outlined,
                size: AppSpacing.icon,
                color: s.inkSecondary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Receive with Payjoin',
                      style: AppTypography.bodyOf(
                        context,
                      ).copyWith(color: s.ink),
                    ),
                    Text(
                      'Hides which coins are yours',
                      style: AppTypography.caption.copyWith(color: s.inkFaint),
                    ),
                  ],
                ),
              ),
              ListSwitch(
                value: on,
                onChanged: onChanged,
                semanticLabel: 'Receive with Payjoin',
              ),
            ],
          ),
        ),
        if (lines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(
              left: AppSpacing.icon + AppSpacing.md,
              top: AppSpacing.xs,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, line) in lines.indexed) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.xs),
                  line,
                ],
              ],
            ),
          ),
      ],
    );
  }

  /// Where [session] stands, and what can be done about it.
  List<Widget> _sessionLines(
    BuildContext context,
    PayjoinReceiveSession session,
  ) {
    final s = AppScheme.of(context);
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    final authorised = _receiver.isAuthorised(session.id);
    final words = payjoinReceiveStateWords(session, authorised: authorised);
    Widget status(String text, {bool wait = true}) => Semantics(
      liveRegion: true,
      child: Text.rich(
        TextSpan(
          children: [
            if (wait) activityDotSpan(s.pending),
            TextSpan(
              text: text,
              style: AppTypography.caption.copyWith(color: s.ink),
            ),
          ],
        ),
      ),
    );
    // A call that failed, or a round that did not get through (the engine's
    // `last_error`): the loop tries again by itself.
    final error = _receiver.errorOf(session.id) ?? session.lastError;
    final retrying = error == null || error.isEmpty
        ? null
        : Text(
            '${error[0].toUpperCase()}${error.substring(1)} · trying again',
            style: caption,
          );
    final plain = _receiver.receivingAsNormal(session.id);

    switch (session.state) {
      case PayjoinReceiveState.waiting:
        final left = session.expiresAt?.difference(DateTime.now());
        return [
          status(
            [
              words,
              if (left != null && !left.isNegative) payjoinTimeLeft(left),
            ].join(' · '),
          ),
          if (session.address.isNotEmpty &&
              session.address != widget.shownAddress)
            Text(
              'This link pays ${session.address}',
              style: AppTypography.monoSmall.copyWith(color: s.inkSecondary),
            ),
          if (!session.canContribute)
            Text(
              'No coin of yours can be added right now: the payment will '
              'arrive as a normal one',
              style: caption,
            ),
          if (!_matches(session)) ...[
            Text(
              session.amountSats == null
                  ? 'This link asks for no amount'
                  : 'This link asks for ${_coin(session.amountSats!)}',
              style: caption,
            ),
            if (!authorised)
              Align(
                alignment: Alignment.centerLeft,
                child: GhostButton(
                  label: 'Update link',
                  onPressed: () => _update(session),
                ),
              ),
          ],
          ?retrying,
        ];
      case PayjoinReceiveState.requestReady:
        return [
          status(words),
          if (!authorised) ...[
            Text(
              'Payjoin stays on until this payment is received',
              style: caption,
            ),
            const SizedBox(height: AppSpacing.xs),
            if (AppLayout.isPhone(context))
              // Stacked at full width, the way a phone lays two choices out.
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SecondaryButton(
                    label: 'Answer with payjoin',
                    isFullWidth: true,
                    onPressed: () => _answer(session),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  GhostButton(
                    label: 'Receive as a normal payment',
                    isFullWidth: true,
                    onPressed: () => _receiver.receiveAsNormal(session.id),
                  ),
                ],
              )
            else
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  SecondaryButton(
                    label: 'Answer with payjoin',
                    dense: true,
                    onPressed: () => _answer(session),
                  ),
                  GhostButton(
                    label: 'Receive as a normal payment',
                    onPressed: () => _receiver.receiveAsNormal(session.id),
                  ),
                ],
              ),
          ],
          ?retrying,
        ];
      case PayjoinReceiveState.proposalSent:
        return [
          status(plain ? 'Receiving it as a normal payment…' : words),
          Text(
            'Waiting for the payer to sign again; nothing arrives before '
            'they do. Receive it as a normal payment only if they stopped',
            style: caption,
          ),
          if (!plain) ...[
            const SizedBox(height: AppSpacing.xs),
            Align(
              alignment: Alignment.centerLeft,
              child: SecondaryButton(
                label: 'Receive as a normal payment now',
                dense: true,
                onPressed: () => _askReceiveNow(session.id),
              ),
            ),
          ],
          ?retrying,
        ];
      case PayjoinReceiveState.completed:
        final p = session.proposal;
        // What the wallet gained: the payment less the fee share (the coin
        // added comes back whole).
        final received = p?.receiveSats ?? session.receivedSats;
        final coin = p?.contributed;
        return [
          status(words, wait: false),
          if (received != null)
            KvRow(label: 'Received', value: _coin(received), labelWidth: 120),
          if (coin != null)
            KvRow(
              label: 'Your coin added',
              value: _coin(coin.amountSats),
              labelWidth: 120,
            ),
          if (p != null && p.feeContributionSats > 0)
            KvRow(
              label: 'Fee share',
              value: '${groupSats(p.feeContributionSats)} sats',
              labelWidth: 120,
            ),
        ];
      case PayjoinReceiveState.paidOriginal:
        final why = payjoinReceiveReason(session);
        return [
          status(words, wait: false),
          if (why != null) Text(why, style: caption),
          if (session.receivedSats case final received?)
            KvRow(label: 'Received', value: _coin(received), labelWidth: 120),
        ];
      case PayjoinReceiveState.expired:
      case PayjoinReceiveState.failed:
        final why = payjoinReceiveReason(session);
        // Still holding the payer's payment: the app receives it the
        // normal way by itself (nothing to sign — it is the payer's).
        if (plain) {
          return [
            status('Receiving it as a normal payment…'),
            if (why != null) Text(why, style: caption),
          ];
        }
        return [
          status(words, wait: false),
          if (why != null && session.state == PayjoinReceiveState.expired)
            Text(why, style: caption),
          // That did not go through: the engine's words, once.
          if (_receiver.errorOf(session.id) case final e?)
            Text(e, style: AppTypography.caption.copyWith(color: s.danger)),
        ];
      case PayjoinReceiveState.unknown:
        return [status(words, wait: false)];
    }
  }
}
