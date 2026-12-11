// The notice a payment on a payjoin link gets wherever the user is in the
// wallet: "Received with Payjoin · +0.00010000 BTC", with "View" to its row
// in Activity, gone by itself after a few seconds. Inside the app, never a
// system notification.
//
// The receiver decides (`PayjoinReceiver.arrivals`: once per session, only a
// payment it saw come in, not while the link's own window shows it); the
// shell shows it, through the app's ScaffoldMessenger, on whatever page is
// open.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../app/routes.dart';
import '../../services/price_service.dart';
import '../../shared/widgets/payjoin_mark.dart';
import '../../shared/widgets/privacy.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'payjoin_receiver.dart';

/// How long the notice stays.
const Duration kPayjoinArrivalNoticeFor = Duration(seconds: 6);

/// Listens for payments on payjoin links and tells each once, over [child]
/// (the shell). Place it under the app's ScaffoldMessenger and its router.
class PayjoinArrivalNotices extends StatefulWidget {
  const PayjoinArrivalNotices({super.key, required this.child});

  final Widget child;

  @override
  State<PayjoinArrivalNotices> createState() => _PayjoinArrivalNoticesState();
}

class _PayjoinArrivalNoticesState extends State<PayjoinArrivalNotices> {
  StreamSubscription<PayjoinArrival>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = PayjoinReceiver.instance.arrivals.listen(_show);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _show(PayjoinArrival arrival) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final router = GoRouter.maybeOf(context);
    final txid = arrival.txid;
    final phone = AppLayout.isPhone(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          // A note at the foot of the page, not a band across the window.
          width: phone ? null : _desktopWidth,
          duration: kPayjoinArrivalNoticeFor,
          // It has an action and still goes by itself.
          persist: false,
          content: PayjoinArrivalNotice(arrival: arrival),
          action: router == null
              ? null
              : SnackBarAction(
                  label: 'View',
                  onPressed: () => router.go(
                    txid == null || txid.isEmpty
                        ? AppRoutes.history
                        : '${AppRoutes.history}?tx=$txid',
                  ),
                ),
        ),
      );
  }

  static const double _desktopWidth = 440;

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The notice's line: the Payjoin mark (in the accent, as Activity flags a
/// payjoin) or, for a payment received the normal way, a success dot; what
/// happened; the figure the wallet gained, its unit quiet. The figure hides
/// under the privacy mask like every holding.
class PayjoinArrivalNotice extends StatelessWidget {
  const PayjoinArrivalNotice({super.key, required this.arrival});

  final PayjoinArrival arrival;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final (useSats, hidden) = context.select<AppState, (bool, bool)>(
      (st) => (st.useSats, st.balancesHidden),
    );
    final sats = arrival.sats;
    final figure = sats == null
        ? null
        : PriceService.formatUnit(sats, sat: useSats).split(' ');
    final faint = AppTypography.body.copyWith(color: s.inkFaint);
    final phone = AppLayout.isPhone(context);
    return Row(
      children: [
        if (arrival.joined)
          PayjoinMark(size: AppSpacing.icon, color: s.accent)
        else
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: s.success,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: arrival.joined
                        ? 'Received with Payjoin'
                        : 'Received as a normal payment',
                    style: AppTypography.body.copyWith(color: s.ink),
                  ),
                  if (figure != null) ...[
                    // A phone's notice is narrow: the figure on a line
                    // of its own rather than its unit alone.
                    TextSpan(text: phone ? '\n' : ' · ', style: faint),
                    if (hidden)
                      TextSpan(
                        text: kMaskedAmount,
                        style: AppTypography.numeric.copyWith(color: s.ink),
                      )
                    else ...[
                      TextSpan(
                        text: '+${figure.first}',
                        style: AppTypography.numeric.copyWith(color: s.ink),
                      ),
                      TextSpan(
                        text: ' ${figure.skip(1).join(' ')}',
                        style: faint,
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
