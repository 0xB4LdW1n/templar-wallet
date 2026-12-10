// Payjoin (BIP 77), both ends: what the engine says about a payment link
// that carries a payjoin endpoint, about a send session, and about a receive
// session (`payjoin_receive_*`).
//
// Every protocol step, check, figure and piece of state here comes from the
// engine (`parse_bitcoin_uri`, `payjoin_*`, docs/API.md in templarlib). This
// file decodes those answers and puts the app's words on them; it decides
// nothing about a transaction (CLAUDE.md, rule 2). Everything specific to
// payjoin on the Dart side is kept here and behind the bridge, so a change
// of the engine's contract lands in one place.

/// How long the app waits for the receiver's proposal once the payment was
/// handed over, before it sends the payment as it was signed. The owner's
/// decision of 2026-12-10; it covers the wait for the proposal only, never
/// the second signature.
const Duration kPayjoinWait = Duration(seconds: 60);

/// The pause between two rounds while waiting. A round itself may hold its
/// call open on the directory for up to ~45 s (an empty v2 poll is held 30 s);
/// the app never runs two at once, and the countdown does not wait for one.
const Duration kPayjoinPollInterval = Duration(seconds: 1);

/// The engine's error tags for payjoin, matched by prefix (`TAG: text`).
abstract final class PayjoinErrors {
  /// The wallet cannot sign alone: the host signs and passes the PSBT.
  static const String needsSignedPsbt = 'PAYJOIN_NEEDS_SIGNED_PSBT';

  /// The session cannot be forgotten: the signed payment was handed to the
  /// receiver and neither transaction was broadcast.
  static const String originalExposed = 'PAYJOIN_ORIGINAL_EXPOSED';

  /// A coin an open session holds was given to another transaction.
  static const String reserved = 'PAYJOIN_RESERVED';

  /// A round of this session is still running: wait for it, it is not an
  /// error.
  static const String busy = 'PAYJOIN_BUSY';

  /// The call does not fit the session's state — for `payjoin_finish`, also
  /// when the wallet's history already has the payment as signed (the
  /// receiver broadcast it): `payjoin_fallback` records it.
  static const String state = 'PAYJOIN_STATE';

  /// No relay is configured for a v2 round.
  static const String noRelay = 'PAYJOIN_NO_RELAY';

  /// Receiving: the amount asked for cannot be used.
  static const String amount = 'PAYJOIN_AMOUNT';

  /// Receiving: the directory's keys could not be fetched; try again.
  static const String unreachable = 'PAYJOIN_UNREACHABLE';

  /// Receiving: this kind of wallet cannot answer a payjoin by itself.
  static const String unsupportedWallet = 'PAYJOIN_UNSUPPORTED_WALLET';

  /// No session with that id for this wallet.
  static const String notFound = 'PAYJOIN_NOT_FOUND';

  /// A PSBT signed elsewhere is not the transaction the engine built.
  static const String invalidPsbt = 'PAYJOIN_INVALID_PSBT';

  /// The answer to a call that does not exist in this engine build.
  static bool isUnsupported(Object error) {
    final t = error.toString();
    return t.contains('Unknown method') ||
        t.contains('unknown method') ||
        error is NoSuchMethodError;
  }

  static bool hasTag(Object error, String tag) =>
      error.toString().contains('$tag:');

  /// The engine's text without the transport's framing or the tag.
  static String text(Object error) {
    var t = error
        .toString()
        .replaceFirst('Exception: ', '')
        .replaceFirst('wallet-ffi: ', '');
    final tag = RegExp(r'^PAYJOIN_[A-Z_]+:\s*').firstMatch(t);
    if (tag != null) t = t.substring(tag.end);
    if (t.isEmpty) return t;
    return t[0].toUpperCase() + t.substring(1);
  }
}

// ── The link ──────────────────────────────────────────────────────────────────

/// The payjoin endpoint a link names (`pj=`), as the engine read it.
class PayjoinEndpoint {
  const PayjoinEndpoint({
    required this.version,
    required this.endpoint,
    this.expiresAt,
    this.outputSubstitution = false,
  });

  /// 1 (BIP 78) or 2 (BIP 77). The app speaks 2 only.
  final int version;

  /// Scheme and host of the receiver (v1) or of its directory (v2).
  final String endpoint;

