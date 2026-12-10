// Payjoin send (BIP 77): what the engine says about a payment link that
// carries a payjoin endpoint, and about a payjoin session.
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
    _ => unknown,
  };

  /// Nothing more will happen to the session.
  bool get isFinal => this == completed || this == fallback;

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

  /// The signed payment went to the receiver: a cancel is no longer
  /// possible, only sending it without payjoin.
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
  );
}

/// The OHTTP relays the engine sends a v2 payjoin through — one picked per
/// session — and where they come from (`payjoin_relays`). Read-only.
class PayjoinRelays {
  const PayjoinRelays({required this.relays, required this.source});

  final List<String> relays;

  /// `env` | `profile` | `setting` | `default`.
  final String source;

  factory PayjoinRelays.fromJson(Map<String, dynamic> j) => PayjoinRelays(
    relays: [
      if (j['relays'] is List)
        for (final r in j['relays'] as List)
          if (r is String) r,
    ],
    source: j['source'] as String? ?? 'default',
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
    case PayjoinState.unknown:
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
