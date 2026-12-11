import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../app/app_state.dart';
import '../../app/shell.dart' show syncActiveWallet;
import '../../bridge/wallet_bridge.dart';
import '../send/models/payjoin.dart';

/// The active wallet's payjoin receive sessions, driven by the app while it
/// runs — not by the Receive screen, so the wallet answers a payer while the
/// user is elsewhere.
///
/// One loop per open session, its steps one after another:
/// - `waiting`: poll the directory (each step is one long poll in the
///   engine), with a pause between polls and a growing one after errors;
/// - `request_ready`: send the answer (`payjoin_receive_finish`) by itself
///   when the session is [isAuthorised] — the password was given when the
///   link was made, in this run of the app, for this wallet. A session found
///   any other way (after a restart, or after the wallet was closed or
///   locked) waits for [answer], which the screen calls only after asking
///   the password again;
/// - `proposal_sent`: sync and settle from the history every [syncGap], for
///   as long as the link lives: the payer signs again in their own time, and
///   their signature is seen within seconds. The payment as they signed it
///   is received the normal way (`payjoin_receive_fallback`) only when the
///   user asks ([receiveAsNormal]): it would beat the payjoin the payer is
///   about to sign.
///
/// A session that ends `expired` or `failed` while it still holds the
/// payer's payment as signed ([payjoinReceiveCanFallBack]) receives it the
/// normal way by itself, once, whether or not it was authorised — nothing
/// is signed, the payment is the payer's — also one an earlier run left.
/// Until then it counts as under way.
///
/// A payment that comes in on a link while the app watches — the payjoin
/// seen, or the payment received the normal way — is told once, wherever
/// the user is ([arrivals]); not while the link's own window shows it.
///
/// Loops stop when their session ends, and all of them when the wallet is
/// closed or locked (the active wallet changes). Every check, coin, figure
/// and signature is the engine's; this only decides when to ask.
class PayjoinReceiver extends ChangeNotifier {
  PayjoinReceiver._();

  static final PayjoinReceiver instance = PayjoinReceiver._();

  /// Between two polls while waiting: a poll holds its call open on the
  /// directory itself, so this only keeps a quick answer from spinning.
  static const Duration pollGap = Duration(seconds: 1);

  /// Between two settles of a request waiting for the password (offline).
  static const Duration settleGap = Duration(seconds: 30);

  /// Between two syncs while the payer has the answer: their second
  /// signature is noticed within seconds.
  static const Duration syncGap = Duration(seconds: 10);

  /// After a call that answered `PAYJOIN_BUSY`.
  static const Duration busyGap = Duration(seconds: 2);

  /// The pause after the n-th error in a row: 2, 4, 8 … 60 s.
  static Duration backoff(int failures) =>
      Duration(seconds: math.min(60, 1 << math.min(failures, 6)));

  WalletBridge? _bridge;
  AppState? _app;
  String? _walletId;
  Future<void>? _loading;

  /// Bumped on every start-over: an answer from before it is dropped.
  int _epoch = 0;

  final Map<String, PayjoinReceiveSession> _sessions = {};
  final Map<String, _Loop> _loops = {};

  /// Sessions the app may answer by itself.
  final Set<String> _authorised = {};

  /// Sessions made or acted on in this run: the Receive screen keeps
  /// showing their outcome.
  final Set<String> _made = {};

  /// Sessions the user asked to receive as a normal payment, until done.
  final Set<String> _plainWanted = {};

  /// Links being cancelled: no longer shown, not yet forgotten.
  final Set<String> _cancelling = {};

  /// Ended sessions holding the payment whose fallback was tried.
  final Set<String> _heldTried = {};

  /// …and failed: the engine's words are shown, nothing is tried again.
  final Set<String> _heldFailed = {};

  /// Why the last call of a session's loop failed, until one succeeds.
  final Map<String, String> _errors = {};

  /// One call at a time per session, whoever makes it.
  final Set<String> _busy = {};

  /// Links being made (or remade) right now: the directory is asked for its
  /// keys, which takes a moment the QR shows.
  int _making = 0;