  /// When a v2 receiver stops listening; null for v1.
  final DateTime? expiresAt;

  /// Whether the receiver may replace or lower its own output.
  final bool outputSubstitution;

  bool get isV2 => version == 2;

  bool expiredAt(DateTime now) {
    final at = expiresAt;
    return at != null && !now.isBefore(at);
  }

  factory PayjoinEndpoint.fromJson(Map<String, dynamic> j) => PayjoinEndpoint(
    version: (j['version'] as num?)?.toInt() ?? 0,
    endpoint: j['endpoint'] as String? ?? '',
    expiresAt: _time(j['expires_at']),
    outputSubstitution: j['output_substitution'] as bool? ?? false,
  );
}

/// A BIP21 payment link as the engine read it (`parse_bitcoin_uri`). The
/// raw link travels beside it: the engine takes it whole when the payment
/// starts, never a copy rebuilt in Dart.
class PaymentLink {
  const PaymentLink({
    required this.address,
    this.amountSats,
    this.label,
    this.message,
    this.payjoin,
  });

  final String address;
  final int? amountSats;
  final String? label;
  final String? message;

  /// Null for a plain payment link.
  final PayjoinEndpoint? payjoin;

  factory PaymentLink.fromJson(Map<String, dynamic> j) => PaymentLink(
    address: j['address'] as String? ?? '',
    amountSats: (j['amount_sats'] as num?)?.toInt(),
    label: j['label'] as String?,
    message: j['message'] as String?,
    payjoin: j['payjoin'] is Map<String, dynamic>
        ? PayjoinEndpoint.fromJson(j['payjoin'] as Map<String, dynamic>)
        : null,
  );
}

/// Whether a payment on Compose goes through payjoin, and the one quiet line
/// that says so — or says why not. [line] is null when there is nothing to
/// say (no payjoin in the link, or payjoin switched off in Settings).
class PayjoinCheck {
  const PayjoinCheck._(this.usable, this.line);

  static const PayjoinCheck none = PayjoinCheck._(false, null);

  final bool usable;
  final String? line;

  /// The rules of the owner's decisions of 2026-12-10: payjoin v2 only, on
  /// a payment to exactly one recipient — the link's own address, for the
  /// link's own amount when it names one — and never with the switch in
  /// Settings off. What the receiver may do is the engine's business; this
  /// only says whether the app asks for it.
  static PayjoinCheck of({
    required PaymentLink link,
    required bool enabled,
    required int recipients,
    required String address,
    required int? amountSats,
    required bool sendMax,
    required DateTime now,
  }) {
    final pj = link.payjoin;
    if (!enabled || pj == null || address != link.address) return none;
    if (!pj.isV2) {
      return const PayjoinCheck._(
        false,
        'Payjoin v1 link · paid as a normal payment, this wallet uses v2 only',
      );
    }
    if (pj.expiredAt(now)) {
      return const PayjoinCheck._(
        false,
        'Payjoin · the link has expired · paid as a normal payment',
      );
    }
    if (recipients != 1) {
      return const PayjoinCheck._(
        false,
        'Payjoin · only with one recipient · paid as a normal payment',
      );
    }
    if (sendMax) {
      return const PayjoinCheck._(
        false,
        'Payjoin · not with Max · paid as a normal payment',
      );
    }
    final asked = link.amountSats;
    if (asked != null && amountSats != null && amountSats != asked) {
      return const PayjoinCheck._(
        false,
        'Payjoin · the amount is not the link\'s · paid as a normal payment',
      );
    }
    final left = pj.expiresAt?.difference(now);
    return PayjoinCheck._(
      true,
      [
        'Payjoin',
        'the receiver can add a coin',
        if (left != null) payjoinTimeLeft(left),
      ].join(' · '),
    );
  }
}

/// `23 h left`, `41 min left`, `under 1 min left`.
String payjoinTimeLeft(Duration d) {
  if (d.inHours >= 1) return '${d.inHours} h left';
  if (d.inMinutes >= 1) return '${d.inMinutes} min left';
  return 'under 1 min left';
}

