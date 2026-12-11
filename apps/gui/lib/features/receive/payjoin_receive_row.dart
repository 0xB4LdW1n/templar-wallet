// "Use Payjoin": a button on the Bitcoin Receive screen, under "Request an
// amount", shown once Payjoin receive is on in Settings › Advanced (or while
// a receive session of the wallet is still under way).
//
// Pressed: the password once, then a payjoin link (the engine's session)
// made with the screen's amount and note, in a window of its own
// (`PayjoinReceiveWindow`), which the app answers by itself
// (`PayjoinReceiver`) — on this screen or any other, window open or hidden.
// While a link is under way the button breathes in the pending orange, the
// way a pending row does in Activity, one line under it says where it
// stands, and pressing it opens the same window again without the password.
// Software wallets only for now: on any other the button is there, inert,
// and says why.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../bridge/wallet_bridge.dart';
import '../../shared/widgets/buttons.dart';
import '../../shared/widgets/live_edge.dart';
import '../../shared/widgets/payjoin_mark.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../history/activity_rows.dart' show activityDotSpan;
import '../send/models/payjoin.dart';
import 'payjoin_receive_window.dart';
import 'payjoin_receiver.dart';

/// How long the row waits after the last keystroke in "Request an amount"
/// before it remakes a link nobody paid yet for the new amount or note.
const Duration kPayjoinRemakeAfter = Duration(milliseconds: 700);

/// Whether Bitcoin Receive shows the payjoin control for [walletId]: when
/// Payjoin receive is on in Settings › Advanced, or while a session of the
/// wallet is under way or a link is being made — turning the setting off
/// does not hide a link someone may be paying.
bool showsPayjoinReceive(AppState app, String walletId) {
  final receiver = PayjoinReceiver.instance;
  return app.payjoinReceiveEnabled ||
      receiver.makingIn(walletId) ||
      receiver.underWayOf(walletId).isNotEmpty;
}

class PayjoinReceiveRow extends StatefulWidget {
  const PayjoinReceiveRow({
    super.key,
    required this.bridge,
    required this.walletId,
    required this.amountSats,
    required this.label,
  });

  final WalletBridge bridge;
  final String walletId;

  /// What "Request an amount" asks for: the link carries it.
  final int? amountSats;
  final String label;

  @override
  State<PayjoinReceiveRow> createState() => _PayjoinReceiveRowState();
}

class _PayjoinReceiveRowState extends State<PayjoinReceiveRow> {
  final PayjoinReceiver _receiver = PayjoinReceiver.instance;

  /// Why the last start or remake failed.
  String? _error;
  Timer? _remake;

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

  /// The link asks for what "Request an amount" says.
  bool _matches(PayjoinReceiveSession s) =>
      s.amountSats == widget.amountSats && (s.label ?? '') == widget.label;

  /// The session of this wallet still under way, the newest: a link out, a
  /// payment arriving, or one being received the normal way.
  PayjoinReceiveSession? get _underWay {
    final all = _receiver.underWayOf(widget.walletId);
    return all.isEmpty ? null : all.first;
  }

  /// A link under way: its window again. Otherwise the password, a new link
  /// with the screen's amount and note, and its window over the screen.
  Future<void> _press() async {
    setState(() => _error = null);
    if (_underWay case final s?) return _open(id: s.id);
    if (!await confirmPayjoinReceive(context, answer: false) || !mounted) {
      return;
    }
    final making = _receiver.start(
      bridge: widget.bridge,
      app: context.read<AppState>(),
      walletId: widget.walletId,
      amountSats: widget.amountSats,
      label: widget.label,
    );
    // Said here too: the window may be hidden before the link is made.
    unawaited(
      making.then<void>(
        (_) {},
        onError: (Object e) {
          if (mounted) setState(() => _error = payjoinReceiveStartError(e));
        },
      ),
    );
    await _open(making: making);
  }

  Future<void> _open({String? id, Future<PayjoinReceiveSession>? making}) =>
      showPayjoinReceiveWindow(
        context,
        bridge: widget.bridge,
        walletId: widget.walletId,
        id: id,
        making: making,
        amountSats: widget.amountSats,
        label: widget.label,
      );