  /// Sessions whose arrival was told (or seen in their window).
  final Set<String> _announced = {};

  /// Sessions whose window is open, and how many times.
  final Map<String, int> _inView = {};

  final StreamController<PayjoinArrival> _arrivals =
      StreamController<PayjoinArrival>.broadcast();

  /// A payment came in on a link of the active wallet, as the app watched:
  /// once per session, never for one found already paid, never while its
  /// window is open (the window shows it).
  Stream<PayjoinArrival> get arrivals => _arrivals.stream;

  // ── Reading ─────────────────────────────────────────────────────────────────

  /// The wallet's sessions, newest first; empty for another wallet.
  List<PayjoinReceiveSession> sessionsOf(String walletId) {
    if (walletId != _walletId) return const [];
    final all = _sessions.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return all;
  }

  /// The sessions still under way.
  List<PayjoinReceiveSession> openOf(String walletId) => [
    for (final s in sessionsOf(walletId))
      if (s.state.isOpen) s,
  ];

  /// The sessions still under way, and the ended ones whose payment is
  /// still being received the normal way: Activity's rows, the dot.
  List<PayjoinReceiveSession> underWayOf(String walletId) => [
    for (final s in sessionsOf(walletId))
      if (_underWay(s)) s,
  ];

  bool _underWay(PayjoinReceiveSession s) =>
      s.state.isOpen ||
      (payjoinReceiveCanFallBack(s) && !_heldFailed.contains(s.id));

  /// What the Receive screen shows: the newest session still under way, else
  /// the newest made or acted on in this run that ended unpaid (its outcome,
  /// as facts). A payment received, with payjoin or not, is not repeated
  /// here: Activity has it, flagged. A link being cancelled is not shown.
  PayjoinReceiveSession? shownOf(String walletId) {
    final all = [
      for (final s in sessionsOf(walletId))
        if (!_cancelling.contains(s.id)) s,
    ];
    for (final s in all) {
      if (s.state.isOpen) return s;
    }
    for (final s in all) {
      if (_made.contains(s.id) && !s.state.isPaid) return s;
    }
    return null;
  }

  bool isAuthorised(String id) => _authorised.contains(id);

  /// A link of [walletId] is being made: Receive's QR and row say so.
  bool makingIn(String walletId) => walletId == _walletId && _making > 0;

  Future<T> _whileMaking<T>(Future<T> Function() make) async {
    _making++;
    notifyListeners();
    try {
      return await make();
    } finally {
      _making--;
      notifyListeners();
    }
  }

  /// The user asked to receive it as a normal payment; it is under way.
  bool receivingAsNormal(String id) => _plainWanted.contains(id);

  /// A link of [walletId] is being cancelled.
  bool cancellingIn(String walletId) =>
      walletId == _walletId && _cancelling.isNotEmpty;

  String? errorOf(String id) => _errors[id];

  /// The link's window shows session [id]: its arrival needs no notice.
  /// Pair with [hidden].
  void showing(String id) =>
      _inView.update(id, (n) => n + 1, ifAbsent: () => 1);

  /// The window of session [id] closed.
  void hidden(String id) {
    final n = (_inView[id] ?? 0) - 1;
    if (n > 0) {
      _inView[id] = n;
    } else {
      _inView.remove(id);
    }
  }

  /// A window shows session [id] right now.
  bool inView(String id) => _inView.containsKey(id);

  // ── Binding ─────────────────────────────────────────────────────────────────

  /// Read [walletId]'s sessions (offline) and drive the open ones. Called
  /// by the shell when a wallet opens and by the screens that show them;
  /// the first call for a wallet loads, the rest wait for that load.
  /// Sessions found here are not authorised.
  Future<void> open(WalletBridge bridge, AppState app, String walletId) {
    if (_app != app || _bridge != bridge || _walletId != walletId) {
      // Another wallet (or engine): start over. Quietly — this runs from
      // the screens' initState; the load says when there is news.
      _close(notify: false);
      if (_app != app) {
        _detachApp();
        _app = app;
        app.addListener(_onApp);
      }
      _walletId = walletId;
      _bridge = bridge;
    }
    return _loading ??= _load(walletId);
  }

