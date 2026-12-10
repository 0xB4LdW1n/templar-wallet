import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/app_state.dart';
import '../../bridge/wallet_bridge.dart';
import '../../services/price_service.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_password_gate.dart';
import '../../shared/widgets/banners.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/code_box.dart';
import '../../shared/widgets/hex_text.dart';
import '../../shared/widgets/live_edge.dart';
import '../../shared/widgets/phase_steps.dart';
import '../../shared/widgets/seal_mark.dart';
import '../../shared/widgets/tx_flow.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'models/payjoin.dart';
import 'payjoin_settle.dart';

// A payjoin send, start to end, in one dialog (the owner's decisions of
// 2026-12-10): Sign → Receiver → Sign again → Send.
//
// The payment is signed first, as it is reviewed; the engine keeps it as
// the fallback and hands it to the receiver. For a minute the app asks the
// receiver's directory for a proposal; when one comes and passes the
// engine's checks, the user sees the payment as signed beside the payment
// as it will go out, and signs again. At any point after the hand-over the
// way on is "Send without payjoin", which broadcasts the payment as it was
// signed — and that is also what happens by itself when the minute runs
// out. "Cancel" is there too (the owner's choice, "Annulla vero, anche
// dopo"): a payment that never left this device is dropped for free; one
// the receiver may hold is voided by a transaction that spends its coins
// back to this wallet, for a small fee, after a confirmation with the
// engine's figures. A payment stopped that way and then kept ("Close, keep
// it": the engine says `cancel_pending`) is never sent by itself again —
// not by the minute, not when it is reopened: it waits for the user's
// decision. The engine does every step; this dialog only drives them.

/// How the wallet signs, which decides the route of both signatures.
enum PayjoinSignerKind {
  /// The key is on this computer: the engine signs, behind the password
  /// gate, once per signature.
  software,

  /// A USB device approves each signature.
  device,

  /// An air-gapped signer, by QR, once per signature.
  airgap,

  /// A multisig quorum: this wallet's key behind the gate, the co-signers
  /// through the hand-off sheet, once per signature.
  multisig,
}

/// The two signatures of a payjoin. A software wallet signs in the engine;
/// every other kind signs elsewhere and hands back a fully signed PSBT.
class PayjoinSigner {
  const PayjoinSigner.software()
    : kind = PayjoinSignerKind.software,
      signOriginal = null,
      signProposal = null,
      signCancel = null;

  const PayjoinSigner.external({
    required this.kind,
    required Future<String?> Function() this.signOriginal,
    required Future<String?> Function(String proposalPsbt) this.signProposal,
    required Future<String?> Function(String cancelPsbt) this.signCancel,
  }) : assert(kind != PayjoinSignerKind.software);

  final PayjoinSignerKind kind;

  /// Signs the payment as it was reviewed and returns it fully signed.
  /// Never broadcasts. Null: the user backed out, nothing was signed.
  final Future<String?> Function()? signOriginal;

  /// Signs the receiver's proposal and returns it fully signed. Null: the
  /// user backed out.
  final Future<String?> Function(String proposalPsbt)? signProposal;

  /// Signs the transaction that cancels the payment (the engine's preview)
  /// and returns it fully signed. Null: the user backed out.
  final Future<String?> Function(String cancelPsbt)? signCancel;

  bool get isSoftware => kind == PayjoinSignerKind.software;

  /// The second signature can take longer than a dialog stays open: the
  /// session waits, and the wallet brings the user back to it.
  bool get canFinishLater =>
      kind == PayjoinSignerKind.airgap || kind == PayjoinSignerKind.multisig;
}

/// The payment as it was reviewed, to be signed and started as a payjoin.
class PayjoinStartRequest {
  const PayjoinStartRequest({
    required this.uri,
    required this.feeRate,
    required this.amountSats,
    this.utxos,
  });

  /// The payment link, whole, as it was pasted or scanned.
  final String uri;
  final double feeRate;
  final int amountSats;

  /// The coins Review showed: the payment signed is the payment reviewed.
  final List<String>? utxos;
}

/// How the dialog closed.
class PayjoinResult {
  const PayjoinResult.sent({required String this.txid, required this.payjoin})
    : deferred = false,
      cancelled = false;

  /// Left for later — the second signature, or the choice "Close, keep it"
  /// — the session stays open.
  const PayjoinResult.deferred()
    : txid = null,
      payjoin = false,
      deferred = true,
      cancelled = false;

  /// The session ended unsent after the hand-over (its coins were spent by
  /// another transaction) and was forgotten: the draft is gone too.
  const PayjoinResult.notSent()
    : txid = null,
      payjoin = false,
      deferred = false,
      cancelled = false;

  /// The user cancelled the payment after the first signature: dropped
  /// before it left this device, or voided by a transaction of this
  /// wallet's. The draft is gone too.
  const PayjoinResult.cancelled()
    : txid = null,
      payjoin = false,
      deferred = false,
      cancelled = true;

  /// The broadcast transaction; null when the session was left for later.
  final String? txid;

  /// The payjoin went out (not the payment as it was signed).
  final bool payjoin;

  /// The second signature was left for later; the session stays open.
  final bool deferred;

  /// The payment was cancelled.
  final bool cancelled;
}

/// Run a payjoin: [start] a new one, or pick up [resume] where it stands.
/// Null: nothing was handed to the receiver and nothing was sent (the user
/// backed out before the first signature, or it could not start).
///
/// [onBroadcast] runs the moment a transaction is on the network, before the
/// receipt is closed; [onSettled] once the dialog reached an end — a
/// transaction went out, the payment was cancelled, or it cannot go out.
/// [now] is the clock the one-minute wait is read on.
Future<PayjoinResult?> showPayjoinSendDialog(
  BuildContext context, {
  required WalletBridge bridge,
  required String walletId,
  required PayjoinSigner signer,
  PayjoinStartRequest? start,
  PayjoinSession? resume,
  DateTime Function() now = DateTime.now,
  void Function(String txid)? onBroadcast,
  VoidCallback? onSettled,
  void Function(String txid)? onViewInActivity,
}) {
  assert((start == null) != (resume == null));
  return showAppDialog<PayjoinResult>(
    context,
    barrierDismissible: false,
    builder: (_) => PayjoinSendDialog(
      bridge: bridge,
      walletId: walletId,
      signer: signer,
      start: start,
      resume: resume,
      now: now,
      onBroadcast: onBroadcast,
      onSettled: onSettled,
      onViewInActivity: onViewInActivity,
    ),
  );
}