  /// "Request an amount" changed under a link nobody paid yet: remake it,
  /// under the password given when it was made. A link found without one
  /// waits for "Update link" in its window.
  Future<void> _remakeIfAuthorised() async {
    final s = _receiver.shownOf(widget.walletId);
    if (s == null ||
        s.state != PayjoinReceiveState.waiting ||
        _matches(s) ||
        !_receiver.isAuthorised(s.id)) {
      return;
    }
    try {
      await _receiver.remake(
        s.id,
        amountSats: widget.amountSats,
        label: widget.label,
      );
    } catch (e) {
      if (mounted) setState(() => _error = payjoinReceiveStartError(e));
    }
  }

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
    final phone = AppLayout.isPhone(context);
    final caption = AppTypography.caption.copyWith(color: s.inkSecondary);
    final making = supported && _receiver.makingIn(widget.walletId);
    final cancelling = supported && _receiver.cancellingIn(widget.walletId);
    final underWay = supported ? _underWay : null;
    // What ended unpaid in this run (expired, failed): its outcome, once.
    final shown = supported ? _receiver.shownOf(widget.walletId) : null;
    final ended = underWay == null && shown != null && !shown.state.isOpen
        ? shown
        : null;
    final pending = underWay != null && !making && !cancelling;
    final enabled = supported && !making && !cancelling;

    final Widget line;
    if (!supported) {
      line = Text(kPayjoinReceiveUnsupported, style: caption);
    } else if (making) {
      line = _status(context, 'Making the payjoin link…');
    } else if (cancelling) {
      line = _status(context, 'Cancelling the payjoin link…');
    } else if (underWay != null) {
      line = _status(context, _words(underWay));
    } else if (ended != null) {
      line = Text(
        payjoinReceiveStateWords(
          ended,
          authorised: _receiver.isAuthorised(ended.id),
        ),
        style: caption,
      );
    } else {
      line = Text(
        'Hides which coins are yours',
        style: AppTypography.caption.copyWith(color: s.inkFaint),
      );
    }
    // The engine's words when receiving it plainly did not go through.
    final failed = ended == null ? null : _receiver.errorOf(ended.id);

    final button = SecondaryButton(
      label: 'Use Payjoin',
      leading: PayjoinMark(
        size: phone ? 20 : AppSpacing.iconSmall,
        color: enabled ? s.accentGlyph : s.inkFaint,
      ),
      isFullWidth: true,
      isLoading: making,
      onPressed: enabled ? _press : null,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // A link under way breathes like a pending row in Activity: it waits
        // on the payer, and this is where it is found again.
        LiveEdge(
          mode: pending ? LiveEdgeMode.breathing : LiveEdgeMode.off,
          color: s.pending,
          borderRadius: BorderRadius.circular(
            phone ? AppSpacing.radiusPhoneControl : AppSpacing.radiusMd,
          ),
          width: 1.5,
          child: button,
        ),
        const SizedBox(height: AppSpacing.sm),
        line,
        if (failed != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(failed, style: AppTypography.caption.copyWith(color: s.danger)),
        ],
        if (_error case final error?) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(error, style: AppTypography.caption.copyWith(color: s.danger)),
        ],
      ],
    );
  }

  /// Where [session] stands, in one line.
  String _words(PayjoinReceiveSession session) {
    if (_receiver.receivingAsNormal(session.id) || !session.state.isOpen) {
      return 'Receiving it as a normal payment…';
    }
    final words = payjoinReceiveStateWords(
      session,
      authorised: _receiver.isAuthorised(session.id),
    );
    if (session.state != PayjoinReceiveState.waiting) return words;
    final left = session.expiresAt?.difference(DateTime.now());
    return [
      words,
      if (left != null && !left.isNegative) payjoinTimeLeft(left),
    ].join(' · ');
  }

  Widget _status(BuildContext context, String text) {
    final s = AppScheme.of(context);
    return Semantics(
      liveRegion: true,
      child: Text.rich(
        TextSpan(
          children: [
            activityDotSpan(s.pending),
            TextSpan(
              text: text,
              style: AppTypography.caption.copyWith(color: s.ink),
            ),
          ],
        ),
      ),
    );
  }
}
