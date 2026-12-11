// "Use Payjoin": the link's own window over Bitcoin Receive (a sheet on a
// phone).
//
// One rectangle, the stage, holds the link while it waits for the payer:
// its QR with the Payjoin mark, the whole link (the address in it in the
// ink) and Copy (Share too on a phone). Once the payer's payment arrives the
// code has done its work: it fades out and the same rectangle shows the
// payment going through — the steps with their two signatures (yours on
// the coin you add, the payer's when they sign again), and the payjoin
// drawn to scale, the payer's coin and yours on one side, what each output
// gets on the other. Under the stage, where the session stands in words,
// what the link asks for and how long it lives.
//
// The window only shows and asks: the app-owned [PayjoinReceiver] answers
// the payer whether it is open or not. "Hide" (or dismissing it) closes it
// and the link keeps waiting — the button on Receive breathes in the
// pending orange until it ends; "Cancel link" forgets a link nobody paid
// yet; once the payer paid, "Receive as a normal payment now" asks first.
//
// The link carries the directory's mailbox and its key: it goes to the
// clipboard, the share sheet and the QR, never to a log.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/app_state.dart';
import '../../app/routes.dart';
import '../../bridge/wallet_bridge.dart';
import '../../services/price_service.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_password_gate.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/hybrid_kit.dart';
import '../../shared/widgets/live_edge.dart';
import '../../shared/widgets/payjoin_mark.dart';
import '../../shared/widgets/phase_steps.dart';
import '../../shared/widgets/tx_flow.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../history/activity_rows.dart' show activityDotSpan;
import '../send/models/payjoin.dart';
import '../send/payjoin_send_dialog.dart' show groupSats;
import 'address_rows.dart' show kCopiedFor;
import 'payjoin_receiver.dart';

/// Answering a payjoin needs a key on this device: what a wallet without
/// one says under the button.
const String kPayjoinReceiveUnsupported =
    'Not with this wallet yet: answering a payjoin needs a key on this '
    'device';

/// The password, before a link is made ([answer] false) or before a request
/// found without it is answered. It authorises the app to add one coin of
/// the wallet to a payment on that link and to sign that coin, by itself.
Future<bool> confirmPayjoinReceive(
  BuildContext context, {
  required bool answer,
}) {
  final device = AppLayout.isMobilePlatform ? 'this device' : 'this computer';
  return showSpendPasswordGate(
    context,
    message: answer
        ? 'A payment arrived on a payjoin link made before Templar was '
              'closed or locked. Answering adds one of your coins to it and '
              'signs that coin with the key stored on $device.'
        : 'Templar will answer a payment to this link by itself: it adds one '
              'of your coins to the payment and signs that coin with the key '
              'stored on $device. It signs nothing else.',
    confirmLabel: answer ? 'Answer' : 'Make link',
  );
}