enum _Phase {
  /// The first signature, then the start.
  sign,

  /// The signed payment is with the receiver; waiting for its proposal.
  wait,

  /// The receiver's proposal passed the checks: the second review.
  proposal,

  /// A transaction went out: the receipt.
  done,

  /// Nothing went out and nothing can: another transaction spent the
  /// payment's coins.
  ended,

  /// "Cancel" after the first signature: the transaction that voids the
  /// payment, the question with its figures, its signature and broadcast.
  cancel,

  /// The payment was cancelled: dropped before it left this device, or
  /// voided by a transaction of this wallet's ([_txid]).
  cancelled,

  /// The user stopped this payment and kept it (`cancel_pending`): still
  /// signed, sent by nothing but the user's own choice — cancel it, or
  /// send it as signed.
  kept,
}

class PayjoinSendDialog extends StatefulWidget {
  const PayjoinSendDialog({
    super.key,
    required this.bridge,
    required this.walletId,
    required this.signer,
    this.start,
    this.resume,
    this.now = DateTime.now,
    this.onBroadcast,
    this.onSettled,
    this.onViewInActivity,
  });

  final WalletBridge bridge;
  final String walletId;
  final PayjoinSigner signer;
  final PayjoinStartRequest? start;
  final PayjoinSession? resume;
  final DateTime Function() now;
  final void Function(String txid)? onBroadcast;
  final VoidCallback? onSettled;
  final void Function(String txid)? onViewInActivity;

  @override
  State<PayjoinSendDialog> createState() => _PayjoinSendDialogState();
}

class _PayjoinSendDialogState extends State<PayjoinSendDialog> {
  _Phase _phase = _Phase.sign;
  PayjoinSession? _session;

  /// The session this dialog drives, kept from the sync hook's steps.
  String? _driven;

  /// A signature or a call is under way.
  bool _busy = false;

  /// What went wrong, in the engine's words. Before the hand-over it is an
  /// error like any other; after it, a note beside the way on.
  String? _error;

  /// A PSBT signed elsewhere that the engine has not taken yet, kept so a
  /// start that failed is retried without signing again.
  String? _signedOriginal;

  /// The payment as it was signed is on its way out: set once, so the
  /// countdown and a button pressed at the same moment send it once.
  bool _settling = false;
  PayjoinFallbackCause? _cause;

  /// The last round did not get through (the session is unchanged).
  bool _roundMissed = false;

  Timer? _ticker;
  Timer? _nextRound;
  bool _roundInFlight = false;

  /// The round in flight: a cancel lets it land first (it may be the one
  /// that hands the payment over).
  Future<void>? _roundCall;

  /// The transaction that cancels the payment, as the engine built it.
  PayjoinCancelPreview? _voiding;

  // The receipt.
  String? _txid;
  bool _sentAsPayjoin = false;

