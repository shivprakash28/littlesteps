import 'package:child_vaccination_tracker/data/services/otp_auth_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Indian phone inputs normalize consistently and reject invalid values',
    () {
      expect(normalizeIndianPhone('9876543210'), '9876543210');
      expect(normalizeIndianPhone('+91 98765-43210'), '9876543210');
      expect(normalizeIndianPhone('09876543210'), '9876543210');
      expect(normalizeIndianPhone('1234567890'), isNull);
      expect(normalizeIndianPhone('987654321'), isNull);
    },
  );

  test(
    'registration send sends only normalized phone to the OTP backend',
    () async {
      final transport = _FakeTransport();
      final api = OtpAuthApi(
        baseUrl: 'https://otp.example/',
        transport: transport,
      );

      final challenge = await api.sendRegistrationOtp('+91 98765 43210');

      expect(challenge.verificationId, 'temporary-id');
      expect(challenge.resendAfterSeconds, 60);
      expect(
        transport.uri!.toString(),
        'https://otp.example/api/auth/send-registration-otp',
      );
      expect(transport.body, {'phone': '9876543210'});
      expect(transport.body!.keys, isNot(contains('authToken')));
      expect(transport.body!.keys, isNot(contains('customerId')));
    },
  );

  test('OTP backend URL must be HTTPS except for local development hosts', () async {
    final api = OtpAuthApi(
      baseUrl: 'http://otp.example',
      transport: _FakeTransport(),
    );
    await expectLater(
      api.sendResetOtp('9876543210'),
      throwsA(
        isA<OtpApiException>().having(
          (error) => error.code,
          'code',
          'otp_not_configured',
        ),
      ),
    );
    final local = _FakeTransport();
    final localApi = OtpAuthApi(baseUrl: 'http://127.0.0.1:8081', transport: local);
    await localApi.sendResetOtp('9876543210');
    expect(local.uri!.host, '127.0.0.1');
    final withCredentials = OtpAuthApi(
      baseUrl: 'https://user:pass@otp.example',
      transport: _FakeTransport(),
    );
    await expectLater(
      withCredentials.sendResetOtp('9876543210'),
      throwsA(
        isA<OtpApiException>().having(
          (error) => error.code,
          'code',
          'otp_not_configured',
        ),
      ),
    );
  });

  test(
    'missing backend configuration fails closed without a network request',
    () async {
      final transport = _FakeTransport();
      final api = OtpAuthApi(baseUrl: '', transport: transport);
      await expectLater(
        api.sendResetOtp('9876543210'),
        throwsA(
          isA<OtpApiException>().having(
            (error) => error.code,
            'code',
            'otp_not_configured',
          ),
        ),
      );
      expect(transport.uri, isNull);
    },
  );
}

class _FakeTransport implements OtpHttpTransport {
  Uri? uri;
  Map<String, Object?>? body;

  @override
  Future<Map<String, Object?>> post(Uri uri, Map<String, Object?> body) async {
    this.uri = uri;
    this.body = body;
    return {
      'success': true,
      'verificationId': 'temporary-id',
      'resendAfterSeconds': 60,
    };
  }
}