  Future<void> _load(String walletId) async {
    final epoch = _epoch;
    final List<PayjoinReceiveSession> listed;
    try {
      listed = await _bridge!.payjoinReceiveList(walletId);
    } catch (_) {
      // An engine without payjoin receive: nothing to drive.
      if (epoch == _epoch) _loading = null;
      return;
    }
    if (epoch != _epoch) return;
    for (final s in listed) {
      _sessions.putIfAbsent(s.id, () => s);
    }
    _publish();
    for (final s in listed) {
      if (s.state.isOpen) _drive(s.id);
      // An earlier run's leftover: settled now, not left invisible.
      _settleHeld(s);
    }
  }

  void _onApp() {
    final app = _app;
    if (app == null || _walletId == null) return;
    // Closed, locked, or another wallet: its sessions stop here, and so
    // does every authorisation.
    if (app.activeWalletId != _walletId) _close();
  }

  void _detachApp() {
    try {
      _app?.removeListener(_onApp);
    } catch (_) {
      // Already disposed (a test tore its tree down).
    }
    _app = null;
  }

  void _close({bool notify = true}) {
    _epoch++;
    for (final loop in _loops.values) {
      loop.stop();
    }
    _loops.clear();
    _sessions.clear();
    _authorised.clear();
    _made.clear();
    _plainWanted.clear();
    _cancelling.clear();
    _heldTried.clear();
    _heldFailed.clear();
    _errors.clear();
    _announced.clear();
    _walletId = null;
    _loading = null;
    if (notify) notifyListeners();
  }

  /// Forget everything (tests).
  @visibleForTesting
  static void debugReset() {
    instance
      .._making = 0
      .._inView.clear()
      // A test that failed mid-call never returns from it.
      .._busy.clear()
      .._close(notify: false)
      .._detachApp()
      .._bridge = null;
  }

  // ── Acting ──────────────────────────────────────────────────────────────────

  /// Open a link (`payjoin_receive_start`) the app will answer by itself.
  /// The caller has asked the password just before. Errors are the
  /// engine's, thrown as they come.
  Future<PayjoinReceiveSession> start({
    required WalletBridge bridge,
    required AppState app,
    required String walletId,
    int? amountSats,
    String? label,
  }) async {
    // [_start] opens the wallet first, synchronously setting it as this
    // receiver's, so [makingIn] answers for it from the first frame.
    return _whileMaking(
      () => _start(bridge, app, walletId, amountSats: amountSats, label: label),
    );
  }

  Future<PayjoinReceiveSession> _start(
    WalletBridge bridge,
    AppState app,
    String walletId, {
    int? amountSats,
    String? label,
  }) async {
    await open(bridge, app, walletId);
    final epoch = _epoch;
    final s = await bridge.payjoinReceiveStart(
      walletId: walletId,
      amountSats: amountSats,
      label: label == null || label.isEmpty ? null : label,
    );
    if (epoch != _epoch) return s;
    _authorised.add(s.id);
    _made.add(s.id);
    _put(epoch, s, add: true);
    _drive(s.id);
    return s;
  }