  @override
  void initState() {
    super.initState();
    final resume = widget.resume;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (resume != null) {
        _enter(resume);
      } else {
        _signFirst();
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _nextRound?.cancel();
    final driven = _driven;
    if (driven != null) PayjoinSettle.release(driven);
    super.dispose();
  }

  // ── The steps ───────────────────────────────────────────────────────────────

  String get _computer =>
      AppLayout.isMobilePlatform ? 'this device' : 'this computer';

  /// The first signature, then the start: the engine keeps the payment as
  /// signed and opens the session. Nothing has left the wallet yet.
  Future<void> _signFirst() async {
    final start = widget.start!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var signed = _signedOriginal;
      if (signed == null) {
        if (widget.signer.isSoftware) {
          final ok = await showSpendPasswordGate(
            context,
            message:
                'Templar is about to sign this payment with the key stored '
                'on $_computer. It goes to the receiver first, who can add '
                'one of their coins; you sign once more before it is sent.',
          );
          if (!ok) return _backOut();
        } else {
          signed = await widget.signer.signOriginal!();
          if (signed == null) return _backOut();
          _signedOriginal = signed;
        }
      }
      if (!mounted) return;
      final session = await widget.bridge.payjoinStart(
        walletId: widget.walletId,
        uri: start.uri,
        feeRate: start.feeRate,
        amountSats: start.amountSats,
        utxos: start.utxos,
        signedPsbt: signed,
      );
      if (!mounted) return;
      _signedOriginal = null;
      setState(() => _busy = false);
      unawaited(_syncUnderWay());
      _enter(session);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = PayjoinErrors.text(e);
      });
    }
  }

  /// Backed out of the first signature: nothing was signed, nothing goes
  /// anywhere, Review is where the user left it.
  void _backOut() {
    if (mounted) Navigator.of(context).pop();
  }

  /// Show [session] where it stands, and carry on from there.
  void _enter(PayjoinSession session) {
    _session = session;
    // Left to this dialog by the sync hook while it is open.
    if (_driven != session.id) {
      final before = _driven;
      if (before != null) PayjoinSettle.release(before);
      PayjoinSettle.drive(_driven = session.id);
    }
    switch (session.state) {
      case PayjoinState.created:
      case PayjoinState.waiting:
        // Stopped by the user and kept: no wait, no minute, no send.
        if (session.cancelPending) return _keep(session);
        if (_left <= Duration.zero) {
          // The minute ran out while the app was closed: the payment goes
          // out as it was signed, as it would have at zero.
          _fallback(PayjoinFallbackCause.timeout);
          return;
        }
        setState(() => _phase = _Phase.wait);
        _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
        _round();
      case PayjoinState.proposalReady:
        _stopWaiting();
        setState(() => _phase = _Phase.proposal);
      case PayjoinState.failed
          when session.reasonCode == kPayjoinSpentElsewhere:
        _endSpentElsewhere(session);
      case PayjoinState.failed:
      case PayjoinState.expired:
        if (session.originalExposed && session.cancelPending) {
          _keep(session);
        } else if (session.originalExposed) {
          // The receiver holds the signed payment: it must go out.
          _fallback(PayjoinFallbackCause.session);
        } else {
          _endBeforeHandOver(session);
        }
      case PayjoinState.completed:
        _receipt(session.txid ?? '', payjoin: true);
      case PayjoinState.fallback:
        _cause ??= PayjoinFallbackCause.session;
        _receipt(session.txid ?? session.originalTxid, payjoin: false);
      case PayjoinState.cancelled:
        _cancelled(session.txid);
      case PayjoinState.unknown:
        setState(() {
          _phase = _Phase.wait;
          _error = 'This payjoin is in a state this app does not know';
        });
    }
  }

  /// The session closed before the receiver got anything (a link that
  /// expired, a refusal at the door): an error like any other. The session
  /// is dropped so its coins are free again; nothing is sent.
  Future<void> _endBeforeHandOver(PayjoinSession session) async {
    _stopWaiting();
    try {
      await widget.bridge.payjoinForget(widget.walletId, session.id);
    } catch (_) {
      // Kept by the engine: it shows on Compose, where it can be ended.
    }
    if (!mounted) return;
    unawaited(_syncUnderWay());
    setState(() {
      _session = null;
      _phase = _Phase.sign;
      _busy = false;
      _error = payjoinSessionReason(session) ?? 'The payjoin ended';
    });
  }

  /// Keeps the dot beside Send in step with the engine: on once a session
  /// is open, off once it settles. Best effort.
  Future<void> _syncUnderWay() async {
    final app = maybeAppState(context);
    if (app == null) return;
    try {
      final sessions = await widget.bridge.payjoinList(widget.walletId);
      app.setPayjoinsUnderWay(widget.walletId, [
        for (final p in sessions)
          if (p.state.isOpen) p.id,
      ]);
    } catch (_) {}
  }

  /// Another transaction of this wallet spent the payment's coins: neither
  /// transaction can go out. Said plainly; the session is forgotten (the
  /// engine allows it), so Activity drops its row.
  Future<void> _endSpentElsewhere(PayjoinSession session) async {
    _stopWaiting();
    widget.onSettled?.call();
    setState(() {
      _session = session;
      _busy = false;
      _error = null;
      _phase = _Phase.ended;
    });
    try {
      await widget.bridge.payjoinForget(widget.walletId, session.id);
    } catch (_) {
      // Kept by the engine; Activity still says "Not sent" on its row.
    }
    if (mounted) unawaited(_syncUnderWay());
  }

  /// A call answered `PAYJOIN_STATE`: the session moved on without this
  /// dialog (the wallet's history settled it). Read it again and show it
  /// where it stands.
  Future<bool> _reread() async {
    final s = _session;
    if (s == null) return false;
    final now = await _fresh(s.id);
    // Nothing new: the call's own error stands.
    if (now == null || now.state == s.state || !mounted) return false;
    _settling = false;
    _enter(now);
    return true;
  }

  /// The session as the engine has it now; null when it cannot say.
  Future<PayjoinSession?> _fresh(String id) async {
    try {
      return (await widget.bridge.payjoinList(
        widget.walletId,
      )).where((p) => p.id == id).firstOrNull;
    } catch (_) {
      return null;
    }
  }

  /// How long the payment still waits for the receiver.
  Duration get _left {
    final s = _session;
    if (s == null) return kPayjoinWait;
    return s.createdAt.add(kPayjoinWait).difference(widget.now());
  }

  void _tick() {
    if (!mounted || _phase != _Phase.wait || _settling) return;
    if (_left <= Duration.zero) {
      _fallback(PayjoinFallbackCause.timeout);
      return;
    }
    setState(() {});
  }

  /// One round, then the next after a pause. Never two at once: a round can
  /// hold its call open on the directory for a while.
  Future<void> _round() async {
    final s = _session;
    if (s == null || _phase != _Phase.wait || _settling || _roundInFlight) {
      return;
    }
    _roundInFlight = true;
    try {
      final call = widget.bridge.payjoinStep(widget.walletId, s.id);
      _roundCall = call.then<void>((_) {}, onError: (_) {});
      final next = await call;
      if (!mounted || _phase != _Phase.wait || _settling) return;
      // A round that did not get through leaves the session as it was:
      // the wait goes on.
      _roundMissed = next.lastError != null;
      if (next.state == PayjoinState.created ||
          next.state == PayjoinState.waiting) {
        setState(() => _session = next);
      } else {
        _enter(next);
      }
    } catch (e) {
      // A round still running (busy) is no news; anything else means this
      // one did not get through. The wait goes on either way.
      if (mounted && !PayjoinErrors.hasTag(e, PayjoinErrors.busy)) {
        setState(() => _roundMissed = true);
      }
    } finally {
      _roundInFlight = false;
      _roundCall = null;
    }
    if (mounted && _phase == _Phase.wait && !_settling) {
      _nextRound = Timer(kPayjoinPollInterval, _round);
    }
  }

  void _stopWaiting() {
    _ticker?.cancel();
    _ticker = null;
    _nextRound?.cancel();
    _nextRound = null;
  }

  /// The second signature, then the broadcast of the payjoin.
  Future<void> _signAgain() async {
    final s = _session;
    final psbt = s?.proposalPsbt;
    if (s == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      String? signed;
      if (widget.signer.isSoftware) {
        final ok = await showSpendPasswordGate(
          context,
          message:
              'Templar is about to sign the receiver\'s proposal with the '
              'key stored on $_computer: your payment, with their coin '
              'added. It is sent right after.',
          confirmLabel: 'Sign and send',
        );
        if (!ok) {
          if (mounted) setState(() => _busy = false);
          return;
        }
      } else {
        if (psbt == null) {
          throw StateError('The proposal came without a PSBT to sign');
        }
        signed = await widget.signer.signProposal!(psbt);
        if (signed == null) {
          if (mounted) setState(() => _busy = false);
          return;
        }
      }
      if (!mounted) return;
      final txid = await widget.bridge.payjoinFinish(
        widget.walletId,
        s.id,
        signedPsbt: signed,
      );
      widget.onBroadcast?.call(txid);
      if (!mounted) return;
      _receipt(txid, payjoin: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      if (PayjoinErrors.hasTag(e, PayjoinErrors.state)) {
        // The payment as signed is already out — the receiver broadcast it.
        // The engine records it through the fallback; nothing is sent twice.
        _fallback(PayjoinFallbackCause.alreadyOut);
        return;
      }
      setState(() => _error = PayjoinErrors.text(e));
    }
  }

  /// Send the payment as it was signed. Once: the countdown, a button and
  /// a closed session can all ask at the same moment.
  Future<void> _fallback(PayjoinFallbackCause cause) async {
    final s = _session;
    if (s == null || _settling) return;
    _settling = true;
    _cause = cause;
    _stopWaiting();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final txid = await widget.bridge.payjoinFallback(
        widget.walletId,
        s.id,
        cause: cause.engineCause,
      );
      widget.onBroadcast?.call(txid);
      if (!mounted) return;
      _receipt(txid, payjoin: false);
    } catch (e) {
      if (!mounted) return;
      // Settled meanwhile (the payjoin went out, or its coins were spent
      // elsewhere): show what happened rather than an error.
      if (PayjoinErrors.hasTag(e, PayjoinErrors.state) && await _reread()) {
        return;
      }
      if (!mounted) return;
      // Still signed, still valid: it waits for the user to try again.
      setState(() {
        _busy = false;
        _error = PayjoinErrors.text(e);
      });
    }
  }

  void _retryFallback() {
    final cause = _cause ?? PayjoinFallbackCause.chosen;
    _settling = false;
    _fallback(cause);
  }

  // ── Cancel ──────────────────────────────────────────────────────────────────

  /// "Cancel", after the first signature. The countdown and the rounds stop
  /// first, so nothing goes out behind the question; a round already
  /// running is let land (it may be the one that hands the payment over),
  /// then the session is read afresh. A payment that never left this device
  /// is dropped at once, for free; one the receiver may hold needs the
  /// transaction that spends its coins back, which the engine builds.
  Future<void> _cancel() async {
    final s = _session;
    if (s == null || _busy) return;
    _stopWaiting();
    setState(() {
      _phase = _Phase.cancel;
      _busy = true;
      _error = null;
      _voiding = null;
    });
    await _roundCall;
    final now = await _fresh(s.id) ?? s;
    if (!mounted) return;
    _session = now;
    if (_settled(now)) return;
    if (!now.originalExposed) {
      try {
        await widget.bridge.payjoinForget(widget.walletId, now.id);
        if (mounted) _cancelled(null);
        return;
      } catch (e) {
        // Handed over after all: then it takes a cancellation.
        if (!PayjoinErrors.hasTag(e, PayjoinErrors.originalExposed)) {
          if (mounted) {
            setState(() {
              _busy = false;
              _error = PayjoinErrors.text(e);
            });
          }
          return;
        }
      }
    }
    if (!mounted) return;
    try {
      final voiding = await widget.bridge.payjoinCancelPreview(
        widget.walletId,
        now.id,
      );
      if (!mounted) return;
      setState(() {
        _voiding = voiding;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (PayjoinErrors.hasTag(e, PayjoinErrors.state) &&
          _settled(await _fresh(now.id))) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = PayjoinErrors.text(e);
      });
    }
  }

  /// The session moved on meanwhile — the payment went out, it was
  /// cancelled, or another transaction spent its coins: show that, as for
  /// any other session in that state. False: still open, the cancel goes on.
  bool _settled(PayjoinSession? now) {
    if (now == null || !mounted) return false;
    if (now.state.isOpen && now.reasonCode != kPayjoinSpentElsewhere) {
      return false;
    }
    _settling = false;
    // Its own reason, not an earlier send's that failed.
    _cause = null;
    _enter(now);
    return true;
  }

  /// "Cancel payment": sign the cancellation (behind the password, or by
  /// the wallet's own signer) and send it. A signed copy the engine kept
  /// from an earlier try is sent again as it is, with no new signature.
  Future<void> _voidPayment() async {
    final s = _session;
    final voiding = _voiding;
    if (s == null || voiding == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      String? signed;
      if (!voiding.signed) {
        if (widget.signer.isSoftware) {
          final ok = await showSpendPasswordGate(
            context,
            message:
                'Templar is about to sign a transaction that sends this '
                'payment\'s coins back to you, with the key stored on '
                '$_computer. It is sent right after; once it confirms, the '
                'payment you signed can no longer go out.',
            confirmLabel: 'Sign and send',
          );
          if (!ok) {
            if (mounted) setState(() => _busy = false);
            return;
          }
        } else {
          signed = await widget.signer.signCancel!(voiding.psbt);
          if (signed == null) {
            if (mounted) setState(() => _busy = false);
            return;
          }
        }
      }
      if (!mounted) return;
      final txid = await widget.bridge.payjoinCancel(
        widget.walletId,
        s.id,
        signedPsbt: signed,
      );
      widget.onBroadcast?.call(txid);
      if (!mounted) return;
      _cancelled(txid);
    } catch (e) {
      if (!mounted) return;
      if (PayjoinErrors.hasTag(e, PayjoinErrors.state) &&
          _settled(await _fresh(s.id))) {
        return;
      }
      final error = PayjoinErrors.text(e);
      // Whether the signed cancellation was kept — "Try again" then sends
      // it with no new signature — is the engine's to say.
      PayjoinCancelPreview? kept;
      try {
        kept = await widget.bridge.payjoinCancelPreview(widget.walletId, s.id);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error;
        if (kept != null) _voiding = kept;
      });
    }
  }

  void _cancelled(String? txid) {
    _stopWaiting();
    unawaited(_syncUnderWay());
    widget.onSettled?.call();
    setState(() {
      _busy = false;
      _error = null;
      _phase = _Phase.cancelled;
      _txid = txid;
      _sentAsPayjoin = false;
    });
  }

  /// "Close, keep it": the session stays as it is, the open row in
  /// Activity, to be decided later.
  void _closeKept() =>
      Navigator.of(context).pop(const PayjoinResult.deferred());

  /// A session the user stopped and kept: shown as it stands, with the two
  /// ways on. Nothing runs and nothing is sent until the user picks one.
  void _keep(PayjoinSession session) {
    _stopWaiting();
    setState(() {
      _session = session;
      _phase = _Phase.kept;
      _busy = false;
      _error = null;
    });
  }

  /// "Send it as signed", from a kept session: the user's own choice.
  void _sendKept() {
    _settling = false;
    _fallback(PayjoinFallbackCause.chosen);
  }

  void _receipt(String txid, {required bool payjoin}) {
    _stopWaiting();
    unawaited(_syncUnderWay());
    widget.onSettled?.call();
    setState(() {
      _busy = false;
      _error = null;
      _phase = _Phase.done;
      _txid = txid;
      _sentAsPayjoin = payjoin;
    });
  }

  void _finishLater() =>
      Navigator.of(context).pop(const PayjoinResult.deferred());

  void _close() {
    final txid = _txid;
    Navigator.of(context).pop(
      _phase == _Phase.cancelled
          ? const PayjoinResult.cancelled()
          : txid == null
          ? null
          : PayjoinResult.sent(txid: txid, payjoin: _sentAsPayjoin),
    );
  }

  // ── Words and figures ───────────────────────────────────────────────────────

  bool get _useSats => maybeAppState(context)?.useSats ?? false;

  String _coin(int sats) => PriceService.formatUnit(sats, sat: _useSats);

  /// The payment is being sent as it was signed (or that send failed and
  /// waits for "Try again"): no longer waiting for the receiver, no second
  /// signature to come.
  bool get _sendingAsSigned =>
      _settling && (_phase == _Phase.wait || _phase == _Phase.proposal);

  String get _semantic => _sendingAsSigned
      ? (_error == null
            ? 'Signed once; sending it as signed, without payjoin'
            : 'Signed once; not sent yet, the send failed')
      : _phaseSemantic;

  String get _phaseSemantic => switch (_phase) {
    _Phase.sign =>
      'Signing the payment; the receiver, a second signature '
          'and the send come next',
    _Phase.wait => 'Signed once; waiting for the receiver',
    _Phase.proposal => 'The receiver answered; sign again next',
    _Phase.done => 'Sent',
    _Phase.ended => 'Not sent',
    _Phase.cancel => 'Cancelling the payment',
    _Phase.cancelled => 'Payment cancelled',
    _Phase.kept => 'Signed once; you stopped it, not sent yet',
  };

  int get _stepIndex => switch (_phase) {
    _Phase.sign => 0,
    _Phase.wait => 1,
    _Phase.proposal => 2,
    _Phase.done ||
    _Phase.ended ||
    _Phase.cancel ||
    _Phase.cancelled ||
    _Phase.kept => 4,
  };

  /// The engine kept the signed cancellation and its broadcast failed.
  bool get _voidUnsent => _error != null && (_voiding?.signed ?? false);

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final wide = _phase == _Phase.proposal && !phone;
    final body = switch (_phase) {
      _Phase.sign => _signBody(s),
      _Phase.wait => _waitBody(s),
      _Phase.proposal => _proposalBody(s, phone),
      _Phase.done => _receiptBody(s, phone),
      _Phase.ended => _endedBody(s),
      _Phase.cancel => _cancelBody(s),
      _Phase.cancelled => _cancelledBody(s, phone),
      _Phase.kept => _keptBody(s),
    };
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sendingAsSigned) ...[
          // The way it goes now: signed once, then sent as it is.
          PhaseSteps(
            steps: const [
              PhaseStep('Sign', signature: true),
              PhaseStep('Send'),
            ],
            current: 1,
            busy: _busy,
            dense: phone,
            semanticLabel: _semantic,
          ),
          const SizedBox(height: AppSpacing.lg),
        ] else if (_phase
            case _Phase.sign || _Phase.wait || _Phase.proposal) ...[
          PhaseSteps(
            steps: const [
              PhaseStep('Sign', signature: true),
              PhaseStep('Receiver'),
              PhaseStep('Sign again', signature: true),
              PhaseStep('Send'),
            ],
            current: _stepIndex,
            busy: _busy || _phase == _Phase.wait,
            dense: phone,
            semanticLabel: _semantic,
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        body,
      ],
    );
    return PopScope(
      // Before the first signature lands, or once a transaction went out.
      // In between the way out is "Send without payjoin".
      canPop: false,
      child: AppDialog(
        title: _phase == _Phase.done || _phase == _Phase.cancelled
            ? null
            : Text(_title),
        maxWidth: wide ? 960 : 560,
        // Working while something runs: a call, or the wait for the
        // receiver — not a send that failed and waits for "Try again", nor
        // a question. Closed once a transaction went out (a payment
        // dropped before it left this device sent none).
        edge:
            _phase == _Phase.done ||
                (_phase == _Phase.cancelled && _txid != null)
            ? LiveEdgeMode.done
            : _phase == _Phase.cancelled
            ? LiveEdgeMode.off
            : (_busy || (_phase == _Phase.wait && !_settling))
            ? LiveEdgeMode.working
            : LiveEdgeMode.off,
        // Running in the wallet's colour, green only once it was sent
        // (the dialog's default).
        content: phone
            ? content
            : SizedBox(
                width: wide
                    ? math.min(880, MediaQuery.sizeOf(context).width - 96)
                    : 520,
                child: SingleChildScrollView(child: content),
              ),
        actions: _actions(phone),
      ),
    );
  }

  String get _title => _sendingAsSigned
      ? (_error == null ? 'Sending it as you signed it' : 'Not sent yet')
      : _phaseTitle;

  String get _phaseTitle => switch (_phase) {
    _Phase.sign => 'Sign the payment',
    _Phase.wait => 'Waiting for the receiver',
    _Phase.proposal => 'The receiver added a coin',
    _Phase.done => '',
    _Phase.ended => 'Not sent',
    _Phase.cancel => _voidUnsent ? 'Not cancelled yet' : 'Cancel this payment?',
    _Phase.cancelled => '',
    _Phase.kept => 'Not sent yet',
  };

  /// "Payjoin · to tb1q… · 0.00040000 BTC": what this is about, under the
  /// steps of every phase.
  Widget _subject(AppScheme s) {
    final session = _session;
    final address = session?.address;
    final amount = session?.amountSats ?? widget.start?.amountSats;
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpacing.xs,
      children: [
        Text('Payjoin', style: caption),
        if (address != null) ...[
          Text('· to', style: caption),
          HexText(
            address,
            truncate: true,
            style: AppTypography.monoSmall.copyWith(color: s.inkSecondary),
          ),
        ],
        if (amount != null)
          Text(
            '· ${_coin(amount)}',
            style: AppTypography.numericSmall.copyWith(color: s.inkSecondary),
          ),
      ],
    );
  }

  Widget _signBody(AppScheme s) {
    final body = AppTypography.bodyOf(context).copyWith(color: s.inkSecondary);
    final line = switch (widget.signer.kind) {
      PayjoinSignerKind.software =>
        'You sign the payment as you reviewed it. It goes to the receiver '
            'first; nothing is broadcast yet',
      PayjoinSignerKind.device =>
        'Approve the payment on your device. It asks a second time once the '
            'receiver has answered',
      PayjoinSignerKind.airgap =>
        'Sign the payment on your air-gap signer and bring it back. You sign '
            'a second time once the receiver has answered',
      PayjoinSignerKind.multisig =>
        'The payment needs every signature of the quorum before it goes to '
            'the receiver, and again once the receiver has answered',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _subject(s),
        const SizedBox(height: AppSpacing.md),
        if (_error != null) ...[
          DangerBanner(message: _error!),
          const SizedBox(height: AppSpacing.md),
        ],
        Text(line, style: body),
      ],
    );
  }

  Widget _endedBody(AppScheme s) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      _subject(s),
      const SizedBox(height: AppSpacing.md),
      Text(
        'This payment was not sent: its coins were spent by another '
        'transaction of this wallet, so neither it nor the payjoin can go '
        'out. Nothing else is needed.',
        style: AppTypography.bodyOf(context).copyWith(color: s.ink),
      ),
    ],
  );

  Widget _waitBody(AppScheme s) {
    final left = _left;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _subject(s),
        const SizedBox(height: AppSpacing.md),
        // About the wait: gone once the payment is sent as signed.
        if (!_settling) ...[
          Text(
            'The receiver can add one of their coins to your payment. If '
            'they do not answer, it goes out as you signed it',
            style: AppTypography.bodyOf(
              context,
            ).copyWith(color: s.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        if (_settling)
          Text(
            _error == null
                ? 'Sending it as you signed it…'
                : 'It is still signed and waits to be sent',
            style: AppTypography.body.copyWith(color: s.ink),
          )
        else
          Semantics(
            liveRegion: true,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Goes out as it is in ',
                    style: AppTypography.body.copyWith(color: s.ink),
                  ),
                  TextSpan(
                    text: payjoinClock(left),
                    style: AppTypography.numeric.copyWith(color: s.ink),
                  ),
                ],
              ),
            ),
          ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(_error!, style: AppTypography.caption.copyWith(color: s.ink)),
        ] else if (_roundMissed && !_settling) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            'The last try did not reach the receiver · trying again',
            style: AppTypography.caption.copyWith(color: s.inkSecondary),
          ),
        ],
      ],
    );
  }

  Widget _proposalBody(AppScheme s, bool phone) {
    final session = _session!;
    final proposal = session.proposal;
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _subject(s),
        const SizedBox(height: AppSpacing.lg),
        // On a phone the two diagrams stack and run long: the facts — the
        // payment unchanged, the fee's increase — come first, in view
        // beside Sign again.
        if (proposal != null && phone) ...[
          PayjoinFacts(session: session, proposal: proposal, coin: _coin),
          const SizedBox(height: AppSpacing.lg),
          PayjoinPair(session: session, proposal: proposal, coin: _coin),
        ] else if (proposal != null) ...[
          PayjoinPair(session: session, proposal: proposal, coin: _coin),
          const SizedBox(height: AppSpacing.lg),
          PayjoinFacts(session: session, proposal: proposal, coin: _coin),
        ],
        const SizedBox(height: AppSpacing.md),
        if (_error != null) ...[
          Text(_error!, style: AppTypography.caption.copyWith(color: s.ink)),
          const SizedBox(height: AppSpacing.sm),
        ],
        Text(
          _settling
              ? (_error == null
                    ? 'Sending it as you signed it…'
                    : 'It is still signed and waits to be sent')
              : 'Nothing is sent until you sign again. Send without payjoin '
                    'sends the payment as you signed it',
          style: caption,
        ),
      ],
    );
  }

  Widget _cancelBody(AppScheme s) {
    final voiding = _voiding;
    final body = AppTypography.bodyOf(context).copyWith(color: s.inkSecondary);
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _subject(s),
        const SizedBox(height: AppSpacing.md),
        if (voiding == null)
          Text(
            _error ?? 'Preparing the transaction that cancels it…',
            style: _error == null
                ? body
                : AppTypography.body.copyWith(color: s.ink),
          )
        else ...[
          Text(
            'The receiver may already hold your signed payment and could '
            'still send it. To void it, the wallet sends these coins back to '
            'you.',
            style: body,
          ),
          const SizedBox(height: AppSpacing.lg),
          _Fact(label: 'Comes back to you', value: _coin(voiding.amountSats)),
          _Fact(label: 'To your address', value: voiding.address, mono: true),
          _Fact(
            label: 'Fee',
            value:
                '${groupSats(voiding.feeSats)} sats · '
                '${_rate(voiding.feeRate)} sat/vB',
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(_error!, style: AppTypography.caption.copyWith(color: s.ink)),
          ],
          if (_voidUnsent) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'The cancellation is signed and waits to be sent',
              style: caption,
            ),
          ],
        ],
      ],
    );
  }

  Widget _keptBody(AppScheme s) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      _subject(s),
      const SizedBox(height: AppSpacing.md),
      Text(
        _busy
            ? 'Sending it as you signed it…'
            : 'You stopped this payment; it is still signed. Cancel it, or '
                  'send it as you signed it',
        style: AppTypography.bodyOf(context).copyWith(color: s.ink),
      ),
      if (_error != null) ...[
        const SizedBox(height: AppSpacing.sm),
        Text(_error!, style: AppTypography.caption.copyWith(color: s.ink)),
      ],
    ],
  );

  Widget _cancelledBody(AppScheme s, bool phone) {
    final voiding = _voiding;
    final txid = _txid;
    final app = maybeAppState(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Payment cancelled',
          textAlign: TextAlign.center,
          style: AppTypography.sectionTitle.copyWith(color: s.ink),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          txid == null
              ? 'Nothing left this device. Its coins are free again; it '
                    'cost nothing'
              : 'Its coins are on their way back to you. Once this confirms, '
                    'the payment you signed can no longer go out',
          textAlign: TextAlign.center,
          style: AppTypography.bodyOf(context).copyWith(color: s.inkSecondary),
        ),
        if (txid != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Broadcast to the Bitcoin ${app?.bitcoinNetworkName ?? 'testnet'}',
            textAlign: TextAlign.center,
            style: AppTypography.caption.copyWith(color: s.inkFaint),
          ),
          SizedBox(height: phone ? AppSpacing.lg : AppSpacing.xl),
          if (voiding != null) ...[
            _Fact(label: 'Back to you', value: _coin(voiding.amountSats)),
            _Fact(label: 'Fee', value: '${groupSats(voiding.feeSats)} sats'),
            const SizedBox(height: AppSpacing.md),
          ],
          CodeBox(value: txid, label: 'TxID'),
        ],
      ],
    );
  }

  Widget _receiptBody(AppScheme s, bool phone) {
    final session = _session;
    final proposal = session?.proposal;
    final receiverCoins = proposal?.receiverCoins ?? const <PayjoinIo>[];
    final String title;
    final String line;
    if (_sentAsPayjoin) {
      title = 'Sent';
      final n = proposal?.receiverInputs ?? receiverCoins.length;
      line = n == 1
          ? 'Payjoin · the receiver added 1 coin'
          : 'Payjoin · the receiver added $n coins';
    } else {
      title = 'Sent without payjoin';
      line = session == null
          ? 'Sent as you signed it'
          : payjoinFallbackReason(
              _cause ?? PayjoinFallbackCause.session,
              session,
            );
    }
    final fee = _sentAsPayjoin ? proposal?.feeSats : session?.originalFeeSats;
    final app = maybeAppState(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // One stamp per signature this payment took.
        Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SealMark(stamped: true, size: 48, semanticLabel: 'Signed'),
              if (_sentAsPayjoin) ...[
                const SizedBox(width: AppSpacing.sm),
                const SealMark(
                  stamped: true,
                  size: 48,
                  semanticLabel: 'Signed again',
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          title,
          textAlign: TextAlign.center,
          style: AppTypography.sectionTitle.copyWith(color: s.ink),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          line,
          textAlign: TextAlign.center,
          style: AppTypography.bodyOf(context).copyWith(color: s.inkSecondary),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Broadcast to the Bitcoin ${app?.bitcoinNetworkName ?? 'testnet'}',
          textAlign: TextAlign.center,
          style: AppTypography.caption.copyWith(color: s.inkFaint),
        ),
        SizedBox(height: phone ? AppSpacing.lg : AppSpacing.xl),
        if (session != null) ...[
          _Fact(label: 'To', value: session.address, mono: true),
          _Fact(label: 'Amount', value: _coin(session.amountSats)),
          if (fee != null) _Fact(label: 'Fee', value: '${groupSats(fee)} sats'),
          const SizedBox(height: AppSpacing.md),
        ],
        CodeBox(value: _txid ?? '', label: 'TxID'),
      ],
    );
  }

  List<Widget> _actions(bool phone) {
    final s = _session;
    // After the first signature: the quiet way out, never the primary.
    final cancel = GhostButton(
      label: 'Cancel',
      isFullWidth: phone,
      onPressed: s == null || _busy ? null : _cancel,
    );
    switch (_phase) {
      case _Phase.sign:
        if (_busy) return const [];
        return [
          GhostButton(
            label: 'Cancel',
            isFullWidth: phone,
            onPressed: () => Navigator.of(context).pop(),
          ),
          // A session resumed from the engine has no payment to sign again.
          if (widget.start != null)
            PrimaryButton(
              label: 'Try again',
              isFullWidth: phone,
              onPressed: _signFirst,
            ),
        ];
      case _Phase.wait:
        if (_settling) {
          return [
            if (_error != null) ...[
              cancel,
              PrimaryButton(
                label: 'Try again',
                isFullWidth: phone,
                onPressed: _retryFallback,
              ),
            ],
          ];
        }
        return [
          cancel,
          SecondaryButton(
            label: 'Send without payjoin',
            isFullWidth: phone,
            onPressed: s == null
                ? null
                : () => _fallback(PayjoinFallbackCause.chosen),
          ),
        ];
      case _Phase.proposal:
        if (_settling) {
          return [
            if (_error != null) ...[
              cancel,
              PrimaryButton(
                label: 'Try again',
                isFullWidth: phone,
                onPressed: _retryFallback,
              ),
            ],
          ];
        }
        return [
          if (widget.signer.canFinishLater)
            GhostButton(
              label: 'Finish later',
              isFullWidth: phone,
              onPressed: _busy ? null : _finishLater,
            ),
          cancel,
          SecondaryButton(
            label: 'Send without payjoin',
            isFullWidth: phone,
            onPressed: _busy
                ? null
                : () => _fallback(PayjoinFallbackCause.chosen),
          ),
          PrimaryButton(
            label: _busy ? 'Signing…' : 'Sign again',
            isFullWidth: phone,
            onPressed: _busy ? null : _signAgain,
          ),
        ];
      case _Phase.ended:
        return [
          PrimaryButton(
            label: 'Close',
            isFullWidth: phone,
            onPressed: () =>
                Navigator.of(context).pop(const PayjoinResult.notSent()),
          ),
        ];
      case _Phase.cancel:
        final voiding = _voiding;
        return [
          SecondaryButton(
            label: 'Close, keep it',
            isFullWidth: phone,
            onPressed: _busy ? null : _closeKept,
          ),
          if (voiding != null)
            PrimaryButton(
              label: _voidUnsent ? 'Try again' : 'Cancel payment',
              isLoading: _busy,
              isFullWidth: phone,
              onPressed: _busy ? null : _voidPayment,
            )
          else if (_error != null)
            PrimaryButton(
              label: 'Try again',
              isFullWidth: phone,
              onPressed: _busy ? null : _cancel,
            ),
        ];
      case _Phase.kept:
        // The two ways on, alike: neither is pressed for the user.
        return [
          GhostButton(
            label: 'Close, keep it',
            isFullWidth: phone,
            onPressed: _busy ? null : _closeKept,
          ),
          SecondaryButton(
            label: 'Cancel',
            isFullWidth: phone,
            onPressed: _busy ? null : _cancel,
          ),
          SecondaryButton(
            label: 'Send it as signed',
            isFullWidth: phone,
            onPressed: _busy ? null : _sendKept,
          ),
        ];
      case _Phase.done:
      case _Phase.cancelled:
        final txid = _txid;
        final app = maybeAppState(context);
        final explorer = app?.btcExplorerBase;
        final toActivity = widget.onViewInActivity;
        return [
          if (explorer != null && txid != null && txid.isNotEmpty)
            GhostButton(
              label: 'View in explorer',
              icon: Icons.open_in_new_outlined,
              isFullWidth: phone,
              onPressed: () => _openExplorer(explorer, txid),
            ),
          if (toActivity != null && txid != null && txid.isNotEmpty)
            SecondaryButton(
              label: 'View in activity',
              icon: Icons.history_outlined,
              isFullWidth: phone,
              onPressed: () {
                _close();
                toActivity(txid);
              },
            ),
          PrimaryButton(label: 'Done', isFullWidth: phone, onPressed: _close),
        ];
    }
  }

  Future<void> _openExplorer(String base, String txid) async {
    final trimmed = base.endsWith('/')
        ? base.substring(0, base.length - 1)
        : base;
    final uri = Uri.parse('$trimmed/tx/$txid');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

// ── The second review ─────────────────────────────────────────────────────────

/// The payment as it was signed beside the payment as it goes out, on one
/// scale — the fee bump's pair. "As you signed it" is the session's
/// `original`, as the engine recorded it; "As it goes out" the proposal.
class PayjoinPair extends StatelessWidget {
  const PayjoinPair({
    super.key,
    required this.session,
    required this.proposal,
    required this.coin,
  });

  final PayjoinSession session;
  final PayjoinProposal proposal;
  final String Function(int sats) coin;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final original = session.original;
    final change = original.outputs
        .where((o) => o.isMine)
        .fold<int>(0, (sum, o) => sum + o.amountSats);
    final theirs = proposal.receiverCoins.fold<int>(
      0,
      (sum, i) => sum + i.amountSats,
    );

    TxFlowEntry input(PayjoinIo i) => TxFlowEntry(
      role: TxFlowRole.input,
      tag: i.isMine ? null : 'Receiver',
      title: i.outpoint ?? i.address,
      amount: coin(i.amountSats),
      sats: i.amountSats,
    );
    TxFlowEntry fee(int sats, {String? note}) => TxFlowEntry(
      role: TxFlowRole.fee,
      title: 'Network fee',
      amount: '${groupSats(sats)} sats',
      mono: false,
      note: note,
      sats: sats,
    );

    final beforeIn = [for (final i in original.inputs) input(i)];
    final beforeOut = [
      for (final o in original.outputs)
        TxFlowEntry(
          role: o.isMine ? TxFlowRole.change : TxFlowRole.recipient,
          title: o.address,
          amount: coin(o.amountSats),
          sats: o.amountSats,
        ),
      fee(original.feeSats),
    ];
    final afterIn = [for (final i in proposal.inputs) input(i)];
    final afterOut = [
      for (final o in proposal.outputs)
        TxFlowEntry(
          role: o.isMine ? TxFlowRole.change : TxFlowRole.recipient,
          title: o.address,
          amount: coin(o.amountSats),
          note: o.isMine
              ? (change > 0 && o.amountSats != change
                    ? signedSats(o.amountSats - change)
                    : null)
              : (theirs > 0 && o.address == session.address
                    ? '+ their coin'
                    : null),
          sats: o.amountSats,
        ),
      fee(proposal.feeSats, note: signedSats(proposal.feeDeltaSats)),
    ];

    var scale = 1;
    for (final e in [...beforeIn, ...beforeOut, ...afterIn, ...afterOut]) {
      final v = e.sats;
      if (v != null && v > scale) scale = v;
    }
    final body = math.max(
      TxFlowDiagram.bodyHeight(
        inputs: beforeIn,
        outputs: beforeOut,
        compact: true,
        scaleSats: scale,
      ),
      TxFlowDiagram.bodyHeight(
        inputs: afterIn,
        outputs: afterOut,
        compact: true,
        scaleSats: scale,
      ),
    );
    TxFlowDiagram side(
      String title,
      List<TxFlowEntry> ins,
      List<TxFlowEntry> outs,
    ) => TxFlowDiagram(
      framed: false,
      compact: true,
      scaleSats: scale,
      minBodyHeight: phone ? null : body,
      title: title,
      inputs: ins,
      outputs: outs,
    );
    final arrow = Semantics(
      label: 'becomes',
      child: Icon(
        phone ? Icons.arrow_downward_outlined : Icons.arrow_forward_outlined,
        size: AppSpacing.navIcon,
        color: s.inkSecondary,
      ),
    );
    if (phone) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          side('As you signed it', beforeIn, beforeOut),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: arrow,
          ),
          side('As it goes out', afterIn, afterOut),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: side('As you signed it', beforeIn, beforeOut)),
        Padding(
          // Down by half the head row, to the middle of the boxes.
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xl + AppSpacing.xs,
            AppSpacing.lg,
            0,
          ),
          child: arrow,
        ),
        Expanded(child: side('As it goes out', afterIn, afterOut)),
      ],
    );
  }
}

