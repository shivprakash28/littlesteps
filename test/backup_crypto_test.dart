import 'dart:convert';
import 'dart:typed_data';

import 'package:child_vaccination_tracker/features/backup/backup_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('encrypted backup format', () {
    const password = 'test-backup-password';
    const payload = <String, Object?>{
      'format': BackupCrypto.format,
      'parent': {'name': 'Sensitive Parent'},
      'children': [
        {'name': 'Sensitive Child', 'dob': '2024-03-12'},
      ],
      'vaccinationRecords': [
        {'photo_extension': '.jpg', 'photo_data': 'AQIDBAUGBwg='},
      ],
    };

    test(
      'round-trips data without exposing plaintext in the envelope',
      () async {
        final bytes = await BackupCrypto.encrypt(
          payload: payload,
          password: password,
        );

        expect(utf8.decode(bytes), isNot(contains('Sensitive Parent')));
        expect(utf8.decode(bytes), isNot(contains('Sensitive Child')));
        expect(utf8.decode(bytes), isNot(contains('AQIDBAUGBwg=')));
        expect(
          await BackupCrypto.decrypt(bytes: bytes, password: password),
          payload,
        );
      },
    );

    test('uses a fresh random salt for each backup', () async {
      final first = await BackupCrypto.encrypt(
        payload: payload,
        password: password,
      );
      final second = await BackupCrypto.encrypt(
        payload: payload,
        password: password,
      );

      expect(first, isNot(equals(second)));
      expect(
        jsonDecode(utf8.decode(first))['salt'],
        isNot(jsonDecode(utf8.decode(second))['salt']),
      );
    });

    test('rejects an incorrect password', () async {
      final bytes = await BackupCrypto.encrypt(
        payload: payload,
        password: password,
      );

      await expectLater(
        BackupCrypto.decrypt(bytes: bytes, password: 'different-password'),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('password is incorrect'),
          ),
        ),
      );
    });

    test('rejects tampered ciphertext', () async {
      final bytes = await BackupCrypto.encrypt(
        payload: payload,
        password: password,
      );
      final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final box = base64Decode(envelope['box'] as String);
      box[0] ^= 0xff;
      envelope['box'] = base64Encode(box);
      final tampered = Uint8List.fromList(utf8.encode(jsonEncode(envelope)));

      await expectLater(
        BackupCrypto.decrypt(bytes: tampered, password: password),
        throwsA(isA<FormatException>()),
      );
    });

    test(
      'rejects unsupported derivation work factors before decrypting',
      () async {
        final bytes = await BackupCrypto.encrypt(
          payload: payload,
          password: password,
        );
        final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        envelope['iterations'] = 1000001;
        final invalid = Uint8List.fromList(utf8.encode(jsonEncode(envelope)));

        await expectLater(
          BackupCrypto.decrypt(bytes: invalid, password: password),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('encryption settings'),
            ),
          ),
        );
      },
    );
  });
}
