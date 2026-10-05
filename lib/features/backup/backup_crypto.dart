import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Encrypts and authenticates an exported backup before it leaves the app.
/// The envelope contains no plaintext profile or vaccination data.
class BackupCrypto {
  static const format = 'littlesteps-encrypted-backup-v1';
  static const iterations = 250000;
  static const maxBackupBytes = 50 * 1024 * 1024;

  static final _cipher = AesGcm.with256bits();

  static Future<Uint8List> encrypt({
    required Map<String, Object?> payload,
    required String password,
  }) async {
    validatePassword(password);
    final plaintext = utf8.encode(jsonEncode(payload));
    // AES-GCM output is base64-wrapped in the envelope, so reject obviously
    // oversized payloads before spending time deriving the encryption key.
    if (plaintext.length > 36 * 1024 * 1024) {
      throw const FormatException(
        'Backup is larger than the supported 50 MB file limit.',
      );
    }
    final salt = List<int>.generate(
      16,
      (_) => math.Random.secure().nextInt(256),
    );
    final key = await _deriveKey(password, salt, iterations);
    final box = await _cipher.encrypt(plaintext, secretKey: key);
    final envelope = <String, Object?>{
      'format': format,
      'iterations': iterations,
      'salt': base64Encode(salt),
      'box': base64Encode(box.concatenation()),
    };
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(envelope)));
    if (bytes.length > maxBackupBytes) {
      throw const FormatException(
        'Backup is larger than the supported 50 MB file limit.',
      );
    }
    return bytes;
  }

  static Future<Map<String, Object?>> decrypt({
    required Uint8List bytes,
    required String password,
  }) async {
    validatePassword(password);
    if (bytes.length > maxBackupBytes) {
      throw const FormatException('Backup is larger than the supported limit.');
    }
    final envelope = _map(jsonDecode(utf8.decode(bytes)), 'backup envelope');
    if (envelope['format'] != format) {
      throw const FormatException('This backup format is not supported.');
    }
    final rounds = envelope['iterations'];
    if (rounds is! int || rounds < 100000 || rounds > 1000000) {
      throw const FormatException('Backup encryption settings are invalid.');
    }
    final salt = _decode(envelope['salt']);
    final packed = _decode(envelope['box']);
    final key = await _deriveKey(password, salt, rounds);
    late Map<String, Object?> payload;
    try {
      final box = SecretBox.fromConcatenation(
        packed,
        nonceLength: _cipher.nonceLength,
        macLength: _cipher.macAlgorithm.macLength,
      );
      payload = _map(
        jsonDecode(utf8.decode(await _cipher.decrypt(box, secretKey: key))),
        'backup contents',
      );
    } catch (_) {
      throw const FormatException(
        'The password is incorrect or the backup file is damaged.',
      );
    }
    if (payload['format'] != format) {
      throw const FormatException('Backup contents are invalid.');
    }
    return payload;
  }

  static void validatePassword(String password) {
    if (password.trim().length < 8) {
      throw ArgumentError('Use a backup password of at least 8 characters.');
    }
  }

  static Future<SecretKey> _deriveKey(
    String password,
    List<int> salt,
    int rounds,
  ) => Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: rounds,
    bits: 256,
  ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

  static Map<String, Object?> _map(Object? value, String label) {
    if (value is! Map) throw FormatException('Invalid $label.');
    final result = <String, Object?>{};
    value.forEach((key, item) => result[key.toString()] = item);
    return result;
  }

  static List<int> _decode(Object? value) {
    if (value is! String) {
      throw const FormatException('Backup encryption data is invalid.');
    }
    try {
      return base64Decode(value);
    } catch (_) {
      throw const FormatException('Backup encryption data is invalid.');
    }
  }
}
