import 'package:child_vaccination_tracker/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'registration phone labels do not describe a required field as optional',
    () {
      const expected = {
        'en': 'Phone number',
        'hi': 'फ़ोन नंबर',
        'kn': 'ಫೋನ್ ಸಂಖ್ಯೆ',
        'mr': 'फोन नंबर',
        'ta': 'தொலைபேசி எண்',
        'te': 'ఫోన్ నంబర్',
      };
      for (final entry in expected.entries) {
        expect(AppLocalizations(Locale(entry.key)).text('phone'), entry.value);
      }
    },
  );

  test(
    'side-effect guidance is localized and distinguishes general from product-specific information',
    () {
      const expectedLanguageWords = {
        'en': 'Product-specific',
        'hi': 'उत्पाद-विशिष्ट',
        'kn': 'ಉತ್ಪನ್ನ-ನಿರ್ದಿಷ್ಟ',
        'mr': 'उत्पादन-विशिष्ट',
        'ta': 'தயாரிப்பு சார்ந்த',
        'te': 'ఉత్పత్తికి సంబంధించిన',
      };
      for (final entry in expectedLanguageWords.entries) {
        final guidance = AppLocalizations(
          Locale(entry.key),
        ).text('sideEffectsUnavailable');
        expect(guidance, contains(entry.value));
        expect(
          guidance,
          isNot(contains('Side-effect information is not configured')),
        );
      }
    },
  );

  test(
    'vaccine protection descriptions are localized in Hindi and Kannada',
    () {
      const protection = 'Diphtheria, pertussis and tetanus';
      expect(
        AppLocalizations(const Locale('en')).vaccineProtection(protection),
        protection,
      );
      expect(
        AppLocalizations(const Locale('hi')).vaccineProtection(protection),
        'डिप्थीरिया, काली खाँसी और टिटनेस',
      );
      expect(
        AppLocalizations(const Locale('kn')).vaccineProtection(protection),
        'ಡಿಫ್ತೀರಿಯಾ, ನಾಯಿಕೆಮ್ಮು ಮತ್ತು ಧನುರ್ವಾತ',
      );
      expect(
        AppLocalizations(const Locale('hi')).vaccineProtection('Unmapped'),
        'Unmapped',
      );
    },
  );

  test('configured BCG reaction guidance is localized for parents', () {
    const reaction =
        'After BCG, a small bump may develop at the injection site, later heal and leave a small scar. The local reaction varies; ask a health worker about anything unexpected or concerning.';
    expect(
      AppLocalizations(const Locale('en')).vaccineSideEffects(reaction),
      reaction,
    );
    expect(
      AppLocalizations(const Locale('hi')).vaccineSideEffects(reaction),
      contains('छोटा उभार'),
    );
    expect(
      AppLocalizations(const Locale('kn')).vaccineSideEffects(reaction),
      contains('ಸಣ್ಣ ಉಬ್ಬು'),
    );
    expect(
      AppLocalizations(const Locale('hi')).vaccineSideEffects(null),
      contains('उत्पाद-विशिष्ट'),
    );
  });

  test('backup privacy text matches encrypted photo backup behavior', () {
    final english = AppLocalizations(
      const Locale('en'),
    ).text('backupRestoreDescription');
    final hindi = AppLocalizations(
      const Locale('hi'),
    ).text('backupRestoreDescription');
    final kannada = AppLocalizations(
      const Locale('kn'),
    ).text('backupRestoreDescription');

    expect(english, contains('card photos'));
    expect(english, contains('Account passwords are never included'));
    expect(hindi, contains('कार्ड की फ़ोटो'));
    expect(hindi, contains('खाते के पासवर्ड कभी शामिल नहीं होते'));
    expect(kannada, contains('ಕಾರ್ಡ್ ಫೋಟೋಗಳ'));
    expect(kannada, contains('ಖಾತೆಯ ಪಾಸ್‌ವರ್ಡ್‌ಗಳನ್ನು ಎಂದಿಗೂ'));
  });

  test('parent emergency information is localized in Hindi', () {
    const strings = AppLocalizations(Locale('hi'));

    expect(strings.text('hello').replaceAll('{name}', 'अनु'), 'नमस्ते, अनु');
    expect(strings.text('emergencyInfo'), 'आपातकालीन जानकारी');
    expect(strings.text('bloodGroupLabel'), 'रक्त समूह');
    expect(strings.text('shareEmergencyCard'), 'आपातकालीन कार्ड साझा करें');
    expect(
      strings.text('scheduleComparisonTitle'),
      'टीकाकरण कार्यक्रमों की तुलना',
    );
    expect(
      strings.text('confirmScheduleWithClinician'),
      contains('स्वास्थ्यकर्मी'),
    );
  });

  test('parent emergency information is localized in Kannada', () {
    const strings = AppLocalizations(Locale('kn'));

    expect(strings.text('hello').replaceAll('{name}', 'ಅನು'), 'ನಮಸ್ಕಾರ, ಅನು');
    expect(strings.text('emergencyInfo'), 'ತುರ್ತು ಮಾಹಿತಿ');
    expect(strings.text('bloodGroupLabel'), 'ರಕ್ತದ ಗುಂಪು');
    expect(strings.text('shareEmergencyCard'), 'ತುರ್ತು ಕಾರ್ಡ್ ಹಂಚಿಕೊಳ್ಳಿ');
    expect(strings.text('scheduleComparisonTitle'), 'ಲಸಿಕೆ ವೇಳಾಪಟ್ಟಿಗಳ ಹೋಲಿಕೆ');
    expect(
      strings.text('confirmScheduleWithClinician'),
      contains('ಆರೋಗ್ಯ ವೃತ್ತಿಪರರೊಂದಿಗೆ'),
    );
  });
}