  /// Close a link nobody paid yet (`payjoin_receive_forget`). Its loop
  /// stops first; a poll already under way holds the session (the engine
  /// answers `PAYJOIN_BUSY`) until it returns, so the forget is tried again
  /// until then. Should a payment have come in that poll, the forget is
  /// refused (`PAYJOIN_STATE`) and the session goes on: it is answered.
  Future<void> cancel(String id) async {
    final walletId = _walletId;
    final bridge = _bridge;
    if (walletId == null || bridge == null) return;
    final epoch = _epoch;
    _cancelling.add(id);
    _loops.remove(id)?.stop();
    notifyListeners();
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          await bridge.payjoinReceiveForget(walletId, id);
          break;
        } catch (e) {
          if (epoch != _epoch ||
              !PayjoinErrors.hasTag(e, PayjoinErrors.busy) ||
              attempt >= cancelAttempts) {
            rethrow;
          }
          await Future<void>.delayed(busyGap);
        }
      }
    } catch (e) {
      if (epoch == _epoch) {
        _cancelling.remove(id);
        if (PayjoinErrors.hasTag(e, PayjoinErrors.state)) await _reread(id);
        if (_sessions[id]?.state.isOpen ?? false) _drive(id);
        notifyListeners();
      }
      rethrow;
    }
    if (epoch != _epoch) return;
    _cancelling.remove(id);
    _drop(id);
  }

  /// How many times a cancel asks while a poll holds the session: a poll
  /// lasts 45 s at most, [busyGap] apart.
  static const int cancelAttempts = 30;

  void _drop(String id) {
    _loops.remove(id)?.stop();
    _sessions.remove(id);
    _authorised.remove(id);
    _made.remove(id);
    _plainWanted.remove(id);
    _errors.remove(id);
    _publish();
  }

  /// Read the session again from the engine's files (offline).
  Future<void> _reread(String id) async {
    final walletId = _walletId;
    final bridge = _bridge;
    if (walletId == null || bridge == null) return;
    final epoch = _epoch;
    try {
      for (final s in await bridge.payjoinReceiveList(walletId)) {
        if (s.id == id) _put(epoch, s);
      }
    } catch (_) {
      // The next turn reads it again.
    }
  }

  /// Replace a link nobody paid yet with one for another amount or note,
  /// under the same authorisation.
  Future<PayjoinReceiveSession?> remake(
    String id, {
    int? amountSats,
    String? label,
  }) async {
    final walletId = _walletId;
    final bridge = _bridge;
    final app = _app;
    if (walletId == null || bridge == null || app == null) return null;
    if (!_authorised.contains(id)) return null;
    return _whileMaking(() async {
      await cancel(id);
      return _start(
        bridge,
        app,
        walletId,
        amountSats: amountSats,
        label: label,
      );
    });
  }

  /// The user gave the password for a request found without one: answer it
  /// now.
  void answer(String id) {
    if (!_sessions.containsKey(id)) return;
    _authorised.add(id);
    _made.add(id);
    notifyListeners();
    final loop = _loops[id];
    if (loop != null) {
      loop.wake();
    } else {
      _drive(id);
    }
  }

  /// Receive the payer's payment as they signed it, now: the session's loop
  /// does it at its next turn, after the call it may be in. Nothing is
  /// signed: the payment is the payer's.
  void receiveAsNormal(String id) {
    final s = _sessions[id];
    if (s == null || !s.state.requestLive) return;
    _plainWanted.add(id);
    _made.add(id);
    _errors.remove(id);
    notifyListeners();
    final loop = _loops[id];
    if (loop != null) {
      loop.wake();
    } else {
      _drive(id);
    }
  }

  /// [s] ended (`expired`, `failed`) holding the payer's payment: receive
  /// it the normal way, by itself, once. After the call that brought this
  /// answer has let the session go.
  void _settleHeld(PayjoinReceiveSession s) {
    if (!payjoinReceiveCanFallBack(s) || !_heldTried.add(s.id)) return;
    _made.add(s.id);
    _plainWanted.add(s.id);
    scheduleMicrotask(() => unawaited(_fallBackHeld(s.id)));
  }

  Future<void> _fallBackHeld(String id) async {
    final epoch = _epoch;
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          await _fallback(id);
          return;
        } catch (e) {
          if (epoch != _epoch) return;
          // Another call of this session (a settle after a sync) holds it
          // for a moment: that is not the broadcast failing.
          if (PayjoinErrors.hasTag(e, PayjoinErrors.busy) && attempt < 5) {
            await Future<void>.delayed(busyGap);
            continue;
          }
          // Already spent, already in the history, refused: the engine's
          // words, once. Not tried again.
          _heldFailed.add(id);
          _errors[id] = PayjoinErrors.text(e);
          return;
        }
      }
    } finally {
      if (epoch == _epoch) {
        _plainWanted.remove(id);
        _publish();
      }
    }
  }

  /// After a sync of [walletId] whose Bitcoin chain went through: settle
  /// every session with a live request from the history just synced, so the
  /// screens that reload next see where each stands. Sessions in the middle
  /// of a call are left to it.
  Future<void> afterSync(String walletId) async {
    if (walletId != _walletId) return;
    for (final s in openOf(walletId)) {
      if (!s.state.requestLive) continue;
      try {
        await _step(s.id);
      } catch (_) {
        // The loop will try again.
      }
    }
  }

  // ── The loop ────────────────────────────────────────────────────────────────

  void _drive(String id) {
    if (_loops.containsKey(id)) return;
    final loop = _Loop();
    _loops[id] = loop;
    unawaited(
      _run(id, loop).whenComplete(() {
        loop.stop();
        if (_loops[id] == loop) _loops.remove(id);
      }),
    );
  }

  Future<void> _run(String id, _Loop loop) async {
    while (!loop.stopped) {
      final s = _sessions[id];
      if (s == null || !s.state.isOpen) return;
      var rest = Duration.zero;
      try {
        if (_plainWanted.contains(id) && s.state.requestLive) {
          // Once: a failure is shown and the button is there again.
          try {
            await _fallback(id);
          } finally {
            _plainWanted.remove(id);
          }
          continue;
        }
        switch (s.state) {
          case PayjoinReceiveState.waiting:
            final after = await _step(id);
            if (after?.state == PayjoinReceiveState.waiting) {
              // A poll that did not get through: the next tries another
              // relay, after a pause.
              if (after?.lastError case final error?) throw _Transient(error);
              rest = pollGap;
            }
          // A payment arrived: no pause before answering it.
          case PayjoinReceiveState.requestReady:
            if (_authorised.contains(id)) {
              final after = await _finish(id);
              if (after != null &&
                  after.state == PayjoinReceiveState.requestReady &&
                  after.lastError != null) {
                // Did not get through: the same call again, later.
                throw _Transient(after.lastError!);
              }
            } else {
              // Waits for the password; meanwhile only settles.
              await _step(id);
              rest = settleGap;
            }
          case PayjoinReceiveState.proposalSent:
            // The payer signs again in their own time: only settle.
            await _syncAndSettle(id);
            if (_sessions[id]?.state == PayjoinReceiveState.proposalSent) {
              rest = syncGap;
            }
          default:
            return;
        }
        loop.failures = 0;
        if (_errors.remove(id) != null) notifyListeners();
      } catch (e) {
        if (PayjoinErrors.hasTag(e, PayjoinErrors.notFound)) {
          // Forgotten elsewhere: nothing left to drive.
          _drop(id);
          return;
        }
        if (PayjoinErrors.hasTag(e, PayjoinErrors.busy)) {
          rest = busyGap;
        } else {
          // The state moved under the call (a finish whose checks failed
          // leaves the session `failed`): read where it stands.
          if (PayjoinErrors.hasTag(e, PayjoinErrors.state)) await _reread(id);
          loop.failures++;
          rest = backoff(loop.failures);
          _errors[id] = e is _Transient ? e.message : PayjoinErrors.text(e);
          notifyListeners();
        }
      }
      if (!loop.stopped && rest > Duration.zero) await loop.nap(rest);
    }
  }

  Future<PayjoinReceiveSession?> _call(
    String id,
    Future<PayjoinReceiveSession> Function(WalletBridge, String) call,
  ) async {
    final walletId = _walletId;
    final bridge = _bridge;
    if (walletId == null || bridge == null) return null;
    if (!_busy.add(id)) throw _busyHere;
    final epoch = _epoch;
    try {
      final s = await call(bridge, walletId);
      _put(epoch, s);
      return s;
    } finally {
      _busy.remove(id);
    }
  }

  Future<PayjoinReceiveSession?> _step(String id) =>
      _call(id, (b, w) => b.payjoinReceiveStep(w, id));

  Future<PayjoinReceiveSession?> _finish(String id) =>
      _call(id, (b, w) => b.payjoinReceiveFinish(w, id));

  /// Broadcast the payer's payment as they signed it, then read the
  /// session back and refresh the history so it shows.
  Future<void> _fallback(String id) async {
    final walletId = _walletId;
    final bridge = _bridge;
    if (walletId == null || bridge == null) return;
    if (!_busy.add(id)) throw _busyHere;
    final epoch = _epoch;
    try {
      await bridge.payjoinReceiveFallback(walletId, id);
      if (epoch != _epoch) return;
      final listed = await bridge.payjoinReceiveList(walletId);
      for (final s in listed) {
        if (s.id == id) _put(epoch, s);
      }
    } finally {
      _busy.remove(id);
    }
    await _syncAndSettle(null);
  }

  /// Refresh the history; the sync's own hook ([afterSync]) settles every
  /// live request from it before the screens reload, so a payment is never
  /// shown twice. While another sync runs, only a settle of [id] (that
  /// sync's hook settles too).
  Future<void> _syncAndSettle(String? id) async {
    final app = _app;
    final bridge = _bridge;
    if (app == null || bridge == null || app.activeWalletId != _walletId) {
      return;
    }
    if (app.syncState == SyncState.syncing) {
      if (id != null) await _step(id);
      return;
    }
    await syncActiveWallet(app, bridge);
  }

  /// Keep the engine's latest word on [s]. Only a start (or a load) adds a
  /// session: an answer to a call made before the link was cancelled does
  /// not bring it back.
  void _put(int epoch, PayjoinReceiveSession s, {bool add = false}) {
    if (epoch != _epoch || (!add && !_sessions.containsKey(s.id))) return;
    final before = _sessions[s.id];
    _sessions[s.id] = s;
    _announce(before, s);
    _settleHeld(s);
    _publish();
    // An ended session's loop leaves at its next turn; do not let it sleep.
    if (!s.state.isOpen) _loops[s.id]?.wake();
  }

  /// [s] got paid as the app watched (it was not before): told once.
  void _announce(PayjoinReceiveSession? before, PayjoinReceiveSession s) {
    final walletId = _walletId;
    if (walletId == null ||
        before == null ||
        before.state.isPaid ||
        !s.state.isPaid ||
        !_announced.add(s.id) ||
        inView(s.id)) {
      return;
    }
    _arrivals.add(PayjoinArrival(walletId: walletId, session: s));
  }

  void _publish() {
    final walletId = _walletId;
    if (walletId != null) {
      _app?.setPayjoinReceivesUnderWay(walletId, [
        for (final s in _sessions.values)
          if (_underWay(s)) s.id,
      ]);
    }
    notifyListeners();
  }
}

