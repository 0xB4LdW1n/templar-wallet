import '../../app/app_state.dart';
import '../../bridge/wallet_bridge.dart';
import 'models/payjoin.dart';

/// Payjoin sessions after a sync, outside their dialog.
///
/// The engine settles a session from the wallet's synced history inside
/// `payjoin_step`: the receiver may have broadcast the payment as signed
/// (the session becomes a fallback), or another transaction spent its coins.
/// Nothing else asks while the user is away from the dialog, so a session
/// would keep saying "Waiting for your second signature" — and the dot by
/// Send stay lit — after its money already moved. [afterSync] asks once.
abstract final class PayjoinSettle {
  /// The sessions a payjoin dialog drives right now: left to it.
  static final Set<String> _driven = {};

  /// The sessions this hook is stepping: never two steps at once.
  static final Set<String> _stepping = {};

  /// A payjoin dialog drives [id] from now until [release].
  static void drive(String id) => _driven.add(id);

  static void release(String id) => _driven.remove(id);

  /// After a sync of [walletId] whose Bitcoin chain went through: one
  /// `payjoin_step` for each open session in a state where a step makes no
  /// network request (`proposal_ready`, `failed`, `expired`) and no dialog
  /// drives it, then the open set from the answers. `created` and `waiting`
  /// are never stepped from here: that would start a round with the
  /// receiver outside the dialog and its countdown. Best effort throughout:
  /// an engine without payjoin, or a step that fails (`PAYJOIN_BUSY`
  /// included), leaves the session as it was listed.
  static Future<void> afterSync(
    WalletBridge bridge,
    AppState app,
    String walletId,
  ) async {
    final List<PayjoinSession> sessions;
    try {
      sessions = await bridge.payjoinList(walletId);
    } catch (_) {
      return;
    }
    final open = <String>[];
    for (final listed in sessions) {
      var session = listed;
      if (_settlesHere(listed) &&
          !_driven.contains(listed.id) &&
          _stepping.add(listed.id)) {
        try {
          session = await bridge.payjoinStep(walletId, listed.id);
        } catch (_) {
          // As it was listed.
        } finally {
          _stepping.remove(listed.id);
        }
      }
      if (session.state.isOpen) open.add(session.id);
    }
    app.setPayjoinsUnderWay(walletId, open);
  }

  static bool _settlesHere(PayjoinSession s) => switch (s.state) {
    PayjoinState.proposalReady ||
    PayjoinState.failed ||
    PayjoinState.expired => true,
    _ => false,
  };
}
