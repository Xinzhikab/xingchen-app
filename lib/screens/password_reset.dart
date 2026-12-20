import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import 'account_verification_form.dart';

class PasswordResetPage extends StatelessWidget {
  const PasswordResetPage({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppSession.I,
    builder: (context, _) => Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(title: const Text('找回密码')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(17),
        child: AccountVerificationForm(
          key: ValueKey(AppSession.I.baseUrl),
          reset: true,
          requestCode: AppSession.I.requestPasswordReset,
          submit:
              ({
                required username,
                required email,
                required password,
                required emailVerificationCode,
                registrationCode,
              }) => AppSession.I.confirmPasswordReset(
                username: username,
                email: email,
                emailVerificationCode: emailVerificationCode,
                password: password,
              ),
          onBack: () => Navigator.of(context).maybePop(),
        ),
      ),
    ),
  );
}
