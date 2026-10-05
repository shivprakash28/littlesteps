import 'package:child_vaccination_tracker/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Admin dashboard labels are localized in Hindi', () {
    const strings = AppLocalizations(Locale('hi'));

    expect(strings.text('noParentsFound'), 'कोई अभिभावक नहीं मिला।');
    expect(strings.text('allAges'), 'सभी उम्र');
    expect(strings.text('age1to4'), '1–4 वर्ष');
    expect(strings.text('merchantLogin'), contains('एडमिन'));
    expect(strings.text('merchantLocalData'), contains('केंद्रीय'));
    expect(strings.text('communityOverview'), 'समुदाय का अवलोकन');
    expect(strings.text('merchantLocalOnlyExplanation'), contains('केंद्रीय'));
  });

  test('Admin dashboard labels are localized in Kannada', () {
    const strings = AppLocalizations(Locale('kn'));

    expect(strings.text('noParentsFound'), 'ಯಾವುದೇ ಪೋಷಕರು ಕಂಡುಬಂದಿಲ್ಲ.');
    expect(strings.text('allAges'), 'ಎಲ್ಲಾ ವಯಸ್ಸುಗಳು');
    expect(strings.text('age1to4'), '1–4 ವರ್ಷಗಳು');
    expect(strings.text('merchantLogin'), contains('ನಿರ್ವಾಹಕ'));
    expect(strings.text('merchantLocalData'), contains('ಕೇಂದ್ರ'));
    expect(strings.text('communityOverview'), 'ಸಮುದಾಯದ ಅವಲೋಕನ');
    expect(strings.text('merchantLocalOnlyExplanation'), contains('ಕೇಂದ್ರ'));
  });
}
