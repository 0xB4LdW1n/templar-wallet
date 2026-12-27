import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../app/app_state.dart';
import '../../app/routes.dart';
import '../../shared/widgets/app_logo.dart';
import '../../shared/widgets/buttons.dart';
import '../settings/startup_controls.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_scheme.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../wallet_picker/entry_controls.dart';
import '../wallet_picker/tor_check.dart';

const String _headline = 'Welcome to Templar';
const String _line =
    'Your Bitcoin and Liquid wallet. Start with one key or share control with people you trust.';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    // The entry screens always show the brand accent. Defer past the current
    // build so notifyListeners doesn't fire mid-build.
    final app = context.read<AppState>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) app.setAccent(null);
    });

    // The first time, the screen enters once (a fade, nothing moves); after
    // that it is simply there.
    _c = AnimationController(vsync: this, duration: AppMotion.emphasized);
    if (app.firstRunSeen) {
      _c.value = 1.0;
    } else {
      _c.forward();
      app.markFirstRunSeen();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context) && _c.isAnimating) {
      _c.stop();
      _c.value = 1.0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _create() => context.go(AppRoutes.walletType);
  void _restore() => context.go(AppRoutes.importWallet);

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final phone = AppLayout.isPhone(context);
    return Scaffold(
      backgroundColor: s.canvas,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-.85, -.65),
            radius: 1.15,
            colors: [s.accentSoft, s.canvas],
          ),
        ),
        child: SafeArea(
          child: FadeTransition(
            opacity: CurvedAnimation(parent: _c, curve: AppMotion.settle),
            child: phone
                ? _PhoneLayout(onCreate: _create, onRestore: _restore)
                : _DesktopLayout(onCreate: _create, onRestore: _restore),
          ),
        ),
      ),
    );
  }
}

// ── Desktop: an asymmetric split ──────────────────────────────────────────────

class _DesktopLayout extends StatelessWidget {
  const _DesktopLayout({required this.onCreate, required this.onRestore});

  final VoidCallback onCreate;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final pad = AppSpacing.pagePadding(context);
    return Stack(
      children: [
        Row(
          children: [
            Expanded(
              child: _Scrollable(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.huge,
                    AppSpacing.xxxl,
                    AppSpacing.xxl,
                    AppSpacing.xxxl,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const AppLogo(size: 64),
                          const SizedBox(height: AppSpacing.xl),
                          Container(height: 4, width: 44, color: s.accent),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            _headline,
                            style: AppTypography.displayTitle.copyWith(
                              color: s.ink,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            _line,
                            style: AppTypography.bodyLarge.copyWith(
                              color: s.inkSecondary,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xxl),
                          Wrap(
                            spacing: AppSpacing.md,
                            runSpacing: AppSpacing.sm,
                            children: [
                              PrimaryButton(
                                label: 'Create wallet',
                                onPressed: onCreate,
                              ),

                              SecondaryButton(
                                label: 'Restore wallet',
                                onPressed: onRestore,
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.xl),
                          const _TestnetNote(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _Scrollable(
                child: Padding(
                  padding: EdgeInsets.all(pad),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: const StartupControls(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        Positioned(
          top: pad,
          right: pad,
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (torAvailable) ...[
                TorButton(),
                SizedBox(width: AppSpacing.sm),
              ],
              ThemeToggleButton(),
            ],
          ),
        ),
      ],
    );
  }
}

/// Centres its child vertically while it fits and scrolls once the window is
/// shorter than the content.
class _Scrollable extends StatelessWidget {
  const _Scrollable({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight),
          child: Center(child: child),
        ),
      ),
    );
  }
}

// ── Phone: one column, the actions pinned to the thumb ────────────────────────

class _PhoneLayout extends StatelessWidget {
  const _PhoneLayout({required this.onCreate, required this.onRestore});

  final VoidCallback onCreate;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    final pad = AppSpacing.pagePadding(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(pad, AppSpacing.sm, pad, pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [AppLogo(size: 64), Spacer(), ThemeToggleButton()],
                ),
                const SizedBox(height: AppSpacing.xl),
                Text(
                  _headline,
                  style: AppTypography.displayTitleOf(
                    context,
                  ).copyWith(color: s.ink),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  _line,
                  style: AppTypography.bodyOf(
                    context,
                  ).copyWith(color: s.inkSecondary),
                ),
                const SizedBox(height: AppSpacing.xl),
                const StartupControls(),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(pad, AppSpacing.sm, pad, pad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: _TestnetNote()),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(
                label: 'Create wallet',
                isFullWidth: true,
                onPressed: onCreate,
              ),
              const SizedBox(height: AppSpacing.md),
              SecondaryButton(
                label: 'Restore wallet',
                isFullWidth: true,
                onPressed: onRestore,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The network, said once and quietly: a 6 px testnet dot and one line.
class _TestnetNote extends StatelessWidget {
  const _TestnetNote();

  @override
  Widget build(BuildContext context) {
    final s = AppScheme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: s.testnet,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Flexible(
          child: Text(
            'Test networks only — no mainnet funds',
            style: AppTypography.caption.copyWith(color: s.inkSecondary),
          ),
        ),
      ],
    );
  }
}
