import 'package:child_vaccination_tracker/app/providers.dart';
import 'package:child_vaccination_tracker/core/database/database_helper.dart';
import 'package:child_vaccination_tracker/data/models/models.dart';
import 'package:child_vaccination_tracker/data/repositories/auth_repository.dart';
import 'package:child_vaccination_tracker/data/services/otp_auth_api.dart';
import 'package:child_vaccination_tracker/features/auth/auth_screens.dart';
import 'package:child_vaccination_tracker/features/parent/parent_shell.dart';
import 'package:child_vaccination_tracker/features/vaccination/vaccination_screens.dart';
import 'package:child_vaccination_tracker/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:child_vaccination_tracker/l10n/app_localizations.dart';

void main() {
  testWidgets('vaccine detail renders Hindi protection and safety guidance', (
    tester,
  ) async {
    const item = VaccinationItem(
      recordId: 'record-hi',
      childId: 'child-hi',
      vaccineId: 'dpt-1',
      scheduleId: 'uip',
      name: 'DPT booster-1',
      disease: 'Diphtheria, pertussis and tetanus',
      protects: 'Diphtheria, pertussis and tetanus',
      notes: '',
      ageLabel: '16–24 months',
      dueDate: '2026-10-01',
      status: 'upcoming',
      isOptional: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          locale: const Locale('hi'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const VaccineDetailScreen(item: item, readOnly: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('डिप्थीरिया, काली खाँसी और टिटनेस'), findsOneWidget);
    expect(find.textContaining('कुछ टीकों के बाद'), findsOneWidget);
    expect(find.textContaining('स्वास्थ्यकर्मी से पूछें'), findsOneWidget);
  });

  testWidgets('parent registration collects first-child details', (
    tester,
  ) async {
    final controller = _TestAppController();
    final container = ProviderContainer(
      overrides: [
        appControllerProvider.overrideWith(() => controller),
        authRepositoryProvider.overrideWithValue(_NoAccountAuthRepository()),
        otpAuthApiProvider.overrideWithValue(
          OtpAuthApi(
            baseUrl: 'https://otp.example',
            transport: _FakeOtpTransport(),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ChildVaccinationApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create parent account'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    expect(fields, findsNWidgets(6));
    await tester.enterText(fields.at(0), 'Test Parent');
    await tester.enterText(fields.at(1), 'parent@example.test');
    await tester.enterText(fields.at(2), 'test-pass-123');
    await tester.enterText(fields.at(3), 'test-pass-123');
    await tester.enterText(fields.at(4), '9876543210');
    await tester.enterText(fields.at(5), 'Test Child');

    await tester.ensureVisible(find.text('Select date'));
    await tester.tap(find.text('Select date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Gender'));
    await tester.tap(find.text('Gender'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Female').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Send OTP'));
    await tester.tap(find.text('Send OTP'));
    await tester.pumpAndSettle();
    final otpField = find.ancestor(
      of: find.text('Enter six-digit OTP'),
      matching: find.byType(TextFormField),
    );
    await tester.ensureVisible(otpField);
    await tester.enterText(otpField, '123456');
    await tester.ensureVisible(find.text('Verify OTP'));
    await tester.tap(find.text('Verify OTP'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(controller.registeredLanguage, 'en');

    expect(controller.registeredParentName, 'Test Parent');
    expect(controller.registeredPhone, '9876543210');
    expect(controller.registeredChildName, 'Test Child');
    expect(controller.registeredChildGender, 'female');
    expect(controller.registeredChildDob, isNotNull);
    expect(find.byType(ParentShell), findsOneWidget);
  });

  testWidgets('registration starts in the language chosen on welcome', (
    tester,
  ) async {
    final controller = _TestAppController();
    final container = ProviderContainer(
      overrides: [appControllerProvider.overrideWith(() => controller)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ChildVaccinationApp(),
      ),
    );
    await tester.pumpAndSettle();
    controller.setWelcomeLanguage('kn');
    await tester.pumpAndSettle();

    await tester.tap(find.text('ಪೋಷಕರ ಖಾತೆ ರಚಿಸಿ'));
    await tester.pumpAndSettle();
    expect(find.text('ಮಗುವಿನ ಹೆಸರು'), findsOneWidget);
    final languagePicker = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>).last,
    );
    expect(languagePicker.initialValue, 'kn');
  });

  testWidgets('parent login submits email and password', (tester) async {
    final controller = _TestAppController();
    final container = ProviderContainer(
      overrides: [appControllerProvider.overrideWith(() => controller)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const AuthFormScreen(role: UserRole.parent),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'parent@example.test');
    await tester.enterText(fields.at(1), 'parent-pass-123');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(controller.parentLoginEmail, 'parent@example.test');
    expect(controller.parentLoginPassword, 'parent-pass-123');
  });

  testWidgets('merchant login submits email and password', (tester) async {
    final controller = _TestAppController();
    final container = ProviderContainer(
      overrides: [appControllerProvider.overrideWith(() => controller)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: const AuthFormScreen(role: UserRole.merchant),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'merchant@example.test');
    await tester.enterText(fields.at(1), 'merchant-pass-123');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(controller.merchantLoginEmail, 'merchant@example.test');
    expect(controller.merchantLoginPassword, 'merchant-pass-123');
  });

  testWidgets('adding a child submits profile details', (tester) async {
    final controller = _TestAppController();
    final container = ProviderContainer(
      overrides: [appControllerProvider.overrideWith(() => controller)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const AddChildScreen(),
                  ),
                ),
                child: const Text('Open child form'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open child form'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).first, 'Test Child');
    await tester.ensureVisible(find.text('Select date'));
    await tester.tap(find.text('Select date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Gender'));
    await tester.tap(find.text('Gender'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Female').last);
    await tester.pumpAndSettle();

    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -700));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.byIcon(Icons.check_rounded));
    await tester.tap(find.byIcon(Icons.check_rounded));
    await tester.pumpAndSettle();

    expect(controller.addedChildName, 'Test Child');
    expect(controller.addedChildGender, 'female');
    expect(controller.addedChildDob, isNotNull);
  });

  testWidgets('marking a vaccine given submits its record details', (
    tester,
  ) async {
    final controller = _TestAppController();
    final container = ProviderContainer(
      overrides: [appControllerProvider.overrideWith(() => controller)],
    );
    addTearDown(container.dispose);

    const item = VaccinationItem(
      recordId: 'record-1',
      childId: 'child-1',
      vaccineId: 'bcg',
      scheduleId: 'uip',
      name: 'BCG',
      disease: 'Tuberculosis',
      protects: 'Severe forms of tuberculosis',
      notes: '',
      ageLabel: 'At birth',
      dueDate: '2026-01-01',
      status: 'upcoming',
      isOptional: false,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute<void>(
                    builder: (context) => Scaffold(
                      body: Center(
                        child: TextButton(
                          onPressed: () => Navigator.push<void>(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  const MarkVaccineGivenScreen(item: item),
                            ),
                          ),
                          child: const Text('Open dose form'),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text('Open child records'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open child records'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open dose form'));
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'City Clinic');
    await tester.enterText(fields.at(1), 'BATCH-42');
    for (var i = 0; i < 2; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -650));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Save vaccination record'));
    await tester.pumpAndSettle();

    expect(controller.givenRecordId, 'record-1');
    expect(controller.givenHospital, 'City Clinic');
    expect(controller.givenBatchNo, 'BATCH-42');
    expect(controller.givenDate, isNotNull);
  });

  testWidgets('the app root follows startup, sign-in, and sign-out state', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [appControllerProvider.overrideWith(_TestAppController.new)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const ChildVaccinationApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeScreen), findsOneWidget);

    (container.read(appControllerProvider.notifier) as _TestAppController)
        .showParentSession();
    await tester.pumpAndSettle();
    expect(find.byType(ParentShell), findsOneWidget);

    (container.read(appControllerProvider.notifier) as _TestAppController)
        .clearSession();
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeScreen), findsOneWidget);
  });
}

class _NoAccountAuthRepository extends AuthRepository {
  _NoAccountAuthRepository() : super(DatabaseHelper.instance);

  @override
  Future<bool> hasParentPhone(String phone) async => false;
}

class _FakeOtpTransport implements OtpHttpTransport {
  @override
  Future<Map<String, Object?>> post(Uri uri, Map<String, Object?> body) async {
    if (uri.path.endsWith('/send-registration-otp')) {
      return {
        'success': true,
        'verificationId': 'test-verification',
        'resendAfterSeconds': 60,
      };
    }
    if (uri.path.endsWith('/verify-registration-otp')) {
      return {
        'success': true,
        'registrationVerificationReference': 'test-registration-proof',
      };
    }
    return {'success': true};
  }
}

class _TestAppController extends AppController {
  String? registeredParentName;
  String? registeredPhone;
  String? registeredChildName;
  String? registeredChildGender;
  String? registeredLanguage;
  DateTime? registeredChildDob;
  String? parentLoginEmail;
  String? parentLoginPassword;
  String? merchantLoginEmail;
  String? merchantLoginPassword;
  String? addedChildName;
  String? addedChildGender;
  DateTime? addedChildDob;
  String? givenRecordId;
  String? givenHospital;
  String? givenBatchNo;
  DateTime? givenDate;

  @override
  AppState build() => const AppState();

  @override
  Future<void> initialize() async {
    state = const AppState(ready: true);
  }

  @override
  Future<void> parentLogin(String email, String password) async {
    parentLoginEmail = email;
    parentLoginPassword = password;
    state = AppState(
      ready: true,
      user: AppUser(
        id: 'test-parent',
        name: 'Test Parent',
        email: email,
        role: UserRole.parent,
      ),
    );
  }

  @override
  Future<void> merchantLogin(String email, String password) async {
    merchantLoginEmail = email;
    merchantLoginPassword = password;
    state = AppState(
      ready: true,
      user: AppUser(
        id: 'test-merchant',
        name: 'Test Merchant',
        email: email,
        role: UserRole.merchant,
      ),
    );
  }

  @override
  Future<void> registerParent({
    required String name,
    required String email,
    required String password,
    required String firstChildName,
    required DateTime firstChildDob,
    required String firstChildGender,
    required String phone,
    required String registrationVerificationReference,
    String language = 'en',
  }) async {
    registeredParentName = name;
    registeredPhone = phone;
    registeredChildName = firstChildName;
    registeredChildDob = firstChildDob;
    registeredChildGender = firstChildGender;
    registeredLanguage = language;
    state = AppState(
      ready: true,
      user: AppUser(
        id: 'test-parent',
        name: name,
        email: email,
        role: UserRole.parent,
      ),
    );
  }

  @override
  Future<void> addChild({
    required String name,
    required DateTime dob,
    required String gender,
    String? bloodGroup,
    String? notes,
    String? allergies,
    String? emergencyContact,
    String? emergencyPhone,
    String? doctorName,
    String? doctorContact,
  }) async {
    addedChildName = name;
    addedChildDob = dob;
    addedChildGender = gender;
  }

  @override
  Future<void> saveGiven({
    required VaccinationItem item,
    required DateTime givenDate,
    String hospital = '',
    String batchNo = '',
    String? photoPath,
  }) async {
    this.givenRecordId = item.recordId;
    this.givenDate = givenDate;
    givenHospital = hospital;
    givenBatchNo = batchNo;
  }

  void showParentSession() {
    state = AppState(
      ready: true,
      user: const AppUser(
        id: 'test-parent',
        name: 'Test Parent',
        email: 'parent@example.test',
        role: UserRole.parent,
      ),
    );
  }

  void clearSession() {
    state = const AppState(ready: true);
  }
}
