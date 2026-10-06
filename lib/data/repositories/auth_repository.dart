import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/database_helper.dart';
import '../services/otp_auth_api.dart';
import '../models/models.dart';

class AuthFailure implements Exception {
  AuthFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

class AuthRepository {
  AuthRepository(
    this._db, {
    FlutterSecureStorage? secureStorage,
    OtpAuthApi? otpAuthApi,
  }) : _secure = secureStorage ?? FlutterSecureStorage(),
       _otp = otpAuthApi ?? OtpAuthApi.fromEnvironment();
  final DatabaseHelper _db;
  final FlutterSecureStorage _secure;
  final OtpAuthApi _otp;
  static const _sessionKey = 'active_session_v1';
  static const _legacyParentApiTokenKey = 'central_parent_session_v1';
  static const _parentApiTokenPrefix = 'central_parent_session_v1:';
  static const _adminApiTokenKey = 'central_admin_session_v1';
  static const _iterations = 210000;
  static final _algorithm = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _iterations,
    bits: 256,
  );
  final _uuid = const Uuid();

  Future<void> ensureMerchantSeed() async {
    final db = await _db.database;
    if ((await db.query('merchant_account', limit: 1)).isNotEmpty) return;
    const configuredPassword = String.fromEnvironment('MERCHANT_INIT_PASSWORD');
    const configuredHash = String.fromEnvironment(
      'MERCHANT_INIT_PASSWORD_HASH',
    );
    const configuredSalt = String.fromEnvironment(
      'MERCHANT_INIT_PASSWORD_SALT',
    );
    late final String passwordHash;
    late final String passwordSalt;
    if (configuredPassword.isNotEmpty) {
      final credentials = await _hashPassword(configuredPassword);
      passwordHash = credentials.hash;
      passwordSalt = credentials.salt;
    } else if (configuredHash.isNotEmpty && configuredSalt.isNotEmpty) {
      try {
        if (base64Decode(configuredHash).length != 32 ||
            base64Decode(configuredSalt).length != 16) {
          return;
        }
      } on FormatException {
        return;
      }
      passwordHash = configuredHash;
      passwordSalt = configuredSalt;
    } else {
      return;
    }
    final now = DateTime.now().toIso8601String();
    await db.insert('merchant_account', {
      'id': 'merchant-local',
      'email': 'merchant@vaxtrack.local',
      'password_hash': passwordHash,
      'password_salt': passwordSalt,
      'password_iterations': _iterations,
      'created_at': now,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<AppUser> registerParent({
    required String name,
    required String email,
    required String password,
    required String phone,
    required String registrationVerificationReference,
    String language = 'en',
  }) async {
    final db = await _db.database;
    final normalized = email.trim().toLowerCase();
    if (name.trim().isEmpty) throw AuthFailure('Please enter your name.');
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(normalized))
      throw AuthFailure('Please enter a valid email.');
    if (password.length < 8)
      throw AuthFailure('Use a password with at least 8 characters.');
    final credentials = await _hashPassword(password);
    final normalizedPhoneDigits = normalizeIndianPhone(phone);
    if (normalizedPhoneDigits == null) {
      throw AuthFailure('Please enter a valid Indian mobile number.');
    }
    final normalizedPhone = '+91$normalizedPhoneDigits';
    final now = DateTime.now().toIso8601String();
    final id = _uuid.v4();
    try {
      await db.transaction((txn) async {
        if (normalizedPhone.isNotEmpty) {
          final phoneMatch = await txn.query('parents', columns: ['phone']);
          if (phoneMatch.any(
            (r) =>
                normalizeIndianPhone(r['phone'] as String? ?? '') ==
                normalizedPhoneDigits,
          )) {
            throw AuthFailure(
              'An account with that phone number already exists.',
            );
          }
        }
        await txn.insert('parents', {
          'id': id,
          'name': name.trim(),
          'email': normalized,
          'password_hash': credentials.hash,
          'password_salt': credentials.salt,
          'password_iterations': _iterations,
          'phone': phone.trim(),
          'language': language,
          'created_at': now,
          'updated_at': now,
        });
        await txn.insert('settings', {
          'id': _uuid.v4(),
          'parent_id': id,
          'language': language,
          'schedule_id': 'uip',
          'reminder_3_days': 1,
          'reminder_1_day': 1,
          'reminder_due_day': 1,
        });
        final apiToken = await _otp.completeRegistration(
          phone: normalizedPhoneDigits,
          registrationVerificationReference: registrationVerificationReference,
          parentId: id,
          name: name,
          email: normalized,
        );
        if (apiToken != null && apiToken.isNotEmpty) {
          await _secure.write(key: _parentApiTokenKeyFor(id), value: apiToken);
        }
      });
    } on AuthFailure {
      rethrow;
    } on DatabaseException catch (e) {
      if (e.isUniqueConstraintError())
        throw AuthFailure('An account with that email already exists.');
      rethrow;
    }
    return AppUser(
      id: id,
      name: name.trim(),
      email: normalized,
      phone: normalizedPhone,
      role: UserRole.parent,
      language: language,
    );
  }

  Future<bool> hasParentPhone(String phone) async {
    final normalized = normalizeIndianPhone(phone);
    if (normalized == null) return false;
    final db = await _db.database;
    final rows = await db.query('parents', columns: ['phone']);
    return rows.any(
      (row) =>
          normalizeIndianPhone(row['phone'] as String? ?? '') == normalized,
    );
  }

  Future<void> recoverParentPasswordByPhone({
    required String phone,
    required String resetVerificationReference,
    required String newPassword,
  }) async {
    if (newPassword.length < 8) {
      throw AuthFailure('Use a password with at least 8 characters.');
    }
    final normalized = normalizeIndianPhone(phone);
    if (normalized == null) throw AuthFailure('Enter a valid phone number.');
    final db = await _db.database;
    final rows = await db.query('parents', columns: ['id', 'phone']);
    final matches = rows.where(
      (row) =>
          normalizeIndianPhone(row['phone'] as String? ?? '') == normalized,
    );
    if (matches.isEmpty) {
      throw AuthFailure('If the number is registered, an OTP can be sent.');
    }
    final parentId = matches.first['id'] as String;
    await _otp.authorizePasswordReset(
      phone: normalized,
      resetVerificationReference: resetVerificationReference,
    );
    final credential = await _hashPassword(newPassword);
    await db.transaction((txn) async {
      await txn.update(
        'parents',
        {
          'phone': '+91$normalized',
          'password_hash': credential.hash,
          'password_salt': credential.salt,
          'password_iterations': _iterations,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id=?',
        whereArgs: [parentId],
      );
      await txn.delete(
        'account_recovery',
        where: 'parent_id=?',
        whereArgs: [parentId],
      );
    });
  }

  Future<String> createRecoveryCode({
    required String parentId,
    required String currentPassword,
  }) async {
    final db = await _db.database;
    final rows = await db.query(
      'parents',
      where: 'id=?',
      whereArgs: [parentId],
      limit: 1,
    );
    if (rows.isEmpty || !await _verifyPassword(currentPassword, rows.first)) {
      throw AuthFailure(
        'Enter your current password to set up account recovery.',
      );
    }
    final random = Random.secure();
    final bytes = List<int>.generate(20, (_) => random.nextInt(256));
    final raw = base64UrlEncode(bytes).replaceAll('=', '').toUpperCase();
    final code = raw
        .replaceAllMapped(RegExp(r'.{4}'), (m) => '${m[0]}-')
        .replaceAll(RegExp(r'-$'), '');
    final credential = await _hashPassword(code.replaceAll('-', ''));
    await db.insert('account_recovery', {
      'parent_id': parentId,
      'secret_hash': credential.hash,
      'secret_salt': credential.salt,
      'iterations': _iterations,
      'created_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return code;
  }

  Future<void> recoverParentPassword({
    required String email,
    required String recoveryCode,
    required String newPassword,
  }) async {
    if (newPassword.length < 8)
      throw AuthFailure('Use a password with at least 8 characters.');
    final db = await _db.database;
    final rows = await db.rawQuery(
      '''SELECT p.id,r.secret_hash AS password_hash,r.secret_salt AS password_salt,r.iterations AS password_iterations
      FROM parents p JOIN account_recovery r ON r.parent_id=p.id WHERE p.email=? COLLATE NOCASE''',
      [email.trim()],
    );
    if (rows.isEmpty ||
        !await _verifyPassword(
          recoveryCode.replaceAll('-', '').trim().toUpperCase(),
          rows.first,
        )) {
      throw AuthFailure('Email or recovery code is incorrect.');
    }
    final credential = await _hashPassword(newPassword);
    await db.transaction((txn) async {
      await txn.update(
        'parents',
        {
          'password_hash': credential.hash,
          'password_salt': credential.salt,
          'password_iterations': _iterations,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id=?',
        whereArgs: [rows.first['id']],
      );
      await txn.delete(
        'account_recovery',
        where: 'parent_id=?',
        whereArgs: [rows.first['id']],
      );
    });
  }

  Future<AppUser> loginParent(String email, String password) async {
    final db = await _db.database;
    final rows = await db.query(
      'parents',
      where: 'email = ?',
      whereArgs: [email.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) throw AuthFailure('Email or password is incorrect.');
    final row = rows.first;
    if (!await _verifyPassword(password, row))
      throw AuthFailure('Email or password is incorrect.');
    return AppUser(
      id: row['id'] as String,
      name: row['name'] as String,
      email: row['email'] as String,
      phone: (row['phone'] as String?) ?? '',
      language: row['language'] as String,
      role: UserRole.parent,
    );
  }

  Future<AppUser> loginMerchant(String email, String password) async {
    try {
      final token = await _otp.adminLogin(email, password);
      await _secure.write(key: _adminApiTokenKey, value: token);
      return AppUser(
        id: 'central-admin',
        name: 'Admin',
        email: email.trim().toLowerCase(),
        role: UserRole.merchant,
      );
    } on OtpApiException catch (e) {
      if (e.code != 'otp_not_configured' && e.code != 'network_error') {
        throw AuthFailure(
          e.code == 'invalid_credentials'
              ? 'Email or password is incorrect.'
              : e.code,
        );
      }
    }
    final db = await _db.database;
    final rows = await db.query(
      'merchant_account',
      where: 'email = ?',
      whereArgs: [email.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) throw AuthFailure('Admin sign-in is not configured.');
    final row = rows.first;
    if (!await _verifyPassword(password, row))
      throw AuthFailure('Email or password is incorrect.');
    return AppUser(
      id: row['id'] as String,
      name: 'Merchant',
      email: row['email'] as String,
      role: UserRole.merchant,
    );
  }

  Future<void> saveSession(AppUser user) async => _secure.write(
    key: _sessionKey,
    value: jsonEncode({
      'id': user.id,
      'name': user.name,
      'email': user.email,
      'role': user.role.name,
      'phone': user.phone,
      'language': user.language,
    }),
  );
  Future<AppUser?> restoreSession() async {
    final raw = await _secure.read(key: _sessionKey);
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final role = UserRole.values.byName(m['role'] as String);
      if (role == UserRole.merchant &&
          m['id'] == 'central-admin' &&
          await _secure.read(key: _adminApiTokenKey) != null) {
        return AppUser(
          id: 'central-admin',
          name: 'Admin',
          email: m['email'] as String,
          role: role,
        );
      }
      final db = await _db.database;
      final table = role == UserRole.parent ? 'parents' : 'merchant_account';
      final rows = await db.query(
        table,
        where: 'id = ?',
        whereArgs: [m['id']],
        limit: 1,
      );
      if (rows.isEmpty) {
        await signOut();
        return null;
      }
      final row = rows.first;
      return AppUser(
        id: row['id'] as String,
        name: role == UserRole.parent ? row['name'] as String : 'Merchant',
        email: row['email'] as String,
        role: role,
        phone: (row['phone'] as String?) ?? '',
        language: (row['language'] as String?) ?? 'en',
      );
    } catch (_) {
      await signOut();
      return null;
    }
  }

  String _parentApiTokenKeyFor(String parentId) =>
      '$_parentApiTokenPrefix$parentId';

  Future<String?> centralParentToken(String parentId) async {
    final key = _parentApiTokenKeyFor(parentId);
    final saved = await _secure.read(key: key);
    if (saved != null && saved.isNotEmpty) return saved;

    // Migrate the prior single-token format only when the current saved parent
    // session identifies the owner. This prevents one parent's token from being
    // used to sync another parent's local records.
    final legacy = await _secure.read(key: _legacyParentApiTokenKey);
    if (legacy == null || legacy.isEmpty) return null;
    final rawSession = await _secure.read(key: _sessionKey);
    if (rawSession == null) return null;
    try {
      final session = jsonDecode(rawSession) as Map<String, dynamic>;
      if (session['role'] != UserRole.parent.name ||
          session['id'] != parentId) {
        return null;
      }
      await _secure.write(key: key, value: legacy);
      await _secure.delete(key: _legacyParentApiTokenKey);
      return legacy;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<String?> centralAdminToken() => _secure.read(key: _adminApiTokenKey);

  Future<void> signOut() async {
    final rawSession = await _secure.read(key: _sessionKey);
    if (rawSession != null) {
      try {
        final session = jsonDecode(rawSession) as Map<String, dynamic>;
        if (session['role'] == UserRole.parent.name &&
            session['id'] is String) {
          await centralParentToken(session['id'] as String);
        }
      } on FormatException {
        // A malformed session is cleared below; do not migrate an unowned token.
      } on TypeError {
        // A malformed session is cleared below; do not migrate an unowned token.
      }
    }
    await _secure.delete(key: _sessionKey);
    await _secure.delete(key: _adminApiTokenKey);
  }

  Future<({String hash, String salt})> _hashPassword(String password) async {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final key = await _algorithm.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    return (
      hash: base64Encode(await key.extractBytes()),
      salt: base64Encode(salt),
    );
  }

  Future<bool> _verifyPassword(
    String password,
    Map<String, Object?> row,
  ) async {
    try {
      final salt = base64Decode(row['password_salt'] as String);
      final hash = base64Decode(row['password_hash'] as String);
      final iterations = row['password_iterations'] as int;
      final key = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: iterations,
        bits: hash.length * 8,
      ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
      final candidate = await key.extractBytes();
      if (candidate.length != hash.length) return false;
      var diff = 0;
      for (var i = 0; i < hash.length; i++) {
        diff |= hash[i] ^ candidate[i];
      }
      return diff == 0;
    } catch (_) {
      return false;
    }
  }
}
