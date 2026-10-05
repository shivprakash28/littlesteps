import 'package:child_vaccination_tracker/core/notifications/notification_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('vaccination reminder language', () {
    test('English due-day and advance reminders include child and vaccine', () {
      final due = vaccinationReminderCopy(
        language: 'en',
        childName: 'Asha',
        vaccineName: 'BCG',
        daysToDue: 0,
      );
      final advance = vaccinationReminderCopy(
        language: 'en',
        childName: 'Asha',
        vaccineName: 'BCG',
        daysToDue: 3,
      );

      expect(due.title, 'Vaccination Reminder');
      expect(due.body, contains('Asha'));
      expect(due.body, contains('BCG'));
      expect(due.body, contains('today'));
      expect(advance.body, contains('3 days'));
    });

    test('Hindi reminder copy is used on both due and advance days', () {
      final due = vaccinationReminderCopy(
        language: 'hi',
        childName: 'आशा',
        vaccineName: 'BCG',
        daysToDue: 0,
      );
      final advance = vaccinationReminderCopy(
        language: 'hi',
        childName: 'आशा',
        vaccineName: 'BCG',
        daysToDue: 1,
      );

      expect(due.title, 'टीकाकरण अनुस्मारक');
      expect(due.body, contains('आज'));
      expect(advance.body, contains('1 दिन में'));
    });

    test('Kannada reminder copy is used on both due and advance days', () {
      final due = vaccinationReminderCopy(
        language: 'kn',
        childName: 'ಆಶಾ',
        vaccineName: 'BCG',
        daysToDue: 0,
      );
      final advance = vaccinationReminderCopy(
        language: 'kn',
        childName: 'ಆಶಾ',
        vaccineName: 'BCG',
        daysToDue: 3,
      );

      expect(due.title, 'ಲಸಿಕೆ ಜ್ಞಾಪನೆ');
      expect(due.body, contains('ಇಂದು'));
      expect(advance.body, contains('3 ದಿನಗಳಲ್ಲಿ'));
    });

    test('unsupported languages safely fall back to English', () {
      final copy = vaccinationReminderCopy(
        language: 'mr',
        childName: 'Asha',
        vaccineName: 'BCG',
        daysToDue: 1,
      );

      expect(copy.title, 'Vaccination Reminder');
      expect(copy.body, contains('1 day'));
    });
  });
}