/// The facts under the pair: the payment, the fee, the receiver's coin.
class PayjoinFacts extends StatelessWidget {
  const PayjoinFacts({
    super.key,
    required this.session,
    required this.proposal,
    required this.coin,
  });

  final PayjoinSession session;
  final PayjoinProposal proposal;
  final String Function(int sats) coin;

  @override
  Widget build(BuildContext context) {
    final coins = proposal.receiverCoins;
    final n = proposal.receiverInputs > 0
        ? proposal.receiverInputs
        : coins.length;
    final theirs = coins.fold<int>(0, (sum, i) => sum + i.amountSats);
    final allowed = session.feeAllowanceSats;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The engine refuses a proposal that changes what the receiver is
        // paid: one that reached this review pays the same.
        _Fact(
          label: 'Your payment',
          value: '${coin(session.amountSats)} · unchanged',
        ),
        _Fact(
          label: 'Fee',
          value: [
            '${groupSats(proposal.feeSats)} sats',
            signedSats(proposal.feeDeltaSats),
            'up to +${groupSats(allowed)} allowed',
          ].join(' · '),
        ),
        _Fact(
          label: n == 1
              ? 'The receiver added 1 coin'
              : 'The receiver added $n coins',
          value: coin(theirs),
        ),
      ],
    );
  }
}

/// A key on the left in the secondary ink, its figure on the right.
class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value, this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        children: [
          Text(
            label,
            style: AppTypography.label.copyWith(color: s.inkSecondary),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: mono
                ? Align(
                    alignment: Alignment.centerRight,
                    child: HexText(
                      value,
                      truncate: true,
                      style: AppTypography.monoSmall.copyWith(color: s.ink),
                    ),
                  )
                : Text(
                    value,
                    textAlign: TextAlign.end,
                    style: AppTypography.numeric.copyWith(color: s.ink),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Grouped digits: `12,480`.
String groupSats(int n) {
  final digits = n.abs().toString();
  final b = StringBuffer(n < 0 ? '−' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) b.write(',');
    b.write(digits[i]);
  }
  return b.toString();
}

/// `+204 sats`, `−204 sats`.
String signedSats(int n) => '${n >= 0 ? '+' : '−'}${groupSats(n.abs())} sats';

/// `2.56`, `3`, `10.5` — a fee rate without trailing zeros.
String _rate(double r) {
  var t = r.toStringAsFixed(2);
  if (t.contains('.')) {
    t = t.replaceFirst(RegExp(r'0+$'), '');
    if (t.endsWith('.')) t = t.substring(0, t.length - 1);
  }
  return t;
}
