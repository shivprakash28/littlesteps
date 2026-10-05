import 'package:child_vaccination_tracker/core/database/database_helper.dart';
import 'package:child_vaccination_tracker/data/repositories/auth_repository.dart';
import 'package:child_vaccination_tracker/data/services/otp_auth_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    'offline recovery uses a one-time code and replaces only password hash',
    () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final helper = DatabaseHelper.withDatabase(db);
      await _schema(db);
      final auth = AuthRepository(
        helper,
        otpAuthApi: OtpAuthApi(
          baseUrl: 'https://otp.example',
          transport: _TestOtpTransport(),
        ),
      );
      final user = await auth.registerParent(
        name: 'Test Parent',
        email: 'parent@example.test',
        password: 'old-password-1',
        phone: '9876543210',
        registrationVerificationReference: 'verified-proof',
      );
      await expectLater(
        auth.registerParent(
          name: 'Duplicate Email',
          email: 'PARENT@example.test',
          password: 'old-password-1',
          phone: '9876543222',
          registrationVerificationReference: 'verified-proof',
        ),
        throwsA(isA<AuthFailure>()),
      );
      await expectLater(
        auth.registerParent(
          name: 'Duplicate',
          email: 'other@example.test',
          password: 'old-password-1',
          phone: '987-654-3210',
          registrationVerificationReference: 'verified-proof',
        ),
        throwsA(isA<AuthFailure>()),
      );
      final code = await auth.createRecoveryCode(
        parentId: user.id,
        currentPassword: 'old-password-1',
      );
      final saved = (await db.query('account_recovery')).single;
      expect(saved['secret_hash'], isNot(code.replaceAll('-', '')));
      await auth.recoverParentPassword(
        email: user.email,
        recoveryCode: code,
        newPassword: 'new-password-1',
      );
      expect(
        (await auth.loginParent(user.email, 'new-password-1')).id,
        user.id,
      );
      await expectLater(
        auth.loginParent(user.email, 'old-password-1'),
        throwsA(isA<AuthFailure>()),
      );
      await expectLater(
        auth.recoverParentPassword(
          email: user.email,
          recoveryCode: code,
          newPassword: 'another-password',
        ),
        throwsA(isA<AuthFailure>()),
      );
      await db.close();
    },
  );

  test(
    'registration cannot create a local parent before backend phone verification',
    () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final helper = DatabaseHelper.withDatabase(db);
      await _schema(db);
      final auth = AuthRepository(
        helper,
        otpAuthApi: OtpAuthApi(
          baseUrl: 'https://otp.example',
          transport: _TestOtpTransport(),
        ),
      );
      await expectLater(
        auth.registerParent(
          name: 'Unverified',
          email: 'unverified@example.test',
          password: 'safe-password-1',
          phone: '9876543211',
          registrationVerificationReference: 'forged-proof',
        ),
        throwsA(isA<OtpApiException>()),
      );
      expect(await db.query('parents'), isEmpty);
      expect(await db.query('settings'), isEmpty);
      await db.close();
    },
  );

  test(
    'SMS password recovery changes only credentials and preserves local records',
    () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final helper = DatabaseHelper.withDatabase(db);
      await _schema(db);
      final auth = AuthRepository(
        helper,
        otpAuthApi: OtpAuthApi(
          baseUrl: 'https://otp.example',
          transport: _TestOtpTransport(),
        ),
      );
      final user = await auth.registerParent(
        name: 'Test Parent',
        email: 'parent@example.test',
        password: 'old-password-1',
        phone: '9876543210',
        registrationVerificationReference: 'verified-proof',
      );
      await db.execute(
        'CREATE TABLE children (id TEXT PRIMARY KEY, parent_id TEXT, name TEXT)',
      );
      await db.insert('children', {
        'id': 'child-1',
        'parent_id': user.id,
        'name': 'Child',
      });
      await db.execute(
        'CREATE TABLE vaccination_record (id TEXT PRIMARY KEY, child_id TEXT, status TEXT)',
      );
      await db.insert('vaccination_record', {
        'id': 'record-1',
        'child_id': 'child-1',
        'status': 'completed',
      });
      await auth.recoverParentPasswordByPhone(
        phone: '+91 98765 43210',
        resetVerificationReference: 'reset-proof',
        newPassword: 'new-password-1',
      );
      expect(
        (await auth.loginParent(user.email, 'new-password-1')).id,
        user.id,
      );
      await expectLater(
        auth.loginParent(user.email, 'old-password-1'),
        throwsA(isA<AuthFailure>()),
      );
      expect(await db.query('children'), hasLength(1));
      expect(await db.query('vaccination_record'), hasLength(1));
      expect(await db.query('settings'), hasLength(1));
      expect((await db.query('parents')).single['phone'], '+919876543210');
      await db.close();
    },
  );
}

Future<void> _schema(Database db) async {
  await db.execute('PRAGMA foreign_keys=ON');
  await db.execute(
    '''CREATE TABLE parents(id TEXT PRIMARY KEY,name TEXT NOT NULL,email TEXT NOT NULL COLLATE NOCASE UNIQUE,password_hash TEXT NOT NULL,password_salt TEXT NOT NULL,password_iterations INTEGER NOT NULL,phone TEXT,language TEXT NOT NULL,created_at TEXT NOT NULL,updated_at TEXT NOT NULL)''',
  );
  await db.execute(
    '''CREATE TABLE settings(id TEXT PRIMARY KEY,parent_id TEXT NOT NULL UNIQUE,language TEXT NOT NULL,schedule_id TEXT NOT NULL,reminder_3_days INTEGER NOT NULL DEFAULT 1,reminder_1_day INTEGER NOT NULL DEFAULT 1,reminder_due_day INTEGER NOT NULL DEFAULT 1,FOREIGN KEY(parent_id) REFERENCES parents(id))''',
  );
  await db.execute(
    '''CREATE TABLE account_recovery(parent_id TEXT PRIMARY KEY,secret_hash TEXT NOT NULL,secret_salt TEXT NOT NULL,iterations INTEGER NOT NULL,created_at TEXT NOT NULL,FOREIGN KEY(parent_id) REFERENCES parents(id) ON DELETE CASCADE)''',
  );
}

class _TestOtpTransport implements OtpHttpTransport {
  @override
  Future<Map<String, Object?>> post(Uri uri, Map<String, Object?> body) async {
    if (uri.path.endsWith('/complete-registration')) {
      if (body['registrationVerificationReference'] != 'verified-proof')
        throw const OtpApiException('phone_verification_required');
      return {'success': true};
    }
    if (uri.path.endsWith('/reset-password')) {
      if (body['resetVerificationReference'] != 'reset-proof')
        throw const OtpApiException('password_reset_verification_required');
      return {'success': true};
    }
    throw const OtpApiException('not_found');
  }
}
