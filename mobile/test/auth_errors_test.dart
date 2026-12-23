import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:money_master/features/auth/confirm_email_screen.dart';
import 'package:money_master/features/auth/forgot_password_screen.dart';
import 'package:money_master/features/auth/sign_in_screen.dart';
import 'package:money_master/shared/theme/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _email = 'me@example.com';
const _offline = 'No internet connection. Check your connection and try again.';

void main() {
  for (final size in const [Size(320, 568), Size(1440, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('signing in unconfirmed opens code entry at $label', (
      tester,
    ) async {
      final auth = _FakeSignInAuth(
        signInError: const AuthException(
          'Email not confirmed',
          statusCode: '400',
          code: 'email_not_confirmed',
        ),
      );
      final confirmation = _FakeConfirmationAuth();
      await _pumpSignIn(tester, size, auth, confirmation);
      await _signIn(tester);

      expect(find.text('Check your email'), findsOneWidget);
      expect(find.text('Email not confirmed'), findsNothing);

      // No minute's wait: the code from signing up may be long gone.
      final resend = find.widgetWithText(TextButton, 'Resend code');
      expect(tester.widget<TextButton>(resend).onPressed, isNotNull);
      await tester.ensureVisible(resend);
      await tester.pumpAndSettle();
      await tester.tap(resend);
      await tester.pumpAndSettle();
      expect(confirmation.calls, ['resend:$_email']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('signing in offline says it plainly at $label', (tester) async {
      final auth = _FakeSignInAuth(
        signInError: AuthRetryableFetchException(
          message: 'ClientException: Failed host lookup',
        ),
      );
      await _pumpSignIn(tester, size, auth, _FakeConfirmationAuth());
      await _signIn(tester);

      expect(find.text(_offline), findsOneWidget);
      expect(find.textContaining('Failed host lookup'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a wrong password still shows the server message', (
    tester,
  ) async {
    final auth = _FakeSignInAuth(
      signInError: const AuthException('Invalid login credentials'),
    );
    await _pumpSignIn(
      tester,
      const Size(320, 568),
      auth,
      _FakeConfirmationAuth(),
    );
    await _signIn(tester);

    expect(find.text('Invalid login credentials'), findsOneWidget);
    expect(find.text('Check your email'), findsNothing);
  });

  testWidgets('a new account still waits a minute before resending', (
    tester,
  ) async {
    final auth = _FakeSignInAuth(needsConfirming: true);
    await _pumpSignIn(
      tester,
      const Size(320, 568),
      auth,
      _FakeConfirmationAuth(),
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), _email);
    await tester.enterText(_password, 'secret12');
    final create = find.widgetWithText(OutlinedButton, 'Create account');
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();

    expect(auth.calls, ['signUp:$_email']);
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.text('Resend code in 60s'), findsOneWidget);
  });

  testWidgets('the password can be shown and hidden', (tester) async {
    await _pumpSignIn(
      tester,
      const Size(320, 568),
      _FakeSignInAuth(),
      _FakeConfirmationAuth(),
    );
    expect(_obscured(tester), isTrue);

    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(_obscured(tester), isFalse);

    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(_obscured(tester), isTrue);
  });

  testWidgets('confirming offline says it plainly', (tester) async {
    final confirmation = _FakeConfirmationAuth(
      verifyError: AuthRetryableFetchException(message: 'fetch failed'),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ConfirmEmailScreen(
          email: _email,
          auth: confirmation,
          codeJustSent: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Confirmation code'),
      '123456',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();

    expect(find.text(_offline), findsOneWidget);
    expect(find.textContaining('fetch failed'), findsNothing);
  });

  testWidgets('sending a reset code offline says it plainly', (tester) async {
    final reset = _FakeResetAuth(
      sendError: AuthRetryableFetchException(message: 'fetch failed'),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ForgotPasswordScreen(auth: reset),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), _email);
    final send = find.widgetWithText(FilledButton, 'Send code');
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();

    expect(find.text(_offline), findsOneWidget);
    expect(find.textContaining('fetch failed'), findsNothing);
  });
}

final _password = find.widgetWithText(TextFormField, 'Password');

bool _obscured(WidgetTester tester) {
  final editable = tester.widget<EditableText>(
    find.descendant(of: _password, matching: find.byType(EditableText)),
  );
  return editable.obscureText;
}

Future<void> _pumpSignIn(
  WidgetTester tester,
  Size size,
  SignInAuth auth,
  EmailConfirmationAuth confirmation,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: SignInScreen(auth: auth, confirmationAuth: confirmation),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _signIn(WidgetTester tester) async {
  await tester.enterText(find.widgetWithText(TextFormField, 'Email'), _email);
  await tester.enterText(_password, 'secret12');
  final signIn = find.widgetWithText(FilledButton, 'Sign in');
  await tester.ensureVisible(signIn);
  await tester.pumpAndSettle();
  await tester.tap(signIn);
  await tester.pumpAndSettle();
}

class _FakeSignInAuth implements SignInAuth {
  _FakeSignInAuth({this.signInError, this.needsConfirming = false});

  final Object? signInError;
  final bool needsConfirming;
  final calls = <String>[];

  @override
  Future<void> signIn({required String email, required String password}) async {
    calls.add('signIn:$email');
    final error = signInError;
    if (error != null) throw error;
  }

  @override
  Future<bool> signUp({required String email, required String password}) async {
    calls.add('signUp:$email');
    return needsConfirming;
  }
}

class _FakeConfirmationAuth implements EmailConfirmationAuth {
  _FakeConfirmationAuth({this.verifyError});

  final Object? verifyError;
  final calls = <String>[];

  @override
  Future<void> verify({required String email, required String code}) async {
    calls.add('verify:$email:$code');
    final error = verifyError;
    if (error != null) throw error;
  }

  @override
  Future<void> resend(String email) async {
    calls.add('resend:$email');
  }
}

class _FakeResetAuth implements PasswordResetAuth {
  _FakeResetAuth({this.sendError});

  final Object? sendError;

  @override
  Future<void> sendCode(String email) async {
    final error = sendError;
    if (error != null) throw error;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
