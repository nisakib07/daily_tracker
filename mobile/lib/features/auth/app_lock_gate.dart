import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_config.dart';
import '../../core/app_lock_controller.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/aurora_background.dart';
import 'sign_out.dart';

/// Covers the whole app with a biometric/device-credential lock screen while
/// someone is signed in and app lock is on. Locks on cold start and when the
/// app comes back after more than [gracePeriod] in the background.
///
/// It wraps the Navigator (see MoneyMasterApp's builder) rather than a page:
/// a lock inside the dashboard page left every screen pushed above it
/// (Analytics, Settings, forms, dialogs) visible on return. While locked the
/// app underneath is not painted, hit-tested, focused or read out.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({
    super.key,
    required this.child,
    required this.navigatorKey,
    this.signedIn,
    this.clock,
    this.signOut,
    this.unsyncedChanges,
  });

  final Widget child;

  /// Used to close every open screen when the user signs out, so nothing
  /// from the previous session stays on top of the sign-in screen.
  final GlobalKey<NavigatorState> navigatorKey;

  /// Whether someone is signed in. Defaults to following Supabase auth.
  final ValueListenable<bool>? signedIn;

  /// Defaults to [DateTime.now]. Tests move it on.
  final DateTime Function()? clock;

  /// Signs out from the lock screen. Defaults to [signOutAndClearPhone]
  /// with the signed-in data source.
  final Future<void> Function()? signOut;

  /// Changes not synced yet (waiting, failed), for the lock screen's sign-out
  /// warning. Defaults to the signed-in data source's.
  final ({int pending, int failed}) Function()? unsyncedChanges;

  /// How long the app may be in the background without locking, so a quick
  /// look at another app (copying a bKash transaction ID, say) doesn't ask
  /// for a fingerprint again.
  static const gracePeriod = Duration(minutes: 1);

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  late final ValueListenable<bool> _signedIn;
  _SupabaseSignedIn? _ownedSignedIn;
  late bool _wasSignedIn;
  bool _locked = false;
  bool _appliedInitialState = false;
  bool _justSignedIn = false;
  bool _authenticating = false;
  bool _confirmingSignOut = false;
  bool _signingOut = false;

  // When the app last went to the background, by the wall clock (which
  // keeps counting while the phone sleeps) and by a stopwatch (which a
  // changed clock doesn't fool).
  DateTime? _leftAt;
  final Stopwatch _awayWatch = Stopwatch();

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _signedIn = widget.signedIn ?? (_ownedSignedIn = _SupabaseSignedIn());
    _wasSignedIn = _signedIn.value;
    _signedIn.addListener(_onSessionChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _signedIn.removeListener(_onSessionChanged);
    _ownedSignedIn?.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    final signedIn = _signedIn.value;
    if (signedIn == _wasSignedIn) return;
    _wasSignedIn = signedIn;
    if (!signedIn) {
      widget.navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    setState(() {
      _locked = false;
      _confirmingSignOut = false;
      _signingOut = false;
      _leftAt = null;
      // Signing out leaves nothing to protect. Signing in has just proved
      // who this is, so it isn't locked straight away, unless the last
      // session ended with "Sign out instead" on the lock screen. That is
      // decided in build, once the settings have loaded.
      _appliedInitialState = !signedIn;
      _justSignedIn = signedIn;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_signedIn.value || !ref.read(appLockProvider).enabled) return;

    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      // The system's own PIN screen sends the app to the background too.
      // That isn't leaving it: counting it locked the app again as soon as
      // it was unlocked, asking over and over.
      if (_authenticating || _locked || _leftAt != null) return;
      _leftAt = _now();
      _awayWatch
        ..reset()
        ..start();
    } else if (state == AppLifecycleState.resumed) {
      final leftAt = _leftAt;
      if (leftAt == null) return;
      _leftAt = null;
      _awayWatch.stop();
      if (_awayTooLong(leftAt)) _lockAndPrompt();
    }
  }

  bool _awayTooLong(DateTime leftAt) {
    final away = _now().difference(leftAt);
    // A clock set back counts as too long.
    return away.isNegative ||
        away >= AppLockGate.gracePeriod ||
        _awayWatch.elapsed >= AppLockGate.gracePeriod;
  }

  void _lockAndPrompt() {
    setState(() => _locked = true);
    _promptSoon();
  }

  void _promptSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _locked && !_authenticating) _unlock();
    });
  }

  Future<void> _unlock() async {
    if (_authenticating) return;
    setState(() => _authenticating = true);
    final lock = ref.read(appLockProvider.notifier);
    final success = await lock.authenticate();
    if (!mounted) return;
    setState(() {
      _authenticating = false;
      if (success) {
        _locked = false;
        _confirmingSignOut = false;
      }
    });
    if (success) unawaited(lock.unlocked());
  }

  ({int pending, int failed}) _unsynced() {
    final unsyncedChanges = widget.unsyncedChanges;
    if (unsyncedChanges != null) return unsyncedChanges();
    final dataSource = SignedInData.current;
    return (
      pending: dataSource?.pendingMutationCount ?? 0,
      failed: dataSource?.failedMutationCount ?? 0,
    );
  }

  Future<void> _signOut() async {
    // Also the way out if the fingerprint or screen lock stops working.
    // The next sign-in still has to be unlocked, so a password saved on
    // the phone can't be used to get past the lock; _onSessionChanged then
    // closes every open screen.
    setState(() => _signingOut = true);
    try {
      await ref.read(appLockProvider.notifier).requireUnlockAfterSignIn();
      await (widget.signOut ??
          () => signOutAndClearPhone(dataSource: SignedInData.current))();
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = _signedIn.value;
    Widget? cover;

    // Settings are only read while signed in: nobody signed out needs a
    // lock, and it keeps platform lookups out of the signed-out app.
    if (signedIn) {
      final settings = ref.watch(appLockProvider);
      if (!settings.loaded) {
        // Don't flash balances before it's known whether to lock them.
        cover = const _AppLockSplash();
      } else {
        if (!_appliedInitialState) {
          _appliedInitialState = true;
          _locked =
              settings.enabled &&
              (!_justSignedIn || settings.unlockAfterSignIn);
          _justSignedIn = false;
          if (_locked) _promptSoon();
        }
        if (_locked) {
          final unsynced = _unsynced();
          cover = _LockScreen(
            isAuthenticating: _authenticating,
            confirmingSignOut: _confirmingSignOut,
            isSigningOut: _signingOut,
            unsyncedWarning: unsyncedSignOutWarning(
              pending: unsynced.pending,
              failed: unsynced.failed,
            ),
            onUnlock: _unlock,
            onAskToSignOut: () => setState(() => _confirmingSignOut = true),
            onCancelSignOut: () => setState(() => _confirmingSignOut = false),
            onSignOut: _signOut,
          );
        }
      }
    }

    final hidden = cover != null;
    // The app stays at the same place in the tree whether covered or not, so
    // the Navigator and every open screen keep their state across locking.
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: hidden,
          child: Visibility(
            visible: !hidden,
            maintainState: true,
            child: widget.child,
          ),
        ),
        ?cover,
      ],
    );
  }
}

