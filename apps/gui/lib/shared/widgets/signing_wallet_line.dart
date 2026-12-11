// Which wallet a confirmation is for (design.md, "The accent › This is
// yours"; "Controls › Dialog / sheet"): the circle in the wallet's own
// colour round the glyph of its kind — the mark its row wears on the entry
// screen — then its name, and under it how its keys are held and its key
// fingerprint. One line, at the head of the password gates.
//
// The wallet named is the one that signs: the active wallet of [AppState]
// unless a caller names another. Nothing on the line is made up: the facts
// and the fingerprint are the registry's (`list_wallets`), exactly what the
// entry screen prints for that wallet; a wallet the registry gives no
// fingerprint for shows none.

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../bridge/bridge_provider.dart';
import '../../features/wallet_picker/models/wallet_summary.dart';
import '../../features/wallet_picker/wallet_flags.dart';
import '../../services/wallet_customization_store.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import 'wallet_ring.dart';

/// The wallets the registry last listed, by id, so a gate can name its
/// wallet from the first frame. The entry screen fills it when it reads the
/// list; a gate that finds its wallet missing (one created or restored in
/// this session) asks the registry once and keeps the answer.
///
/// A wallet's kind and fingerprint never change under the same id, so the
/// answer does not go stale; its name and colour are read fresh each time
/// ([WalletCustomizationStore], [AppState]).
abstract final class KnownWallets {
  static final Map<String, WalletSummary> _byId = {};

  static void remember(Iterable<WalletSummary> wallets) {
    for (final w in wallets) {
      _byId[w.id] = w;
    }
  }

  static WalletSummary? of(String id) => _byId[id];

  /// [of], or the registry's answer when it is not known yet. Null when the
  /// registry does not list it or cannot answer now.
  static Future<WalletSummary?> lookUp(String id) async {
    final known = _byId[id];
    if (known != null) return known;
    try {
      remember(await walletBridge.listWallets());
    } catch (_) {
      return null;
    }
    return _byId[id];
  }

  @visibleForTesting
  static void debugClear() => _byId.clear();
}

/// The line that says which wallet a password gate confirms for.
class SigningWalletLine extends StatefulWidget {
  const SigningWalletLine({super.key, required this.walletId});

  /// The wallet that signs. Resolve it with [walletIdIn].
  final String walletId;

  /// The wallet a gate at [context] confirms for: [explicit] when the caller
  /// names one, else the active wallet. Null when no wallet is open (a gate
  /// rendered alone): then there is no line to draw.
  static String? walletIdIn(BuildContext context, [String? explicit]) =>
      explicit ?? maybeAppState(context)?.activeWalletId;

  @override
  State<SigningWalletLine> createState() => _SigningWalletLineState();
}

class _SigningWalletLineState extends State<SigningWalletLine> {
  WalletSummary? _summary;
  WalletCustomization? _custom;

  @override
  void initState() {
    super.initState();
    _summary = KnownWallets.of(widget.walletId);
    if (_summary == null) _lookUp();
    _loadCustom();
  }

  Future<void> _lookUp() async {
    final w = await KnownWallets.lookUp(widget.walletId);
    if (mounted && w != null) setState(() => _summary = w);
  }

  /// The name and colour the user gave the wallet. The active wallet's are
  /// already on [AppState] and the theme, so for it this changes nothing on
  /// screen; it matters for a wallet that was switched to without them.
  Future<void> _loadCustom() async {
    WalletCustomization custom;
    try {
      custom = await WalletCustomizationStore.instance.load(widget.walletId);
    } catch (_) {
      return;
    }
    if (mounted) setState(() => _custom = custom);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    final app = maybeAppState(context);
    final active = app != null && app.activeWalletId == widget.walletId;
    final summary = _summary;
    final custom = _custom;

    final name =
        custom?.nameOverride ??
        (active ? app.activeWalletName : null) ??
        summary?.name ??
        '';
    // The wallet's own colour: the one picked in Settings, the brand
    // crimson when none was. Until the record is read, the accent — which
    // is that colour already when this is the wallet open.
    final colour = custom == null
        ? s.accent
        : custom.accentColor != null
        ? Color(custom.accentColor!)
        : AppColors.accentDefault;
    // The glyph the sidebar draws for the open wallet, from its type; the
    // registry's for any other.
    final type = active ? app.activeWalletType : null;
    final icon = type != null
        ? WalletFlags.kindIconForLabel(type)
        : summary != null
        ? WalletFlags.kindIcon(summary)
        : WalletFlags.kindIconForLabel(null);

    final kind = summary == null ? null : WalletFlags.kindLabel(summary);
    final fp = summary?.masterFingerprint;
    final hasFp = fp != null && fp.isNotEmpty;

    final nameStyle = AppTypography.bodyOf(
      context,
    ).copyWith(color: s.ink, fontWeight: FontWeight.w500);
    final factStyle = AppTypography.caption.copyWith(color: s.inkSecondary);

    final facts = Text.rich(
      TextSpan(
        style: factStyle,
        children: [
          if (kind != null) TextSpan(text: kind),
          if (hasFp) ...[
            const TextSpan(text: ' · '),
            // A value to compare character by character, not prose.
            TextSpan(
              text: fp,
              style: AppTypography.mono.copyWith(color: s.inkSecondary),
            ),
          ],
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: [
        'Confirming with $name',
        ?kind,
        if (hasFp) 'key fingerprint $fp',
      ].join(', '),
      child: Row(
        children: [
          // The mark is simply there, entering with the dialog: the ring's
          // own first draw (a stroke going round) belongs to the entry
          // screen, where a stroke round a ring means a wallet opening.
          MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: WalletRing.mark(
              color: colour,
              size: phone ? _phoneMark : _mark,
              child: Icon(
                icon,
                size: AppSpacing.navIcon,
                color: s.inkSecondary,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: nameStyle,
                ),
                // The facts' line is held open while the registry answers
                // (a wallet this session has not listed yet), so nothing
                // under it moves when they land: they fade in, in place.
                SizedBox(
                  height: _factsHeight,
                  child: AnimatedOpacity(
                    opacity: summary == null ? 0 : 1,
                    duration: AppMotion.of(context, AppMotion.quick),
                    curve: AppMotion.settle,
                    child: facts,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The circle, as the entry screen's register draws it: 40 on a desktop,
  /// 44 on a phone.
  static const double _mark = 40;
  static const double _phoneMark = 44;

  /// One line of `caption`.
  static const double _factsHeight = 20;
}