/// Why `payjoin_receive_start` failed, in plain words.
String payjoinReceiveStartError(Object e) {
  if (PayjoinErrors.hasTag(e, PayjoinErrors.unsupportedWallet)) {
    return kPayjoinReceiveUnsupported;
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

/// Open the window on session [id], or on the link [making] is making (the
/// password was just given for it). [amountSats] and [label] are what
/// "Request an amount" asks for on the screen behind it: a link found for
/// another request says so.
Future<void> showPayjoinReceiveWindow(
  BuildContext context, {
  required WalletBridge bridge,
  required String walletId,
  String? id,
  Future<PayjoinReceiveSession>? making,
  required int? amountSats,
  required String label,
}) {
  assert(id != null || making != null, 'a session or a link being made');
  return showAppDialog<void>(
    context,
    // Dismissing it is "Hide": the link keeps waiting, nothing is cancelled.
    builder: (_) => PayjoinReceiveWindow(
      bridge: bridge,
      walletId: walletId,
      id: id,
      making: making,
      amountSats: amountSats,
      label: label,
    ),
  );
}

class PayjoinReceiveWindow extends StatefulWidget {
  const PayjoinReceiveWindow({
    super.key,
    required this.bridge,
    required this.walletId,
    this.id,
    this.making,
    required this.amountSats,
    required this.label,
  });

  final WalletBridge bridge;
  final String walletId;
  final String? id;
  final Future<PayjoinReceiveSession>? making;
  final int? amountSats;
  final String label;

  /// The QR's side in the desktop window (the code alone, without its white
  /// margin): larger than Receive's own, it is what the window is for.
  static const double qrSideDesktop = 280;

  /// The QR's largest side on a phone.
  static const double qrSidePhone = 248;

  /// The desktop window's content width: the stage holds the code and the
  /// link side by side.
  static const double contentWidth = 600;

  @override
  State<PayjoinReceiveWindow> createState() => _PayjoinReceiveWindowState();
}

class _PayjoinReceiveWindowState extends State<PayjoinReceiveWindow> {
  final PayjoinReceiver _receiver = PayjoinReceiver.instance;

  /// The session shown; null while its link is being made. "Update link"
  /// moves the window to the new one.
  String? _id;

  /// Why making the link failed.
  String? _makeError;

  /// Its last known state, drawn while the window closes after it went.
  PayjoinReceiveSession? _last;

  /// "Cancel link" or "Update link" is under way.
  bool _cancelling = false;
  bool _updating = false;

  /// What a refused cancel or a failed update says, until the next action.
  String? _note;
  bool _noteIsError = false;

  bool _linkCopied = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    if (widget.id case final id?) _bind(id);
    if (widget.making case final making?) _await(making);
  }

  @override
  void dispose() {
    if (_id case final id?) _receiver.hidden(id);
    super.dispose();
  }

  /// Show session [id]: its arrival is told here, not by a notice.
  void _bind(String id) {
    if (_id case final old?) _receiver.hidden(old);
    _id = id;
    _receiver.showing(id);
  }

  Future<void> _await(Future<PayjoinReceiveSession> making) async {
    try {
      final s = await making;
      if (mounted) setState(() => _bind(s.id));
    } catch (e) {
      if (mounted) setState(() => _makeError = payjoinReceiveStartError(e));
    }
  }

  PayjoinReceiveSession? get _session {
    final id = _id;
    if (id == null) return null;
    for (final s in _receiver.sessionsOf(widget.walletId)) {
      if (s.id == id) return s;
    }
    return null;
  }

  String _coin(int sats) => PriceService.formatUnit(
    sats,
    sat: maybeAppState(context)?.useSats ?? false,
  );

  /// The link asks for what "Request an amount" says.
  bool _matches(PayjoinReceiveSession s) =>
      s.amountSats == widget.amountSats && (s.label ?? '') == widget.label;

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  /// The session went (forgotten, or the wallet was closed or locked):
  /// nothing is left to show.
  void _closeSoon() {
    if (_closing || _cancelling || _updating) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _close();
    });
  }

  Future<void> _cancel(PayjoinReceiveSession s) async {
    setState(() {
      _cancelling = true;
      _note = null;
    });
    try {
      await _receiver.cancel(s.id);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _cancelling = false;
        if (PayjoinErrors.hasTag(e, PayjoinErrors.state)) {
          // The poll under way brought the payer's payment: the engine
          // keeps the link until it is received. The stage says the rest.
          _note =
              'The payer paid before the link could be cancelled: it stays '
              'open until this payment is received';
          _noteIsError = false;
        } else if (PayjoinErrors.hasTag(e, PayjoinErrors.busy)) {
          _note =
              'Not cancelled: the payjoin directory still holds the link · '
              'try again in a moment';
          _noteIsError = true;
        } else {
          _note = PayjoinErrors.text(e);
          _noteIsError = true;
        }
      });
      return;
    }
    if (mounted) _close();
  }

  /// A link found without the password, made for another request: the
  /// password, then a link for what the screen asks for now.
  Future<void> _update(PayjoinReceiveSession s) async {
    setState(() => _note = null);
    if (!await confirmPayjoinReceive(context, answer: false) || !mounted) {
      return;
    }
    final app = context.read<AppState>();
    setState(() => _updating = true);
    try {
      await _receiver.cancel(s.id);
      final made = await _receiver.start(
        bridge: widget.bridge,
        app: app,
        walletId: widget.walletId,
        amountSats: widget.amountSats,
        label: widget.label,
      );
      if (mounted) setState(() => _bind(made.id));
    } catch (e) {
      if (mounted) {
        setState(() {
          _note = payjoinReceiveStartError(e);
          _noteIsError = true;
        });
      }
    }
    if (mounted) setState(() => _updating = false);
  }

  Future<void> _answer(PayjoinReceiveSession s) async {
    if (!await confirmPayjoinReceive(context, answer: true) || !mounted) {
      return;
    }
    _receiver.answer(s.id);
  }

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

  /// The link carries the mailbox and its key: it goes to the clipboard or
  /// the share sheet, never to a log.
  Future<void> _copyLink(String uri) async {
    await Clipboard.setData(ClipboardData(text: uri));
    if (!mounted) return;
    if (AppLayout.isPhone(context)) HapticFeedback.lightImpact();
    setState(() => _linkCopied = true);
    await Future<void>.delayed(kCopiedFor);
    if (mounted) setState(() => _linkCopied = false);
  }

  Future<void> _shareLink(String uri) async {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        text: uri,
        subject: 'Payment request',
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  void _viewInActivity(String txid) {
    final router = GoRouter.maybeOf(context);
    _close();
    router?.go('${AppRoutes.history}?tx=$txid');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _receiver,
    builder: (context, _) {
      if (_id == null) return _window(context, null);
      final now = _session;
      if (now == null) _closeSoon();
      final session = now ?? _last;
      if (session == null) return const SizedBox.shrink();
      _last = session;
      return _window(context, session);
    },
  );

  Widget _window(BuildContext context, PayjoinReceiveSession? session) {
    final phone = AppLayout.isPhone(context);
    final view = _View.of(
      session,
      _receiver,
      failed: _makeError != null,
      busy: _cancelling || _updating,
    );

    final lines = session == null
        ? _makingLines(context)
        : _statusLines(context, session, view);
    final facts = session == null ? const <Widget>[] : _facts(session, view);

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _stage(context, session, view, phone),
        const SizedBox(height: AppSpacing.lg),
        for (final (i, line) in lines.indexed) ...[
          if (i > 0) const SizedBox(height: AppSpacing.xs),
          line,
        ],
        if (facts.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          ...facts,
        ],
      ],
    );

    return AppDialog(
      title: const Text('Receive with Payjoin'),
      maxWidth: PayjoinReceiveWindow.contentWidth + 2 * AppSpacing.xl,
      // In the wallet's colour while the link waits for the payer or the
      // app answers; closed in green once the payment is in; off while the
      // link is made (its code runs instead), when it needs a decision, or
      // once it ended.
      edge: view.edge,
      content: phone
          ? content
          : SizedBox(
              width: PayjoinReceiveWindow.contentWidth,
              child: SingleChildScrollView(child: content),
            ),
      actions: _actions(session, view, phone),
    );
  }

  // ── The stage ─────────────────────────────────────────────────────────────

  /// The rectangle: the link while it waits, the payment once it came — the
  /// code fades and shrinks a little, the progress fades in over it.
  Widget _stage(
    BuildContext context,
    PayjoinReceiveSession? session,
    _View view,
    bool phone,
  ) {
    final s = AppScheme.of(context);
    final paid = view.face == _Face.payment;
    final link = _linkFace(context, session, view, phone);
    final progress = paid && session != null
        ? _PaymentFace(session: session, view: view, coin: _coin)
        : null;
    return Container(
      padding: EdgeInsets.all(phone ? AppSpacing.md : AppSpacing.lg),
      decoration: BoxDecoration(
        color: s.well,
        borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
        border: Border.all(color: s.edge),
      ),
      child: _StageFaces(paid: paid, link: link, payment: progress),
    );
  }

  /// The QR, the whole link and Copy — or, while there is no link, the
  /// code's empty frame and why.
  Widget _linkFace(
    BuildContext context,
    PayjoinReceiveSession? session,
    _View view,
    bool phone,
  ) {
    final s = AppScheme.of(context);
    final uri = session != null && session.uri.isNotEmpty ? session.uri : null;
    final live = view.face == _Face.link || view.face == _Face.payment;
    final side = phone
        ? math.min(
            AppLayout.qrSide(context, max: PayjoinReceiveWindow.qrSidePhone),
            PayjoinReceiveWindow.qrSidePhone,
          )
        : PayjoinReceiveWindow.qrSideDesktop;
    final qr = PayjoinQr(
      uri: live ? uri : null,
      side: side,
      making: view.face == _Face.making,
    );

    final Widget words;
    if (live && uri != null) {
      words = SelectableText.rich(
        payjoinLinkSpans(uri, session!.address, s),
        style: AppTypography.monoSmall,
      );
    } else {
      // While it is made, the line under the stage says so.
      words = switch (view.face) {
        _Face.making => const SizedBox.shrink(),
        _ => Text(
          view.face == _Face.failed
              ? 'No link was made'
              : 'This link is closed',
          style: AppTypography.caption.copyWith(color: s.inkSecondary),
        ),
      };
    }
    final copy = SecondaryButton(
      label: _linkCopied ? 'Copied' : 'Copy',
      icon: _linkCopied ? Icons.check_outlined : Icons.copy_outlined,
      isFullWidth: phone,
      onPressed: live && uri != null ? () => _copyLink(uri) : null,
    );
    final eyebrow = Text(
      'Payjoin link',
      style: AppTypography.eyebrow.copyWith(color: s.inkSecondary),
    );

    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(child: qr),
          const SizedBox(height: AppSpacing.lg),
          eyebrow,
          const SizedBox(height: AppSpacing.sm),
          words,
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(child: copy),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: SecondaryButton(
                  label: 'Share',
                  icon: Icons.share_outlined,
                  isFullWidth: true,
                  onPressed: live && uri != null ? () => _shareLink(uri) : null,
                ),
              ),
            ],
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        qr,
        const SizedBox(width: AppSpacing.xl),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              eyebrow,
              const SizedBox(height: AppSpacing.sm),
              words,
              const SizedBox(height: AppSpacing.md),
              copy,
            ],
          ),
        ),
      ],
    );
  }

  // ── Under the stage ───────────────────────────────────────────────────────

  Widget _status(BuildContext context, String text, {bool wait = true}) {
    final s = AppScheme.of(context);
    return Semantics(
      liveRegion: true,
      child: Text.rich(
        TextSpan(
          children: [
            if (wait) activityDotSpan(s.pending),
            TextSpan(
              text: text,
              style: AppTypography.body.copyWith(color: s.ink),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _makingLines(BuildContext context) {
    final s = AppScheme.of(context);
    final error = _makeError;
    if (error == null) return [_status(context, 'Making the payjoin link…')];
    return [Text(error, style: AppTypography.body.copyWith(color: s.danger))];
  }

  /// Where the session stands, and why — the same truth the Receive row
  /// used to carry.
  List<Widget> _statusLines(
    BuildContext context,
    PayjoinReceiveSession session,
    _View view,
  ) {
    final s = AppScheme.of(context);
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    final words = payjoinReceiveStateWords(
      session,
      authorised: view.authorised,
    );
    // A call that failed, or a round that did not get through (the engine's
    // `last_error`): the loop tries again by itself.
    final error = _receiver.errorOf(session.id) ?? session.lastError;
    final retrying = error == null || error.isEmpty || !session.state.isOpen
        ? null
        : Text(
            '${error[0].toUpperCase()}${error.substring(1)} · trying again',
            style: caption,
          );
    final noteLine = _note == null
        ? null
        : Text(
            _note!,
            style: AppTypography.caption.copyWith(
              color: _noteIsError ? s.danger : s.inkSecondary,
            ),
          );

    if (_updating) return [_status(context, 'Making the payjoin link…')];
    if (_cancelling) {
      return [_status(context, 'Cancelling the payjoin link…'), ?noteLine];
    }

    switch (session.state) {
      case PayjoinReceiveState.waiting:
        final left = session.expiresAt?.difference(DateTime.now());
        return [
          _status(
            context,
            [
              words,
              if (left != null && !left.isNegative) payjoinTimeLeft(left),
            ].join(' · '),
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
            if (!view.authorised)
              Align(
                alignment: Alignment.centerLeft,
                child: GhostButton(
                  label: 'Update link',
                  onPressed: () => _update(session),
                ),
              ),
          ],
          ?retrying,
          ?noteLine,
        ];
      case PayjoinReceiveState.requestReady:
        return [
          _status(
            context,
            view.plain ? 'Receiving it as a normal payment…' : words,
          ),
          if (!view.authorised && !view.plain)
            Text(
              'The link stays open until this payment is received',
              style: caption,
            ),
          ?retrying,
          ?noteLine,
        ];
      case PayjoinReceiveState.proposalSent:
        return [
          _status(
            context,
            view.plain ? 'Receiving it as a normal payment…' : words,
          ),
          if (!view.plain)
            Text(
              'Waiting for the payer to sign again; nothing arrives before '
              'they do. Receive it as a normal payment only if they stopped',
              style: caption,
            ),
          ?retrying,
          ?noteLine,
        ];
      case PayjoinReceiveState.completed:
        return [_status(context, words, wait: false)];
      case PayjoinReceiveState.paidOriginal:
        final why = payjoinReceiveReason(session);
        return [
          _status(context, words, wait: false),
          if (why != null) Text(why, style: caption),
        ];
      case PayjoinReceiveState.expired:
      case PayjoinReceiveState.failed:
        final why = payjoinReceiveReason(session);
        // Still holding the payer's payment: the app receives it the
        // normal way by itself (nothing to sign — it is the payer's).
        if (view.plain) {
          return [
            _status(context, 'Receiving it as a normal payment…'),
            if (why != null) Text(why, style: caption),
          ];
        }
        return [
          _status(context, words, wait: false),
          if (why != null && session.state == PayjoinReceiveState.expired)
            Text(why, style: caption),
          // That did not go through: the engine's words, once.
          if (_receiver.errorOf(session.id) case final e?)
            Text(e, style: AppTypography.caption.copyWith(color: s.danger)),
        ];
      case PayjoinReceiveState.unknown:
        return [_status(context, words, wait: false)];
    }
  }

  /// What the link asks for while it waits; what the wallet gained once
  /// the payjoin is in.
  List<Widget> _facts(PayjoinReceiveSession session, _View view) {
    // A row too long for a phone stacks its value under its label.
    const width = 120.0;
    if (session.state == PayjoinReceiveState.completed) {
      final p = session.proposal;
      // What the wallet gained: the payment less the fee share (the coin
      // added comes back whole).
      final received = p?.receiveSats ?? session.receivedSats;
      final coin = p?.contributed;
      return [
        if (received != null)
          KvRow(label: 'Received', value: _coin(received), labelWidth: width),
        if (coin != null)
          KvRow(
            label: 'Your coin added',
            value: '${_coin(coin.amountSats)} · back to you',
            labelWidth: width,
          ),
        if (p != null && p.feeContributionSats > 0)
          KvRow(
            label: 'Fee share',
            value: '${groupSats(p.feeContributionSats)} sats',
            labelWidth: width,
          ),
      ];
    }
    if (session.state == PayjoinReceiveState.paidOriginal) {
      return [
        if (session.receivedSats case final received?)
          KvRow(label: 'Received', value: _coin(received), labelWidth: width),
      ];
    }
    final note = session.label?.trim() ?? '';
    return [
      KvRow(
        label: 'Amount',
        value: session.amountSats == null ? 'Any' : _coin(session.amountSats!),
        labelWidth: width,
      ),
      if (note.isNotEmpty) KvRow(label: 'Note', value: note, labelWidth: width),
    ];
  }

  /// "Hide" while something still runs, "Close" once nothing does; between
  /// them what the state allows.
  List<Widget> _actions(
    PayjoinReceiveSession? session,
    _View view,
    bool phone,
  ) {
    Widget hide(bool quiet) => quiet
        ? GhostButton(label: 'Hide', isFullWidth: phone, onPressed: _close)
        : SecondaryButton(label: 'Hide', isFullWidth: phone, onPressed: _close);
    final close = SecondaryButton(
      label: 'Close',
      isFullWidth: phone,
      onPressed: _close,
    );
    if (session == null) {
      return [if (_makeError != null) close else hide(false)];
    }
    if (!session.state.isOpen && !view.plain) {
      final txid = session.txid;
      return [
        if (session.state.isPaid &&
            txid != null &&
            txid.isNotEmpty &&
            GoRouter.maybeOf(context) != null)
          GhostButton(
            label: 'View in Activity',
            isFullWidth: phone,
            onPressed: () => _viewInActivity(txid),
          ),
        close,
      ];
    }
    if (view.plain || _cancelling || _updating) return [hide(false)];
    switch (session.state) {
      case PayjoinReceiveState.waiting:
        return [
          GhostButton(
            label: 'Cancel link',
            isFullWidth: phone,
            onPressed: () => _cancel(session),
          ),
          hide(false),
        ];
      case PayjoinReceiveState.requestReady when !view.authorised:
        return [
          hide(true),
          SecondaryButton(
            label: 'Receive as a normal payment',
            isFullWidth: phone,
            onPressed: () => _receiver.receiveAsNormal(session.id),
          ),
          PrimaryButton(
            label: 'Answer with payjoin',
            isFullWidth: phone,
            onPressed: () => _answer(session),
          ),
        ];
      case PayjoinReceiveState.proposalSent:
        return [
          hide(true),
          SecondaryButton(
            label: 'Receive as a normal payment now',
            isFullWidth: phone,
            onPressed: () => _askReceiveNow(session.id),
          ),
        ];
      default:
        return [hide(false)];
    }
  }
}

/// What the stage shows.
enum _Face {
  /// The link is being made: the code's frame, the accent running round it.
  making,

  /// Making the link failed.
  failed,

  /// The link waits for the payer: its code.
  link,

  /// The payer paid: the payment going through.
  payment,

  /// It ended with nothing received.
  closed,
}

/// What the window draws for a session.
class _View {
  const _View({
    required this.face,
    required this.edge,
    required this.authorised,
    required this.plain,
  });

  final _Face face;
  final LiveEdgeMode edge;
  final bool authorised;

  /// Being received as a normal payment, by the user's choice or by itself.
  final bool plain;

  factory _View.of(
    PayjoinReceiveSession? session,
    PayjoinReceiver receiver, {
    required bool failed,
    required bool busy,
  }) {
    if (session == null) {
      return _View(
        face: failed ? _Face.failed : _Face.making,
        edge: LiveEdgeMode.off,
        authorised: true,
        plain: false,
      );
    }
    final authorised = receiver.isAuthorised(session.id);
    final plain = receiver.receivingAsNormal(session.id);
    final state = session.state;
    final _Face face;
    if (state == PayjoinReceiveState.waiting) {
      face = _Face.link;
    } else if (state.requestLive ||
        state.isPaid ||
        session.originalTxid != null) {
      face = _Face.payment;
    } else {
      face = _Face.closed;
    }
    // Runs while the link waits, the app answers or receives it the normal
    // way, the payer signs again, or a cancel is under way; green once the
    // money is in; off when it needs a decision or nothing more will happen.
    final LiveEdgeMode edge;
    if (state.isPaid) {
      edge = LiveEdgeMode.done;
    } else if (busy ||
        plain ||
        state == PayjoinReceiveState.waiting ||
        state == PayjoinReceiveState.proposalSent ||
        (state == PayjoinReceiveState.requestReady && authorised)) {
      edge = LiveEdgeMode.working;
    } else {
      edge = LiveEdgeMode.off;
    }
    return _View(face: face, edge: edge, authorised: authorised, plain: plain);
  }
}

/// The stage's two faces in one rectangle. While the code gives way both
/// are laid out, so the rectangle holds still as the payment fades in over
/// it; once the code is gone, the rectangle settles to the payment's own
/// height. Opened on a payment already in, it shows that alone. Nothing
/// moves under reduced motion.
class _StageFaces extends StatefulWidget {
  const _StageFaces({
    required this.paid,
    required this.link,
    required this.payment,
  });

  final bool paid;
  final Widget link;
  final Widget? payment;

  @override
  State<_StageFaces> createState() => _StageFacesState();
}

class _StageFacesState extends State<_StageFaces> {
  late bool _linkGone = widget.paid;

  @override
  void didUpdateWidget(_StageFaces old) {
    super.didUpdateWidget(old);
    if (!widget.paid) _linkGone = false;
  }

  void _linkHidden() {
    // After the frame: the fade may end while this tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.paid && !_linkGone) {
        setState(() => _linkGone = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.emphasized);
    final gone = _linkGone || (widget.paid && duration == Duration.zero);
    final faces = Stack(
      alignment: Alignment.topCenter,
      children: [
        if (!gone)
          _StageFace(
            key: const ValueKey('link'),
            shown: !widget.paid,
            leaving: true,
            onHidden: _linkHidden,
            child: widget.link,
          ),
        _StageFace(
          key: const ValueKey('payment'),
          shown: widget.paid,
          child: widget.payment ?? const SizedBox.shrink(),
        ),
      ],
    );
    // Settles like an expander folding (under reduced motion the plain
    // stack: a zero-length AnimatedSize re-dirties itself mid-layout).
    if (duration == Duration.zero) return faces;
    return AnimatedSize(
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.settle,
      alignment: Alignment.topCenter,
      child: faces,
    );
  }
}

/// One face of the stage; the one not shown is transparent, out of the
/// pointer's and the screen reader's way. The link's face leaves by fading
/// and shrinking a little; the payment's comes in by fading.
class _StageFace extends StatelessWidget {
  const _StageFace({
    super.key,
    required this.shown,
    required this.child,
    this.leaving = false,
    this.onHidden,
  });

  final bool shown;
  final Widget child;

  /// Shrinks as it fades out (the code giving way).
  final bool leaving;

  /// Its fade out ended.
  final VoidCallback? onHidden;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.emphasized);
    return IgnorePointer(
      ignoring: !shown,
      child: ExcludeSemantics(
        excluding: !shown,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: duration,
          curve: shown ? AppMotion.enter : AppMotion.exit,
          onEnd: shown ? null : onHidden,
          child: AnimatedScale(
            scale: shown || !leaving ? 1 : 0.94,
            duration: duration,
            curve: AppMotion.settle,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The payment going through, in the stage: the steps, a seal for each
/// signature as it lands, and the payjoin drawn to scale.
class _PaymentFace extends StatelessWidget {
  const _PaymentFace({
    required this.session,
    required this.view,
    required this.coin,
  });

  final PayjoinReceiveSession session;
  final _View view;
  final String Function(int sats) coin;

  @override
  Widget build(BuildContext context) {
    final phone = AppLayout.isPhone(context);
    final (steps, current, busy) = payjoinReceiveSteps(
      session,
      authorised: view.authorised,
      plain: view.plain,
    );
    final picture = payjoinReceivePicture(
      session,
      coin,
      plain: view.plain,
      authorised: view.authorised,
      // A phone's boxes are too narrow for it: the steps and the facts
      // under the stage say the coin was added.
      notes: !phone,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PhaseSteps(
          steps: steps,
          current: current,
          busy: busy,
          dense: true,
          semanticLabel: payjoinReceiveStateWords(
            session,
            authorised: view.authorised,
          ),
        ),
        if (picture != null) ...[
          SizedBox(height: phone ? AppSpacing.md : AppSpacing.lg),
          picture,
        ],
      ],
    );
  }
}

/// The steps of a payment on a payjoin link, the step under way and whether
/// it runs. The two signatures of a payjoin — yours on the coin you add,
/// the payer's when they sign again — are seals, stamped as each lands. A
/// payment received the normal way has two steps: paid, received.
(List<PhaseStep>, int, bool) payjoinReceiveSteps(
  PayjoinReceiveSession session, {
  required bool authorised,
  required bool plain,
}) {
  final state = session.state;
  if (plain || state == PayjoinReceiveState.paidOriginal || !state.isOpen) {
    if (state != PayjoinReceiveState.completed) {
      const steps = [PhaseStep('Payer paid'), PhaseStep('Received')];
      return (steps, state.isPaid ? 2 : 1, plain && !state.isPaid);
    }
  }
  // No coin of yours could be added: the answer is the payment as it is,
  // and nothing of yours is signed.
  final added =
      session.proposal?.contributed != null ||
      (session.proposal == null && session.canContribute);
  final steps = [
    const PhaseStep('Payer paid'),
    added
        ? const PhaseStep('Your coin added', signature: true)
        : const PhaseStep('Answered'),
    const PhaseStep('Payer signs again', signature: true),
    const PhaseStep('Received'),
  ];
  return switch (state) {
    PayjoinReceiveState.requestReady => (steps, 1, authorised),
    PayjoinReceiveState.proposalSent => (steps, 2, true),
    PayjoinReceiveState.completed => (steps, 4, false),
    _ => (steps, 0, false),
  };
}

/// The payment drawn to scale (`TxFlowDiagram`, compact): the payer's coin
/// and yours in, what each output gets out, the fee. Until the answer went
/// out it is the payment as the payer signed it, with a dashed place kept
/// for your coin; then the answer, your coin in it. A payment received the
/// normal way is drawn as the payer signed it. Null with neither.
Widget? payjoinReceivePicture(
  PayjoinReceiveSession session,
  String Function(int sats) coin, {
  required bool plain,
  required bool authorised,
  bool notes = true,
}) {
  final state = session.state;
  final asSigned =
      plain ||
      state == PayjoinReceiveState.paidOriginal ||
      state == PayjoinReceiveState.requestReady;
  final proposal = asSigned ? null : session.proposal;
  final original = session.original;
  final List<PayjoinIo> ins;
  final List<PayjoinIo> outs;
  final int fee;
  if (proposal != null) {
    ins = proposal.inputs;
    outs = proposal.outputs;
    fee = proposal.feeSats;
  } else if (original != null) {
    ins = original.inputs;
    outs = original.outputs;
    fee = original.feeSats;
  } else {
    return null;
  }
  final added = proposal?.contributed != null;
  // The place your coin takes once the app answers (none can be added: no
  // place either).
  final kept =
      !plain &&
      state == PayjoinReceiveState.requestReady &&
      session.canContribute;
  final inputs = [
    for (final i in ins)
      TxFlowEntry(
        role: TxFlowRole.input,
        tag: i.isMine ? 'Your coin' : 'Payer',
        title: i.outpoint ?? i.address,
        amount: coin(i.amountSats),
        sats: i.amountSats,
      ),
    if (kept)
      TxFlowEntry(
        role: TxFlowRole.input,
        tag: 'Your coin',
        title: '',
        amount: authorised ? 'Being added' : 'Not added yet',
        sats: session.proposal?.contributed?.amountSats,
        placeholder: true,
      ),
  ];
  final outputs = [
    for (final o in outs)
      TxFlowEntry(
        role: o.isMine ? TxFlowRole.recipient : TxFlowRole.change,
        tag: o.isMine ? 'To you' : 'Their change',
        title: o.address,
        amount: coin(o.amountSats),
        note: notes && o.isMine && added ? '+ your coin' : null,
        sats: o.amountSats,
      ),
    TxFlowEntry(
      role: TxFlowRole.fee,
      title: 'Network fee',
      amount: '${groupSats(fee)} sats',
      mono: false,
      sats: fee,
    ),
  ];
  var scale = 1;
  for (final e in [...inputs, ...outputs]) {
    final v = e.sats;
    if (v != null && v > scale) scale = v;
  }
  return TxFlowDiagram(
    framed: false,
    compact: true,
    sideBySide: true,
    scaleSats: scale,
    inputs: inputs,
    outputs: outputs,
  );
}

/// A payjoin link as a QR code, the Payjoin mark in its centre.
///
/// The mark sits on a white disc just larger than itself, so no module
/// touches it and no plate shows on the code's white. The disc covers
/// [discShare] of the side across (about 2 % of the code's area), which
/// error correction level Q (a quarter of the code words) rebuilds with room
/// to spare. With no [uri] the frame is empty and the mark faded: the link
/// is being made ([making]: a stroke in the wallet's accent runs round the
/// frame) or is no longer open. The code comes in with a short fade and
/// scale; the mark stays where it is.
class PayjoinQr extends StatelessWidget {
  const PayjoinQr({
    super.key,
    required this.uri,
    required this.side,
    this.making = false,
  });

  final String? uri;
  final double side;
  final bool making;

  /// The disc's diameter over the code's side.
  static const double discShare = 0.165;

  /// The mark's side over the code's side: inside the disc, with a margin.
  static const double markShare = 0.14;

  static const int errorCorrection = QrErrorCorrectLevel.Q;

  @override
  Widget build(BuildContext context) {
    final data = uri;
    // Keyed by its payload, like Receive's code: a new link is a new code,
    // and a test reads back what a camera would.
    final Widget code = data == null
        ? SizedBox.square(key: const ValueKey<String>(''), dimension: side)
        : QrImageView(
            key: ValueKey<String>(data),
            data: data,
            version: QrVersions.auto,
            errorCorrectionLevel: errorCorrection,
            size: side,
            padding: EdgeInsets.zero,
            semanticsLabel: 'Payjoin link QR code',
          );
    final tile = Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      ),
      child: SizedBox.square(
        dimension: side,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedSwitcher(
              duration: AppMotion.of(context, AppMotion.emphasized),
              switchInCurve: AppMotion.enter,
              switchOutCurve: AppMotion.exit,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.92, end: 1).animate(animation),
                  child: child,
                ),
              ),
              child: code,
            ),
            AnimatedOpacity(
              opacity: data == null ? 0.3 : 1,
              duration: AppMotion.of(context, AppMotion.standard),
              curve: AppMotion.settle,
              child: Container(
                width: side * discShare,
                height: side * discShare,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: PayjoinMark(size: side * markShare),
              ),
            ),
          ],
        ),
      ),
    );
    return LiveEdge(
      mode: making ? LiveEdgeMode.working : LiveEdgeMode.off,
      color: AppScheme.of(context).accent,
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      width: 2,
      child: tile,
    );
  }
}

/// [link] as spans: the [address] in it (found whatever its case — a
/// payjoin link may carry it upper-cased) in the ink, the rest lighter.
TextSpan payjoinLinkSpans(String link, String address, AppScheme s) {
  final at = address.isEmpty
      ? -1
      : link.toLowerCase().indexOf(address.toLowerCase());
  final rest = TextStyle(color: s.inkSecondary);
  if (at < 0) return TextSpan(text: link, style: rest);
  final end = at + address.length;
  return TextSpan(
    children: [
      if (at > 0) TextSpan(text: link.substring(0, at), style: rest),
      TextSpan(
        text: link.substring(at, end),
        style: TextStyle(color: s.ink),
      ),
      if (end < link.length) TextSpan(text: link.substring(end), style: rest),
    ],
  );
}