/// Follows whether a Supabase session exists.
class _SupabaseSignedIn extends ValueNotifier<bool> {
  _SupabaseSignedIn()
    : super(
        AppConfig.hasSupabaseConfig &&
            Supabase.instance.client.auth.currentSession != null,
      ) {
    if (!AppConfig.hasSupabaseConfig) return;
    _subscription = Supabase.instance.client.auth.onAuthStateChange.listen(
      (event) => value = event.session != null,
    );
  }

  StreamSubscription<AuthState>? _subscription;

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

class _AppLockSplash extends StatelessWidget {
  const _AppLockSplash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: AppTheme.voidBlack,
      body: SizedBox.shrink(),
    );
  }
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({
    required this.isAuthenticating,
    required this.confirmingSignOut,
    required this.isSigningOut,
    required this.unsyncedWarning,
    required this.onUnlock,
    required this.onAskToSignOut,
    required this.onCancelSignOut,
    required this.onSignOut,
  });

  final bool isAuthenticating;

  /// Shows what signing out does, with Sign out and Cancel, in place of the
  /// unlock button. (A dialog would open in the Navigator under the lock.)
  final bool confirmingSignOut;
  final bool isSigningOut;
  final String? unsyncedWarning;
  final VoidCallback onUnlock;
  final VoidCallback onAskToSignOut;
  final VoidCallback onCancelSignOut;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final mutedColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final busy = isAuthenticating || isSigningOut;

    final List<Widget> content;
    if (confirmingSignOut) {
      content = [
        Text(
          'Sign out?',
          textAlign: TextAlign.center,
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 8),
        Text(
          [
            ?unsyncedWarning,
            'Your data on this phone is removed. After you sign in again, '
                'Money Master still has to be unlocked with your fingerprint '
                'or screen lock.',
          ].join('\n\n'),
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(color: mutedColor),
        ),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.rose,
              foregroundColor: Colors.white,
            ),
            onPressed: busy ? null : onSignOut,
            icon: const Icon(Icons.logout),
            label: Text(isSigningOut ? 'Signing out...' : 'Sign out'),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: busy ? null : onCancelSignOut,
          child: const Text('Cancel'),
        ),
      ];
    } else {
      content = [
        Text(
          'Money Master is locked',
          textAlign: TextAlign.center,
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 8),
        Text(
          'Unlock to see your balances and activity.',
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(color: mutedColor),
        ),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: busy ? null : onUnlock,
            icon: isAuthenticating
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.fingerprint),
            label: Text(isAuthenticating ? 'Checking...' : 'Unlock'),
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: busy ? null : onAskToSignOut,
          child: const Text('Sign out instead'),
        ),
      ];
    }

    return Theme(
      data: AppTheme.dark(),
      child: Scaffold(
        body: Stack(
          children: [
            const Positioned.fill(child: AuroraBackground()),
            SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 84,
                          height: 84,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [AppTheme.neonEmerald, AppTheme.neonCyan],
                            ),
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.neonEmerald.withValues(
                                  alpha: 0.4,
                                ),
                                blurRadius: 28,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.lock_outline,
                            color: Color(0xFF04231A),
                            size: 38,
                          ),
                        ),
                        const SizedBox(height: 24),
                        ...content,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
