import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/error_messages.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_state_widgets.dart';
import '../../shared/widgets/aurora_background.dart';
import 'confirm_email_screen.dart';
import 'forgot_password_screen.dart';

/// The auth calls signing in makes, behind an interface so widget tests can
/// drive the screen without a live Supabase project.
abstract interface class SignInAuth {
  Future<void> signIn({required String email, required String password});

  /// Creates the account. Returns true when its email has to be confirmed
  /// before it can be used.
  Future<bool> signUp({required String email, required String password});
}

class SupabaseSignInAuth implements SignInAuth {
  const SupabaseSignInAuth();

  GoTrueClient get _auth => Supabase.instance.client.auth;

  @override
  Future<void> signIn({required String email, required String password}) async {
    await _auth.signInWithPassword(email: email, password: password);
  }

  @override
  Future<bool> signUp({required String email, required String password}) async {
    final response = await _auth.signUp(email: email, password: password);
    // No session means the project wants the email confirmed first.
    return response.session == null;
  }
}

class SignInScreen extends StatefulWidget {
  const SignInScreen({
    super.key,
    this.auth = const SupabaseSignInAuth(),
    this.confirmationAuth = const SupabaseEmailConfirmationAuth(),
  });

  final SignInAuth auth;

  /// Passed on to [ConfirmEmailScreen].
  final EmailConfirmationAuth confirmationAuth;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool createAccount}) async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    final email = _emailController.text.trim();
    try {
      if (createAccount) {
        final needsConfirming = await widget.auth.signUp(
          email: email,
          password: _passwordController.text,
        );
        // Without this nothing appeared after tapping Create account.
        if (needsConfirming && mounted) {
          await _confirmEmail(email, codeJustSent: true);
        }
      } else {
        await widget.auth.signIn(
          email: email,
          password: _passwordController.text,
        );
      }
    } on AuthRetryableFetchException catch (error) {
      // A network failure, which is also an AuthException: its message is
      // the raw exception text.
      if (!mounted) return;
      setState(() => _error = friendlyErrorMessage(error));
    } on AuthException catch (error) {
      if (!mounted) return;
      if (!createAccount && _isEmailNotConfirmed(error)) {
        // Someone who left the confirm screen after signing up used to be
        // stuck here with "Email not confirmed" and no way to enter the
        // code or get a new one.
        await _confirmEmail(email, codeJustSent: false);
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _togglePassword() {
    setState(() => _showPassword = !_showPassword);
  }

  bool _isEmailNotConfirmed(AuthException error) {
    return error.code == 'email_not_confirmed' ||
        error.message.toLowerCase().contains('email not confirmed');
  }

  Future<void> _confirmEmail(String email, {required bool codeJustSent}) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ConfirmEmailScreen(
          email: email,
          auth: widget.confirmationAuth,
          codeJustSent: codeJustSent,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 360;

    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: AuroraBackground()),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                key: const ValueKey('sign-in-scroll-view'),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.all(compact ? 12 : 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: AppTheme.neonEmerald.withValues(
                                    alpha: 0.4,
                                  ),
                                  blurRadius: 20,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: ClipOval(
                              child: Image.asset('assets/icon/icon_mark.png'),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Money Master',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall
                                      ?.copyWith(fontWeight: FontWeight.w900),
                                ),
                                Text(
                                  'Daily money tracker',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Container(
                        decoration: BoxDecoration(
                          color: AppTheme.nebula,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppTheme.glassBorder),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.3),
                              blurRadius: 32,
                              offset: const Offset(0, 16),
                            ),
                          ],
                        ),
                        child: Padding(
                          padding: EdgeInsets.all(compact ? 14 : 20),
                          child: Form(
                            key: _formKey,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'Sign in',
                                  style: Theme.of(context).textTheme.titleLarge
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 18),
                                TextFormField(
                                  controller: _emailController,
                                  keyboardType: TextInputType.emailAddress,
                                  textInputAction: TextInputAction.next,
                                  autofillHints: const [AutofillHints.email],
                                  decoration: const InputDecoration(
                                    labelText: 'Email',
                                    prefixIcon: Icon(Icons.mail_outline),
                                  ),
                                  validator: (value) {
                                    final email = value?.trim() ?? '';
                                    if (email.isEmpty) {
                                      return 'Enter your email';
                                    }
                                    if (!email.contains('@')) {
                                      return 'Enter a valid email';
                                    }
                                    return null;
                                  },
                                ),
                                const SizedBox(height: 12),
                                TextFormField(
                                  controller: _passwordController,
                                  obscureText: !_showPassword,
                                  textInputAction: TextInputAction.done,
                                  autofillHints: const [AutofillHints.password],
                                  decoration: InputDecoration(
                                    labelText: 'Password',
                                    prefixIcon: const Icon(Icons.lock_outline),
                                    suffixIcon: IconButton(
                                      tooltip: _showPassword
                                          ? 'Hide password'
                                          : 'Show password',
                                      onPressed: _togglePassword,
                                      icon: Icon(
                                        _showPassword
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                      ),
                                    ),
                                  ),
                                  onFieldSubmitted: (_) =>
                                      _submit(createAccount: false),
                                  validator: (value) {
                                    if ((value ?? '').length < 6) {
                                      return 'Use at least 6 characters';
                                    }
                                    return null;
                                  },
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: _isLoading
                                        ? null
                                        : () => Navigator.of(context).push(
                                            MaterialPageRoute(
                                              fullscreenDialog: true,
                                              builder: (context) =>
                                                  const ForgotPasswordScreen(),
                                            ),
                                          ),
                                    child: const Text('Forgot password?'),
                                  ),
                                ),
                                if (_error != null) ...[
                                  const SizedBox(height: 12),
                                  AppInlineNotice(
                                    icon: Icons.error_outline,
                                    message: _error!,
                                    color: AppTheme.neonRose,
                                  ),
                                ],
                                const SizedBox(height: 18),
                                FilledButton.icon(
                                  onPressed: _isLoading
                                      ? null
                                      : () => _submit(createAccount: false),
                                  icon: _isLoading
                                      ? Semantics(
                                          label: 'Signing in',
                                          child: const SizedBox.square(
                                            dimension: 18,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ),
                                        )
                                      : const Icon(Icons.login),
                                  label: const Text('Sign in'),
                                ),
                                const SizedBox(height: 10),
                                OutlinedButton.icon(
                                  onPressed: _isLoading
                                      ? null
                                      : () => _submit(createAccount: true),
                                  icon: const Icon(Icons.person_add_alt_1),
                                  label: const Text('Create account'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
