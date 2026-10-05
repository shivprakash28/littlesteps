import 'package:child_vaccination_tracker/features/auth/recovery_screen.dart';
import 'package:child_vaccination_tracker/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'forgot password uses phone OTP and does not ask for recovery code',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: const RecoveryScreen(),
          ),
        ),
      );

      expect(find.text('Phone number'), findsOneWidget);
      expect(find.text('Send OTP'), findsOneWidget);
      expect(find.text('Account recovery code'), findsNothing);
      expect(find.text('New password'), findsNothing);
    },
  );

  test(
    'OTP flow messages have English, Hindi, Kannada, and fallback values',
    () {
      for (final language in const ['en', 'hi', 'kn']) {
        final localizations = AppLocalizations(Locale(language));
        for (final key in const [
          'sendOtp',
          'verifyOtp',
          'otpExpired',
          'invalidOtp',
          'phoneVerified',
          'resetPassword',
          'passwordUpdated',
          'otpRegistrationNetworkError',
          'otpResetNetworkError',
        ]) {
          expect(localizations.text(key), isNot(key), reason: '$language:$key');
        }
      }
      expect(AppLocalizations(const Locale('mr')).text('sendOtp'), 'Send OTP');
    },
  );
}
