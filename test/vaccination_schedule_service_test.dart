import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:child_vaccination_tracker/data/models/models.dart';
import 'package:child_vaccination_tracker/features/schedule/schedule_service.dart';
import 'package:child_vaccination_tracker/l10n/app_localizations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = VaccinationScheduleService();
  VaccineMaster rule(
    String type,
    int offset, {
    String? minimumAgeType,
    int? minimumAgeOffset,
    String? maximumAgeType,
    int? maximumAgeOffset,
    int minimumIntervalDays = 0,
  }) => VaccineMaster(
    id: 'test',
    scheduleId: 'uip',
    name: 'Test dose',
    shortName: 'Test',
    disease: '',
    doseNumber: 1,
    ageType: type,
    dueOffset: offset,
    ageLabel: '',
    protects: '',
    notes: '',
    isOptional: false,
    minimumAgeType: minimumAgeType,
    minimumAgeOffset: minimumAgeOffset,
    maximumAgeType: maximumAgeType,
    maximumAgeOffset: maximumAgeOffset,
    minimumIntervalDays: minimumIntervalDays,
  );
  group('calendar-aware vaccination dates', () {
    final dob = DateTime(2025, 1, 1);
    test('birth dose is due on date of birth', () {
      expect(
        service.calculateDueDate(dob, rule('days', 0)),
        DateTime(2025, 1, 1),
      );
    });
    test('six-week dose uses 42 days', () {
      expect(
        service.calculateDueDate(dob, rule('weeks', 6)),
        DateTime(2025, 2, 12),
      );
    });
    test('ten-week dose uses 70 days', () {
      expect(
        service.calculateDueDate(dob, rule('weeks', 10)),
        DateTime(2025, 3, 12),
      );
    });
    test('fourteen-week dose uses 98 days', () {
      expect(
        service.calculateDueDate(dob, rule('weeks', 14)),
        DateTime(2025, 4, 9),
      );
    });
    test('nine-month dose uses calendar months', () {
      expect(
        service.calculateDueDate(dob, rule('months', 9)),
        DateTime(2025, 10, 1),
      );
    });
    test('twelve-month dose uses a calendar year', () {
      expect(
        service.calculateDueDate(dob, rule('months', 12)),
        DateTime(2026, 1, 1),
      );
    });
    test('sixteen-month dose uses calendar months', () {
      expect(
        service.calculateDueDate(dob, rule('months', 16)),
        DateTime(2026, 5, 1),
      );
    });
    test('twenty-four-month dose uses two calendar years', () {
      expect(
        service.calculateDueDate(dob, rule('months', 24)),
        DateTime(2027, 1, 1),
      );
    });
    test('five-year dose uses calendar years', () {
      expect(
        service.calculateDueDate(dob, rule('years', 5)),
        DateTime(2030, 1, 1),
      );
    });
    test('ten-year dose uses calendar years', () {
      expect(
        service.calculateDueDate(dob, rule('years', 10)),
        DateTime(2035, 1, 1),
      );
    });
    test('sixteen-year dose uses calendar years', () {
      expect(
        service.calculateDueDate(dob, rule('years', 16)),
        DateTime(2041, 1, 1),
      );
    });
    test('leap-day anniversary clamps to the final day of February', () {
      expect(
        service.calculateDueDate(DateTime(2024, 2, 29), rule('years', 1)),
        DateTime(2025, 2, 28),
      );
    });
    test(
      'month-end date clamps instead of rolling into the following month',
      () {
        expect(
          service.calculateDueDate(DateTime(2025, 1, 31), rule('months', 1)),
          DateTime(2025, 2, 28),
        );
      },
    );
    test('a configured minimum age moves the due date forward when needed', () {
      expect(
        service.calculateDueDate(
          DateTime(2025, 1, 31),
          rule('weeks', 6, minimumAgeType: 'months', minimumAgeOffset: 2),
        ),
        DateTime(2025, 3, 31),
      );
    });
    test('maximum age ranges are preserved and evaluated inclusively', () {
      final ruleValue = rule(
        'months',
        9,
        minimumAgeType: 'months',
        minimumAgeOffset: 9,
        maximumAgeType: 'months',
        maximumAgeOffset: 12,
      );
      final dob = DateTime(2025, 1, 31);
      expect(
        service.maximumRecommendedAgeDate(dob, ruleValue),
        DateTime(2026, 1, 31),
      );
      expect(
        service.isWithinRecommendedAgeRange(
          dob,
          DateTime(2026, 1, 31),
          ruleValue,
        ),
        isTrue,
      );
      expect(
        service.isWithinRecommendedAgeRange(
          dob,
          DateTime(2026, 2, 1),
          ruleValue,
        ),
        isFalse,
      );
    });
    test(
      'a configured minimum interval gives a conservative earliest framework date',
      () {
        expect(
          service.earliestDateAfterPreviousDose(
            DateTime(2025, 1, 31),
            rule('months', 3, minimumIntervalDays: 28),
          ),
          DateTime(2025, 2, 28),
        );
      },
    );
    test(
      'a late previous dose moves a following dose to the minimum interval',
      () {
        expect(
          service.dueDateRespectingMinimumInterval(
            DateTime(2025, 2, 1),
            DateTime(2025, 2, 15),
            rule('months', 3, minimumIntervalDays: 30),
          ),
          DateTime(2025, 3, 17),
        );
      },
    );
    test(
      'a later nominal date is preserved when it already satisfies the interval',
      () {
        expect(
          service.dueDateRespectingMinimumInterval(
            DateTime(2025, 8, 1),
            DateTime(2025, 2, 15),
            rule('months', 3, minimumIntervalDays: 30),
          ),
          DateTime(2025, 8, 1),
        );
      },
    );
    test('an absent minimum interval does not invent a catch-up interval', () {
      expect(
        service.earliestDateAfterPreviousDose(
          DateTime(2025, 1, 31),
          rule('months', 3),
        ),
        isNull,
      );
    });
  });
  group('vaccination status', () {
    test('a dose is overdue after its due date when there is no window', () {
      expect(
        service.statusFor(DateTime(2025, 9, 1), asOf: DateTime(2025, 9, 2)),
        'overdue',
      );
    });
    test('a dose stays upcoming through its configured age window', () {
      expect(
        service.statusFor(
          DateTime(2025, 10, 1),
          overdueAfter: DateTime(2026, 1, 1),
          asOf: DateTime(2025, 12, 31),
        ),
        'upcoming',
      );
    });
    test('a windowed dose is overdue after its maximum recommended age', () {
      expect(
        service.statusFor(
          DateTime(2025, 10, 1),
          overdueAfter: DateTime(2026, 1, 1),
          asOf: DateTime(2026, 1, 2),
        ),
        'overdue',
      );
    });
    test('the maximum age date itself remains within the recommendation', () {
      expect(
        service.statusFor(
          DateTime(2025, 10, 1),
          overdueAfter: DateTime(2026, 1, 1),
          asOf: DateTime(2026, 1, 1),
        ),
        'upcoming',
      );
    });
    test('an adjusted due date after the age window is respected', () {
      expect(
        service.statusFor(
          DateTime(2026, 1, 15),
          overdueAfter: DateTime(2026, 1, 1),
          asOf: DateTime(2026, 1, 14),
        ),
        'upcoming',
      );
      expect(
        service.statusFor(
          DateTime(2026, 1, 15),
          overdueAfter: DateTime(2026, 1, 1),
          asOf: DateTime(2026, 1, 16),
        ),
        'overdue',
      );
    });
    test('a future unrecorded dose is upcoming', () {
      expect(
        service.statusFor(DateTime.now().add(const Duration(days: 40))),
        'upcoming',
      );
    });
    test('a recorded dose is completed', () {
      expect(
        service.statusFor(
          DateTime(2020, 1, 1),
          givenDate: DateTime(2020, 1, 2),
        ),
        'completed',
      );
    });
  });
  group('localization coverage', () {
    test(
      'all requested Indian languages are registered and translate navigation labels',
      () {
        expect(
          AppLocalizations.supportedLocales.map(
            (locale) => locale.languageCode,
          ),
          containsAll(['en', 'hi', 'kn', 'mr', 'ta', 'te']),
        );
        for (final code in ['en', 'hi', 'kn', 'mr', 'ta', 'te']) {
          expect(AppLocalizations(Locale(code)).text('home'), isNotEmpty);
          expect(AppLocalizations(Locale(code)).text('settings'), isNotEmpty);
        }
        expect(AppLocalizations(const Locale('mr')).text('home'), 'मुख्यपृष्ठ');
        expect(AppLocalizations(const Locale('ta')).text('home'), 'முகப்பு');
        expect(AppLocalizations(const Locale('te')).text('home'), 'హోమ్');
      },
    );
    test(
      'parent registration validation is translated in Hindi and Kannada',
      () {
        expect(
          AppLocalizations(const Locale('hi')).text('pleaseEnterName'),
          'कृपया अपना नाम दर्ज करें।',
        );
        expect(
          AppLocalizations(const Locale('kn')).text('pleaseEnterName'),
          'ದಯವಿಟ್ಟು ನಿಮ್ಮ ಹೆಸರನ್ನು ನಮೂದಿಸಿ.',
        );
        expect(
          AppLocalizations(const Locale('hi')).text('chooseGender'),
          'लिंग चुनें।',
        );
        expect(
          AppLocalizations(const Locale('kn')).text('chooseGender'),
          'ಲಿಂಗವನ್ನು ಆಯ್ಕೆಮಾಡಿ.',
        );
        expect(
          AppLocalizations(const Locale('hi')).text('createBackup'),
          'बैकअप बनाएँ',
        );
        expect(
          AppLocalizations(const Locale('kn')).text('createBackup'),
          'ಬ್ಯಾಕಪ್ ರಚಿಸಿ',
        );
        for (final code in ['hi', 'kn']) {
          final labels = AppLocalizations(Locale(code));
          expect(labels.text('onboardingOffline'), isNotEmpty);
          expect(labels.text('bloodGroupOptional'), isNotEmpty);
          expect(labels.text('recordSaved'), isNotEmpty);
          expect(labels.text('defaultSchedule'), isNotEmpty);
          expect(labels.text('enableNotifications'), isNotEmpty);
          expect(labels.text('notificationsEnabled'), isNotEmpty);
          expect(labels.text('notificationsDenied'), isNotEmpty);
          expect(labels.text('backupRestoreTitle'), isNotEmpty);
          expect(labels.text('restoreModeDescription'), isNotEmpty);
          expect(labels.text('replaceRecordsDescription'), isNotEmpty);
          expect(labels.text('backupRestoreFailed'), isNotEmpty);
          expect(labels.text('medicalDisclaimerBody'), isNotEmpty);
        }
      },
    );
  });
  group('schedule JSON parsing', () {
    test(
      'every bundled disease description has Hindi and Kannada text',
      () async {
        final root = await service.loadRules();
        final hindi = AppLocalizations(const Locale('hi'));
        final kannada = AppLocalizations(const Locale('kn'));
        for (final scheduleId in ['uip', 'iap']) {
          for (final dose in service.parseSchedule(root, scheduleId)) {
            final description = dose.protects.isEmpty
                ? dose.disease
                : dose.protects;
            if (description.isEmpty) continue;
            expect(
              hindi.vaccineProtection(description),
              isNot(description),
              reason:
                  '$scheduleId ${dose.name} is missing Hindi protection text',
            );
            expect(
              kannada.vaccineProtection(description),
              isNot(description),
              reason:
                  '$scheduleId ${dose.name} is missing Kannada protection text',
            );
          }
        }
      },
    );

    test('bundled UIP and IAP schedules include reviewed current rules', () async {
      final root = await service.loadRules();
      final uip = service.parseSchedule(root, 'uip');
      final iap = service.parseSchedule(root, 'iap');
      final schedules = (root['schedules'] as Map).cast<String, Object?>();
      final iapSchedule = (schedules['iap'] as Map).cast<String, Object?>();
      final iapSources = (iapSchedule['sources'] as List).cast<Map>();
      expect(
        iapSources.any(
          (source) =>
              source['url'] ==
              'https://www.mohfw.gov.in/sites/default/files/Routine%20Immunization%20Manual%20For%20Health%20Workers.pdf',
        ),
        isTrue,
      );
      expect(
        iapSources.any(
          (source) =>
              source['url'] ==
              'https://www.who.int/groups/global-advisory-committee-on-vaccine-safety/topics/bcg-vaccines',
        ),
        isTrue,
      );
      final bcg = iap.singleWhere((dose) => dose.name == 'BCG');
      expect(bcg.sideEffects, contains('small bump'));

      final ipvThirdDose = uip.singleWhere((dose) => dose.name == 'fIPV-3');
      expect(ipvThirdDose.dueOffset, 9);
      expect(ipvThirdDose.ageType, 'months');
      expect(ipvThirdDose.maximumAgeType, 'months');
      expect(ipvThirdDose.maximumAgeOffset, 11);
      expect(
        ipvThirdDose.notes,
        contains('current Routine Immunization Manual'),
      );
      expect(ipvThirdDose.notes, contains('NHM summary PDF'));
      expect(ipvThirdDose.isOptional, isFalse);
      final regionalPcv = uip.singleWhere((dose) => dose.name == 'PCV-1');
      expect(regionalPcv.isOptional, isTrue);
      expect(regionalPcv.applicability, contains('state or district'));
      final hpv = iap.singleWhere((dose) => dose.name == 'HPV vaccine');
      expect(hpv.isOptional, isTrue);
      expect(hpv.notes, contains('does not determine HPV eligibility'));
      expect(iap.any((dose) => dose.name == 'IPV-3'), isTrue);
      final rotavirus3 = iap.singleWhere((dose) => dose.name == 'Rotavirus-3');
      expect(rotavirus3.isOptional, isTrue);
      expect(rotavirus3.applicability, contains('RV1'));
      final hepatitisA2 = iap.singleWhere(
        (dose) => dose.name == 'Hepatitis A-2',
      );
      expect(hepatitisA2.isOptional, isTrue);
      expect(hepatitisA2.applicability, contains('inactivated'));
      final tdap = iap.singleWhere((dose) => dose.name == 'Tdap');
      expect(tdap.minimumAgeOffset, 10);
      expect(tdap.maximumAgeOffset, 12);
      final adolescentTd = iap.singleWhere((dose) => dose.name == 'Td/Tdap');
      expect(adolescentTd.minimumAgeOffset, 16);
      expect(adolescentTd.maximumAgeOffset, 18);
      expect(iap.any((dose) => dose.name == 'HPV vaccine'), isTrue);
      for (final schedule in [uip, iap]) {
        expect(
          schedule.map((dose) => dose.id).toSet(),
          hasLength(schedule.length),
        );
      }
    });

    test(
      'parses a schedule event into dose rules and preserves conditional eligibility',
      () {
        final rules = <String, Object?>{
          'schedules': {
            'uip': {
              'sources': [
                {'url': 'https://example.test'},
              ],
              'events': [
                {
                  'id': 'birth',
                  'age': {'days': 0},
                  'window': 'At birth',
                  'items': [
                    {'name': 'BCG', 'protects': 'Tuberculosis'},
                  ],
                },
                {
                  'id': 'je',
                  'age': {'months': 9},
                  'ageRange': {
                    'minimum': {'months': 9},
                    'maximum': {'months': 12},
                  },
                  'window': '9–12 months',
                  'items': [
                    {
                      'id': 'uip_je_first_dose',
                      'name': 'JE-1',
                      'applicability': 'Endemic districts only',
                      'minimumIntervalDays': 90,
                    },
                  ],
                },
                {
                  'id': 'rota',
                  'age': {'weeks': 6},
                  'window': '6 weeks',
                  'items': [
                    {'name': 'Rotavirus-1'},
                  ],
                },
              ],
            },
          },
        };
        final parsed = service.parseSchedule(rules, 'uip');
        expect(parsed, hasLength(3));
        expect(parsed.first.dueOffset, 0);
        expect(parsed.first.protects, 'Tuberculosis');
        expect(parsed[1].isOptional, isTrue);
        expect(parsed[1].id, 'uip_je_first_dose');
        expect(parsed[1].applicability, 'Endemic districts only');
        expect(parsed[1].minimumAgeType, 'months');
        expect(parsed[1].minimumAgeOffset, 9);
        expect(parsed[1].maximumAgeType, 'months');
        expect(parsed[1].maximumAgeOffset, 12);
        expect(parsed[1].minimumIntervalDays, 90);
        expect(parsed[2].isOptional, isFalse);
        expect(parsed[2].ageType, 'weeks');
      },
    );
  });
}