/// A payment that came in on a payjoin link ([PayjoinReceiver.arrivals]).
class PayjoinArrival {
  const PayjoinArrival({required this.walletId, required this.session});

  final String walletId;
  final PayjoinReceiveSession session;

  /// With payjoin (`completed`); false: as a normal payment.
  bool get joined => session.state == PayjoinReceiveState.completed;

  /// What the wallet gained, as the engine said: the payment less the fee
  /// share for a payjoin (the coin added comes back whole).
  int? get sats => joined
      ? (session.proposal?.receiveSats ?? session.receivedSats)
      : session.receivedSats;

  /// The transaction that went out, for Activity.
  String? get txid => session.txid;
}

/// Another call of the same session is under way here: wait for it.
final Exception _busyHere = Exception(
  '${PayjoinErrors.busy}: a call of this session runs',
);

class _Transient implements Exception {
  const _Transient(this.message);
  final String message;
}

/// One session's loop: whether it should stop, its wake-up and its errors
/// in a row.
class _Loop {
  bool stopped = false;
  int failures = 0;
  Completer<void>? _nap;
  Timer? _napTimer;

  Future<void> nap(Duration d) {
    final c = Completer<void>();
    _nap = c;
    _napTimer = Timer(d, wake);
    return c.future;
  }

  void wake() {
    _napTimer?.cancel();
    _napTimer = null;
    final c = _nap;
    _nap = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  void stop() {
    stopped = true;
    wake();
  }
}