/// `0:41` — the wait's countdown.
String payjoinClock(Duration d) {
  final s = d.isNegative ? 0 : (d.inMilliseconds / 1000).ceil();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

// ── The session ───────────────────────────────────────────────────────────────

enum PayjoinState {
  /// The payment is signed; nothing was handed to the receiver yet.
  created,

  /// The signed payment was handed to the receiver; no proposal yet.
  waiting,

  /// The receiver's proposal passed the engine's checks.
  proposalReady,

  /// The payjoin transaction was broadcast.
  completed,

  /// The payment as it was signed was broadcast instead.
  fallback,

  /// The receiver's answer could not be used; nothing was broadcast.
  failed,

  /// The receiver's link expired before its proposal came.
  expired,

  /// The user cancelled the payment after the receiver may have got it: a
  /// transaction of this wallet's spends its coins back to it (`txid`).
  /// Should the payment as signed confirm instead, the engine makes the
  /// session `fallback` after all.
  cancelled,

  /// A state this build does not know.
  unknown;

  static PayjoinState parse(String? raw) => switch (raw) {
    'created' => created,
    'waiting' => waiting,
    'proposal_ready' => proposalReady,
    'completed' => completed,
    'fallback' => fallback,
    'failed' => failed,
    'expired' => expired,
    'cancelled' => cancelled,
    _ => unknown,
  };

  /// Nothing more will happen to the session.
  bool get isFinal =>
      this == completed || this == fallback || this == cancelled;

  /// A transaction left the wallet.
  bool get isSent => this == completed || this == fallback;

  /// The session is open and the app still has something to do with it.
  bool get isOpen =>
      this == created ||
      this == waiting ||
      this == proposalReady ||
      // Failed or expired without a broadcast: the payment as it was signed
      // still has to go out.
      this == failed ||
      this == expired;
}

/// One input or output of a proposal: the `preview_transaction` shape and
/// whether it is this wallet's.
class PayjoinIo {
  const PayjoinIo({
    this.outpoint,
    required this.address,
    required this.amountSats,
    required this.isMine,
  });

  /// "txid:vout" for inputs; null for outputs.
  final String? outpoint;
  final String address;
  final int amountSats;

  /// Input: one of this wallet's coins. Output: pays this wallet.
  final bool isMine;

  factory PayjoinIo.fromJson(Map<String, dynamic> j) => PayjoinIo(
    outpoint: j['outpoint'] as String?,
    address: j['address'] as String? ?? '',
    amountSats: (j['amount_sats'] as num?)?.toInt() ?? 0,
    isMine: j['is_mine'] as bool? ?? false,
  );
}

/// The receiver's proposal, as the engine checked it.
class PayjoinProposal {
  const PayjoinProposal({
    required this.inputs,
    required this.outputs,
    required this.receiverInputs,
    required this.feeSats,
    required this.feeDeltaSats,
    required this.amountSats,
  });

  final List<PayjoinIo> inputs;
  final List<PayjoinIo> outputs;

  /// How many coins the receiver added.
  final int receiverInputs;

  /// Fee of the payjoin transaction.
  final int feeSats;

  /// [feeSats] minus the fee of the payment as it was signed.
  final int feeDeltaSats;

  /// What leaves this wallet: its coins less what comes back to it.
  final int amountSats;

  /// The coins the receiver added.
  List<PayjoinIo> get receiverCoins => [
    for (final i in inputs)
      if (!i.isMine) i,
  ];

  factory PayjoinProposal.fromJson(Map<String, dynamic> j) => PayjoinProposal(
    inputs: _ios(j['inputs']),
    outputs: _ios(j['outputs']),
    receiverInputs: (j['receiver_inputs'] as num?)?.toInt() ?? 0,
    feeSats: (j['fee_sats'] as num?)?.toInt() ?? 0,
    feeDeltaSats: (j['fee_delta_sats'] as num?)?.toInt() ?? 0,
    amountSats: (j['amount_sats'] as num?)?.toInt() ?? 0,
  );
}

/// The payment as it was signed, before the receiver joined (`original`).
class PayjoinOriginal {
  const PayjoinOriginal({
    required this.inputs,
    required this.outputs,
    required this.feeSats,
  });

  final List<PayjoinIo> inputs;
  final List<PayjoinIo> outputs;
  final int feeSats;

  factory PayjoinOriginal.fromJson(Map<String, dynamic> j) => PayjoinOriginal(
    inputs: _ios(j['inputs']),
    outputs: _ios(j['outputs']),
    feeSats: (j['fee_sats'] as num?)?.toInt() ?? 0,
  );
}

/// A payjoin send session (`payjoin_start`, `payjoin_step`, …).
class PayjoinSession {
  const PayjoinSession({
    required this.id,
    required this.version,
    required this.state,
    required this.address,
    required this.amountSats,
    required this.feeRate,
    required this.createdAt,
    this.expiresAt,
    this.endpoint = '',
    this.originalTxid = '',
    this.originalFeeSats = 0,
    required this.original,
    this.proposalPsbt,
    this.proposal,
    this.txid,
    this.lastError,
    this.reason,
    this.reasonCode,
    this.feeAllowanceSats = 0,
    this.originalExposed = false,
    this.cancelPending = false,
  });

  final String id;
  final int version;
  final PayjoinState state;
  final String address;
  final int amountSats;
  final double feeRate;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final String endpoint;

  /// The payment as it was signed: its txid (never broadcast when the
  /// payjoin went out) and its fee.
  final String originalTxid;
  final int originalFeeSats;

  /// The payment as signed, input by input ("As you signed it").
  final PayjoinOriginal original;

  /// Base64 proposal to sign (state `proposal_ready` and later).
  final String? proposalPsbt;
  final PayjoinProposal? proposal;

  /// The broadcast transaction: the payjoin (`completed`) or the payment
  /// as it was signed (`fallback`).
  final String? txid;

  /// Why the last round did not get through; the session is unchanged.
  final String? lastError;

  /// Why the session failed or expired, in the engine's words.
  final String? reason;

  /// Why the session failed, expired or went out without payjoin, as a
  /// code ([payjoinSessionReason] has the words). Null on an engine that
  /// does not send it.
  final String? reasonCode;

  /// The most the receiver may take from this wallet's change toward the
  /// fee of the coin it adds (`fee_allowance_sats`): what Review showed for
  /// the same build. 0 without change.
  final int feeAllowanceSats;

  /// The signed payment has left this device: the receiver holds it and
  /// can broadcast it, so the session ends only by a broadcast — the
  /// payjoin, or the payment as signed. From the engine.
  final bool originalExposed;

  /// The user asked to cancel this payment (the engine keeps the
  /// cancellation it built, signed or not) and kept it instead; the session
  /// is not settled. The app never sends such a payment by itself: it
  /// waits for the user's decision. From the engine (`cancel_pending`,
  /// false when absent).
  final bool cancelPending;

  /// The signed payment went to the receiver: ending it now takes a
  /// transaction — the payment as signed, or one that cancels it.
  bool get handedOver => originalExposed || state != PayjoinState.created;

  factory PayjoinSession.fromJson(Map<String, dynamic> j) => PayjoinSession(
    id: j['id'] as String? ?? '',
    version: (j['version'] as num?)?.toInt() ?? 0,
    state: PayjoinState.parse(j['state'] as String?),
    address: j['address'] as String? ?? '',
    amountSats: (j['amount_sats'] as num?)?.toInt() ?? 0,
    feeRate: (j['fee_rate'] as num?)?.toDouble() ?? 0,
    createdAt: _time(j['created_at']) ?? DateTime.fromMillisecondsSinceEpoch(0),
    expiresAt: _time(j['expires_at']),
    endpoint: j['endpoint'] as String? ?? '',
    originalTxid: j['original_txid'] as String? ?? '',
    originalFeeSats: (j['original_fee_sats'] as num?)?.toInt() ?? 0,
    original: PayjoinOriginal.fromJson(
      j['original'] as Map<String, dynamic>? ?? const {},
    ),
    proposalPsbt: j['proposal_psbt'] as String?,
    proposal: j['proposal'] is Map<String, dynamic>
        ? PayjoinProposal.fromJson(j['proposal'] as Map<String, dynamic>)
        : null,
    txid: j['txid'] as String?,
    lastError: j['last_error'] as String?,
    reason: j['reason'] as String?,
    reasonCode: j['reason_code'] as String?,
    feeAllowanceSats: (j['fee_allowance_sats'] as num?)?.toInt() ?? 0,
    originalExposed: j['original_exposed'] as bool? ?? false,
    cancelPending: j['cancel_pending'] as bool? ?? false,
  );
}

/// The session a wallet opens on, from its sessions newest first: the
/// newest still under way — never one the user stopped and kept, which
/// waits for the user's decision in Activity.
PayjoinSession? payjoinToOpenOn(List<PayjoinSession> sessions) =>
    sessions.where((p) => p.state.isOpen && !p.cancelPending).firstOrNull;

/// The transaction that cancels a payment the receiver may already hold
/// (`payjoin_cancel_preview`): every coin of the payment as signed, back
/// to an address of this wallet, at a fee that replaces it. The engine
/// keeps this build for `payjoin_cancel`.
class PayjoinCancelPreview {
  const PayjoinCancelPreview({
    required this.feeSats,
    required this.feeRate,
    required this.minFeeRate,
    required this.vsize,
    required this.amountSats,
    required this.address,
    required this.inputs,
    required this.psbt,
    required this.signed,
  });

  final int feeSats;

  /// sat/vB.
  final double feeRate;

  /// The least it may pay to replace the payment, sat/vB.
  final double minFeeRate;
  final int vsize;

  /// What comes back to this wallet.
  final int amountSats;

  /// The address of this wallet it comes back to.
  final String address;

  /// The coins it spends (`txid:vout`): the payment's own.
  final List<String> inputs;

  /// Unsigned, for a signer outside the engine. Never logged.
  final String psbt;

  /// A signed copy is kept from an earlier attempt: `payjoin_cancel` sends
  /// it again without a new signature.
  final bool signed;

  factory PayjoinCancelPreview.fromJson(Map<String, dynamic> j) =>
      PayjoinCancelPreview(
        feeSats: (j['fee_sats'] as num?)?.toInt() ?? 0,
        feeRate: (j['fee_rate'] as num?)?.toDouble() ?? 0,
        minFeeRate: (j['min_fee_rate'] as num?)?.toDouble() ?? 0,
        vsize: (j['vsize'] as num?)?.toInt() ?? 0,
        amountSats: (j['amount_sats'] as num?)?.toInt() ?? 0,
        address: j['address'] as String? ?? '',
        inputs: [
          if (j['inputs'] is List)
            for (final i in j['inputs'] as List)
              if (i is String) i,
        ],
        psbt: j['psbt'] as String? ?? '',
        signed: j['signed'] as bool? ?? false,
      );
}

/// The OHTTP relays the engine sends a v2 payjoin through — one picked per
/// session — and where they come from (`payjoin_relays`). Read-only.
class PayjoinRelays {
  const PayjoinRelays({
    required this.relays,
    required this.source,
    this.directory,
    this.directorySource,
  });

  final List<String> relays;

  /// `env` | `profile` | `setting` | `default`.
  final String source;

  /// The directory a receive session listens on (an origin), and where it
  /// came from; null from an engine that does not say.
  final String? directory;
  final String? directorySource;

  factory PayjoinRelays.fromJson(Map<String, dynamic> j) => PayjoinRelays(
    relays: [
      if (j['relays'] is List)
        for (final r in j['relays'] as List)
          if (r is String) r,
    ],
    source: j['source'] as String? ?? 'default',
    directory: j['directory'] as String?,
    directorySource: j['directory_source'] as String?,
  );
}

// ── Why a payment went out without payjoin ────────────────────────────────────

/// What made the app send the payment as it was signed.
enum PayjoinFallbackCause {
  /// The wait ran out before a proposal came.
  timeout,

  /// The user pressed "Send without payjoin".
  chosen,

  /// The engine closed the session (failed or expired); its reason says why.
  session,

  /// The payment as signed was already on the network when the proposal
  /// was to be signed: the receiver broadcast it.
  alreadyOut;

  /// What `payjoin_fallback` is told (`cause`): only the app knows these
  /// two; the engine knows the others itself.
  String? get engineCause => switch (this) {
    chosen => 'user',
    timeout => 'timeout',
    session || alreadyOut => null,
  };
}

/// The reason line under "Sent without payjoin": always plain words, never
/// "failed" — the payment itself went out.
String payjoinFallbackReason(
  PayjoinFallbackCause cause,
  PayjoinSession session,
) {
  switch (cause) {
    case PayjoinFallbackCause.chosen:
      return _reasonUser;
    case PayjoinFallbackCause.timeout:
      return _reasonTimeout(session);
    case PayjoinFallbackCause.session:
      return payjoinSessionReason(session) ?? _reasonUnusable;
    case PayjoinFallbackCause.alreadyOut:
      return _reasonOriginalSeen;
  }
}

const String _reasonUser = 'You chose to send it without payjoin';
const String _reasonOriginalSeen =
    'The receiver sent the payment as you signed it';
const String _reasonUnusable = 'The receiver\'s answer could not be used';

String _reasonTimeout(PayjoinSession session) => session.handedOver
    ? 'The receiver did not answer within ${kPayjoinWait.inMinutes} min'
    : 'The receiver could not be reached within '
          '${kPayjoinWait.inMinutes} min';

/// The engine's code on a session the user cancelled.
const String kPayjoinCancelled = 'cancelled';

/// The one session that ends unsent after the hand-over: another
/// transaction of this wallet spent a coin of the payment as signed, so
/// neither it nor the payjoin can ever confirm.
const String kPayjoinSpentElsewhere = 'spent_elsewhere';

/// Why a session failed, expired or went out without payjoin: one sentence
/// per engine code, else the engine's own words; null when it gave neither.
String? payjoinSessionReason(PayjoinSession session) {
  switch (session.reasonCode) {
    case kPayjoinSpentElsewhere:
      return 'Not sent: its coins were spent by another transaction of '
          'this wallet';
    case 'proposal_rejected':
      return 'The receiver\'s proposal did not pass the checks';
    case 'receiver_error':
      return 'The receiver turned the payjoin down';
    case 'receiver_closed':
      return 'The receiver closed the payjoin';
    case 'expired':
      return 'The receiver\'s link expired before they answered';
    case 'original_seen':
      return _reasonOriginalSeen;
    case kPayjoinCancelled:
      return 'You cancelled it: its coins went back to your wallet';
    case 'user':
      return _reasonUser;
    case 'timeout':
      return _reasonTimeout(session);
  }
  final r = session.reason?.trim();
  if (r == null || r.isEmpty) {
    return session.state == PayjoinState.failed ? _reasonUnusable : null;
  }
  return r[0].toUpperCase() + r.substring(1);
}

/// Where an open session stands, in a few plain words (Activity's row).
String payjoinStateWords(PayjoinSession session) {
  if (session.cancelPending &&
      session.state.isOpen &&
      session.reasonCode != kPayjoinSpentElsewhere) {
    return 'Not sent yet · you stopped it, it waits for your decision';
  }
  switch (session.state) {
    case PayjoinState.created:
      return session.originalExposed
          ? 'Waiting for the receiver'
          : 'Signed · not handed to the receiver yet';
    case PayjoinState.waiting:
      return 'Waiting for the receiver';
    case PayjoinState.proposalReady:
      return 'Waiting for your second signature';
    case PayjoinState.expired:
      return 'Not sent yet · the link expired';
    case PayjoinState.failed:
      if (session.reasonCode == kPayjoinSpentElsewhere) {
        return 'Not sent · its coins were spent by another transaction';
      }
      final why = payjoinSessionReason(session) ?? _reasonUnusable;
      return 'Not sent yet · ${why[0].toLowerCase()}${why.substring(1)}';
    case PayjoinState.completed:
    case PayjoinState.fallback:
      return 'Sent';
    case PayjoinState.cancelled:
      return 'Cancelled';
    case PayjoinState.unknown:
      return 'In a state this app does not know';
  }
}

// ── Receiving ─────────────────────────────────────────────────────────────────

/// After the answer went to the payer (`proposal_sent`), how long the app
/// waits for either transaction before it broadcasts the payer's payment as
/// it was signed: a payer that never finishes cannot hold the payment.
const Duration kPayjoinReceiveFallbackAfter = Duration(minutes: 5);

enum PayjoinReceiveState {
  /// The link is out; no payment yet.
  waiting,

  /// The payer's payment arrived and passed the checks; the answer (with a
  /// coin of this wallet's) is built and waits to be sent.
  requestReady,

  /// The answer went to the payer, who signs and broadcasts it.
  proposalSent,

  /// The payjoin was broadcast.
  completed,

  /// The payer's payment went out as they signed it.
  paidOriginal,

  /// No payment came before the link expired.
  expired,

  /// The payment or the answer could not be used.
  failed,

  /// A state this build does not know.
  unknown;

  static PayjoinReceiveState parse(String? raw) => switch (raw) {
    'waiting' => waiting,
    'request_ready' => requestReady,
    'proposal_sent' => proposalSent,
    'completed' => completed,
    'paid_original' => paidOriginal,
    'expired' => expired,
    'failed' => failed,
    _ => unknown,
  };

  /// The app still has something to do with the session.
  bool get isOpen =>
      this == waiting || this == requestReady || this == proposalSent;

  /// A payer's payment is in the session: it cannot be dropped now.
  bool get requestLive => this == requestReady || this == proposalSent;

  /// Money arrived, one way or the other.
  bool get isPaid => this == completed || this == paidOriginal;
}

/// An ended session that still holds the payer's payment as they signed it,
/// which `payjoin_receive_fallback` can broadcast: the link expired or the
/// payjoin failed after the payment passed the checks, and no other
/// transaction spent its coins.
bool payjoinReceiveCanFallBack(PayjoinReceiveSession s) =>
    (s.state == PayjoinReceiveState.expired ||
        s.state == PayjoinReceiveState.failed) &&
    s.originalTxid != null &&
    s.reasonCode != 'original_rejected' &&
    s.reasonCode != 'spent_elsewhere';

/// The coin of this wallet the answer added.
class PayjoinContribution {
  const PayjoinContribution({required this.outpoint, required this.amountSats});

  final String outpoint;
  final int amountSats;

  factory PayjoinContribution.fromJson(Map<String, dynamic> j) =>
      PayjoinContribution(
        outpoint: j['outpoint'] as String? ?? '',
        amountSats: (j['amount_sats'] as num?)?.toInt() ?? 0,
      );
}

/// This wallet's answer to the payer, as the engine built it.
class PayjoinReceiveProposal {
  const PayjoinReceiveProposal({
    required this.inputs,
    required this.outputs,
    required this.feeSats,
    required this.contributed,
    required this.receiveSats,
    required this.feeContributionSats,
  });

  final List<PayjoinIo> inputs;
  final List<PayjoinIo> outputs;
  final int feeSats;

  /// Null when no coin could be added (the answer is the payment as is).
  final PayjoinContribution? contributed;

  /// What this wallet receives.
  final int receiveSats;

  /// The share of the fee taken from the payment for the added coin.
  final int feeContributionSats;

  factory PayjoinReceiveProposal.fromJson(Map<String, dynamic> j) =>
      PayjoinReceiveProposal(
        inputs: _ios(j['inputs']),
        outputs: _ios(j['outputs']),
        feeSats: (j['fee_sats'] as num?)?.toInt() ?? 0,
        contributed: j['contributed'] is Map<String, dynamic>
            ? PayjoinContribution.fromJson(
                j['contributed'] as Map<String, dynamic>,
              )
            : null,
        receiveSats: (j['receive_sats'] as num?)?.toInt() ?? 0,
        feeContributionSats: (j['fee_contribution_sats'] as num?)?.toInt() ?? 0,
      );
}

/// A payjoin receive session (`payjoin_receive_start`, `…_step`, …).
///
/// [uri] carries the directory's mailbox for this session: it is handed to
/// the payer (QR, Copy, Share) and never written to a log — [toString]
/// leaves it out.
class PayjoinReceiveSession {
  const PayjoinReceiveSession({
    required this.id,
    required this.state,
    required this.address,
    required this.uri,
    required this.createdAt,
    this.amountSats,
    this.label,
    this.expiresAt,
    this.endpoint = '',
    this.canContribute = true,
    this.originalTxid,
    this.receivedSats,
    this.original,
    this.proposal,
    this.txid,
    this.lastError,
    this.reason,
    this.reasonCode,
  });

  final String id;
  final PayjoinReceiveState state;

  /// This wallet's address the payment goes to.
  final String address;
  final int? amountSats;
  final String? label;
  final String uri;
  final DateTime createdAt;
  final DateTime? expiresAt;

  /// Scheme and host of the directory.
  final String endpoint;

  /// A coin of this wallet can be added now; false: the payment will arrive
  /// as a plain one.
  final bool canContribute;
  final String? originalTxid;
  final int? receivedSats;
  final PayjoinOriginal? original;
  final PayjoinReceiveProposal? proposal;

  /// What was broadcast: the payjoin when `completed`, the payer's payment
  /// when `paid_original`.
  final String? txid;

  /// Why the last call did not get through; the session is otherwise as it
  /// was and the call can be repeated.
  final String? lastError;
  final String? reason;
  final String? reasonCode;

  factory PayjoinReceiveSession.fromJson(
    Map<String, dynamic> j,
  ) => PayjoinReceiveSession(
    id: j['id'] as String? ?? '',
    state: PayjoinReceiveState.parse(j['state'] as String?),
    address: j['address'] as String? ?? '',
    amountSats: (j['amount_sats'] as num?)?.toInt(),
    label: j['label'] as String?,
    uri: j['uri'] as String? ?? '',
    createdAt: _time(j['created_at']) ?? DateTime.fromMillisecondsSinceEpoch(0),
    expiresAt: _time(j['expires_at']),
    endpoint: j['endpoint'] as String? ?? '',
    canContribute: j['can_contribute'] as bool? ?? true,
    originalTxid: j['original_txid'] as String?,
    receivedSats: (j['received_sats'] as num?)?.toInt(),
    original: j['original'] is Map<String, dynamic>
        ? PayjoinOriginal.fromJson(j['original'] as Map<String, dynamic>)
        : null,
    proposal: j['proposal'] is Map<String, dynamic>
        ? PayjoinReceiveProposal.fromJson(j['proposal'] as Map<String, dynamic>)
        : null,
    txid: j['txid'] as String?,
    lastError: j['last_error'] as String?,
    reason: j['reason'] as String?,
    reasonCode: j['reason_code'] as String?,
  );

  @override
  String toString() => 'PayjoinReceiveSession($id, ${state.name})';
}

/// Why a receive session ended as it did: one sentence per engine code,
/// else the engine's own words; null when it gave neither.
String? payjoinReceiveReason(PayjoinReceiveSession session) {
  switch (session.reasonCode) {
    case 'expired':
      return session.originalTxid == null
          ? 'No payment came before the link expired'
          : 'The link expired before the answer went out';
    case 'original_rejected':
      return 'The payer\'s payment did not pass the checks';
    case 'proposal_failed':
      return 'The answer to the payer could not be built or sent';
    case 'directory_error':
      return 'The payjoin directory could not be reached';
    case 'original_seen':
      return 'The payer sent the payment as they signed it';
    case 'user':
      return 'You chose to receive it as a normal payment';
    case 'spent_elsewhere':
      return 'Another transaction spent a coin of this payment';
  }
  final r = session.reason?.trim();
  if (r == null || r.isEmpty) return null;
  return r[0].toUpperCase() + r.substring(1);
}

/// Where a receive session stands, in plain words — the same on the Receive
/// screen and in Activity. [authorised]: the app may answer by itself (the
/// password was given when the link was made, in this run of the app).
String payjoinReceiveStateWords(
  PayjoinReceiveSession session, {
  required bool authorised,
}) {
  switch (session.state) {
    case PayjoinReceiveState.waiting:
      return 'Waiting for the payer';
    case PayjoinReceiveState.requestReady:
      return authorised
          ? 'A payment arrived · answering'
          : 'A payment arrived · confirm to answer';
    case PayjoinReceiveState.proposalSent:
      return 'Answered · waiting for the payer to send it';
    case PayjoinReceiveState.completed:
      return 'Received with payjoin';
    case PayjoinReceiveState.paidOriginal:
      return 'Received as a normal payment';
    case PayjoinReceiveState.expired:
      return 'Nothing received · the link expired';
    case PayjoinReceiveState.failed:
      final why = payjoinReceiveReason(session);
      return why == null
          ? 'Nothing received by payjoin'
          : 'Nothing received by payjoin · '
                '${why[0].toLowerCase()}${why.substring(1)}';
    case PayjoinReceiveState.unknown:
      return 'In a state this app does not know';
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

DateTime? _time(Object? unixSeconds) => unixSeconds is num
    ? DateTime.fromMillisecondsSinceEpoch((unixSeconds * 1000).round())
    : null;

List<PayjoinIo> _ios(Object? raw) => [
  if (raw is List)
    for (final e in raw)
      if (e is Map<String, dynamic>) PayjoinIo.fromJson(e),
];
