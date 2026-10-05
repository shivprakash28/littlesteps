import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:child_vaccination_tracker/core/database/database_helper.dart';
import 'package:child_vaccination_tracker/features/backup/backup_crypto.dart';
import 'package:child_vaccination_tracker/features/backup/backup_service.dart';
import 'package:child_vaccination_tracker/data/repositories/vaccination_repository.dart';
import 'package:child_vaccination_tracker/features/schedule/schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test('encrypted backup restores vaccination card photo bytes', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final helper = DatabaseHelper.withDatabase(db);
    final schedule = VaccinationScheduleService();
    final repository = VaccinationRepository(helper, schedule);
    final root = await Directory.systemTemp.createTemp('little_steps_backup_');
    final cardDirectory = Directory(
      '${root.path}${Platform.pathSeparator}vaccination_cards',
    );
    await cardDirectory.create(recursive: true);
    final originalPhoto = File(
      '${cardDirectory.path}${Platform.pathSeparator}original.jpg',
    );
    final photoBytes = Uint8List.fromList([0xff, 0xd8, 0xff, 0x01, 0x02, 0x03]);
    await originalPhoto.writeAsBytes(photoBytes, flush: true);

    try {
      await _createMinimalSchema(db);
      await repository.seedVaccineMaster();
      await db.insert('parents', {
        'id': 'parent-1',
        'name': 'Test Parent',
        'email': 'backup.test@example.test',
        'password_hash': 'not-included',
        'password_salt': 'not-included',
        'password_iterations': 210000,
        'phone': '9876500000',
        'language': 'en',
        'created_at': '2025-01-01T00:00:00.000',
        'updated_at': '2025-01-01T00:00:00.000',
      });
      await db.insert('children', {
        'id': 'child-1',
        'parent_id': 'parent-1',
        'name': 'Test Child',
        'dob': '2025-01-01',
        'gender': 'female',
        'schedule_id': 'uip',
        'created_at': '2025-01-01T00:00:00.000',
        'updated_at': '2025-01-01T00:00:00.000',
      });
      await db.insert('vaccination_record', {
        'id': 'record-1',
        'child_id': 'child-1',
        'vaccine_id': 'uip_bcg_0',
        'schedule_id': 'uip',
        'due_date': '2025-01-01',
        'given_date': '2025-01-01',
        'status': 'completed',
        'hospital': 'Local clinic',
        'batch_no': 'B-123',
        'photo_path': originalPhoto.path,
        'created_at': '2025-01-01T00:00:00.000',
        'updated_at': '2025-01-01T00:00:00.000',
      });
      await db.insert('growth_measurement', {'id':'growth-1','child_id':'child-1','measured_at':'2025-02-01T00:00:00.000','height_cm':68.5,'weight_kg':7.2,'notes':'Checkup','created_at':'2025-02-01T00:00:00.000','updated_at':'2025-02-01T00:00:00.000'});
      await db.insert('settings', {
        'id': 'settings-1',
        'parent_id': 'parent-1',
        'language': 'en',
        'schedule_id': 'uip',
      });

      final service = BackupService(
        helper,
        schedule,
        documentsDirectory: () async => root,
      );
      final encrypted = await service.createBackup(
        parentId: 'parent-1',
        password: 'test-backup-password',
      );
      final payload = await BackupCrypto.decrypt(
        bytes: encrypted,
        password: 'test-backup-password',
      );
      final backedUpRecord =
          (payload['vaccinationRecords'] as List).single as Map;
      expect(base64Decode(backedUpRecord['photo_data'] as String), photoBytes);
      expect(backedUpRecord['photo_path'], isNull);
      expect(jsonEncode(payload), isNot(contains(root.path)));
      expect(jsonEncode(payload), isNot(contains('not-included')));
      expect(payload['growthMeasurements'], hasLength(1));

      // Merge keeps a different child already stored on this device while
      // treating an already-restored child and dose as an idempotent match.
      await db.insert('children', {
        'id': 'child-local',
        'parent_id': 'parent-1',
        'name': 'Local Child',
        'dob': '2024-05-01',
        'gender': 'male',
        'schedule_id': 'uip',
        'created_at': '2025-01-01T00:00:00.000',
        'updated_at': '2025-01-01T00:00:00.000',
      });
      await db.insert('vaccination_record', {
        'id': 'record-local',
        'child_id': 'child-local',
        'vaccine_id': 'uip_bcg_0',
        'schedule_id': 'uip',
        'due_date': '2024-05-01',
        'given_date': '2024-05-01',
        'status': 'completed',
        'created_at': '2025-01-01T00:00:00.000',
        'updated_at': '2025-01-01T00:00:00.000',
      });
      await service.restoreBackup(
        bytes: encrypted,
        parentId: 'parent-1',
        password: 'test-backup-password',
      );
      expect(await db.query('children'), hasLength(2));
      expect(await db.query('vaccination_record'), hasLength(2));
      expect(await db.query('growth_measurement'), hasLength(1));
      expect(
        (await db.query(
          'vaccination_record',
          where: 'id=?',
          whereArgs: ['record-1'],
        )).single['photo_path'],
        originalPhoto.path,
      );

      await service.restoreBackup(
        bytes: encrypted,
        parentId: 'parent-1',
        password: 'test-backup-password',
        replaceExisting: true,
      );

      final restored = (await db.query('vaccination_record')).single;
      final restoredPath = restored['photo_path'] as String;
      expect(restoredPath, isNot(originalPhoto.path));
      expect(await File(restoredPath).readAsBytes(), photoBytes);
      expect((await db.query('growth_measurement')).single['height_cm'], 68.5);
      expect(await originalPhoto.exists(), isFalse);
    } finally {
      await db.close();
      await root.delete(recursive: true);
    }
  });

  test(
    'a dose in its recommended age window stays upcoming in SQLite',
    () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      try {
        await _createMinimalSchema(db);
        final helper = DatabaseHelper.withDatabase(db);
        final schedule = VaccinationScheduleService();
        final repository = VaccinationRepository(helper, schedule);
        await repository.seedVaccineMaster();
        await db.insert('parents', {
          'id': 'parent-window',
          'name': 'Window Test',
          'email': 'window.test@example.test',
          'password_hash': 'test-hash',
          'password_salt': 'test-salt',
          'password_iterations': 210000,
          'language': 'en',
          'created_at': '2025-01-01T00:00:00.000',
          'updated_at': '2025-01-01T00:00:00.000',
        });

        final today = DateTime.now();
        final todayDate = DateTime(today.year, today.month, today.day);
        final child = await repository.addChild(
          parentId: 'parent-window',
          name: 'Age Window Child',
          dob: todayDate.subtract(const Duration(days: 300)),
          gender: 'female',
          scheduleId: 'uip',
        );
        final doses = await repository.vaccinationsForChild(
          child.id,
          parentId: 'parent-window',
        );
        final mr1 = doses.singleWhere((dose) => dose.name == 'MR-1');

        expect(DateTime.parse(mr1.dueDate).isBefore(todayDate), isTrue);
        expect(mr1.status, 'upcoming');
      } finally {
        await db.close();
      }
    },
  );
}

Future<void> _createMinimalSchema(Database db) async {
  await db.execute('PRAGMA foreign_keys = ON');
  await db.execute('''CREATE TABLE parents (
    id TEXT PRIMARY KEY, name TEXT NOT NULL, email TEXT NOT NULL,
    password_hash TEXT NOT NULL, password_salt TEXT NOT NULL,
    password_iterations INTEGER NOT NULL, phone TEXT, language TEXT NOT NULL,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL
  )''');
  await db.execute('''CREATE TABLE children (
    id TEXT PRIMARY KEY, parent_id TEXT NOT NULL, name TEXT NOT NULL,
    dob TEXT NOT NULL, gender TEXT NOT NULL, schedule_id TEXT NOT NULL,
    blood_group TEXT, notes TEXT, allergies TEXT, doctor_name TEXT,
    doctor_contact TEXT, emergency_contact TEXT, emergency_phone TEXT,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
    FOREIGN KEY(parent_id) REFERENCES parents(id) ON DELETE CASCADE
  )''');
  await db.execute('''CREATE TABLE vaccine_master (
    id TEXT PRIMARY KEY, schedule_id TEXT NOT NULL, name TEXT NOT NULL,
    short_name TEXT NOT NULL, disease TEXT NOT NULL, dose_number INTEGER NOT NULL,
    age_type TEXT NOT NULL, due_offset INTEGER NOT NULL, age_label TEXT NOT NULL,
    protects TEXT NOT NULL, side_effects TEXT NOT NULL DEFAULT '',
    notes TEXT NOT NULL DEFAULT '', source TEXT NOT NULL DEFAULT '',
    is_optional INTEGER NOT NULL DEFAULT 0, applicability TEXT NOT NULL DEFAULT '',
    minimum_interval_days INTEGER NOT NULL DEFAULT 0, minimum_age_type TEXT,
    minimum_age_offset INTEGER, maximum_age_type TEXT, maximum_age_offset INTEGER
  )''');
  await db.execute('''CREATE TABLE vaccination_record (
    id TEXT PRIMARY KEY, child_id TEXT NOT NULL, vaccine_id TEXT NOT NULL,
    schedule_id TEXT NOT NULL, due_date TEXT NOT NULL, given_date TEXT,
    status TEXT NOT NULL, hospital TEXT, batch_no TEXT, photo_path TEXT,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
    UNIQUE(child_id, vaccine_id),
    FOREIGN KEY(child_id) REFERENCES children(id) ON DELETE CASCADE,
    FOREIGN KEY(vaccine_id) REFERENCES vaccine_master(id)
  )''');
  await db.execute('''CREATE TABLE reminder (
    id TEXT PRIMARY KEY, vaccination_record_id TEXT NOT NULL,
    reminder_date TEXT NOT NULL, reminder_type TEXT NOT NULL,
    is_sent INTEGER NOT NULL DEFAULT 0,
    FOREIGN KEY(vaccination_record_id) REFERENCES vaccination_record(id) ON DELETE CASCADE
  )''');
  await db.execute('''CREATE TABLE settings (
    id TEXT PRIMARY KEY, parent_id TEXT NOT NULL UNIQUE, language TEXT NOT NULL,
    schedule_id TEXT NOT NULL, reminder_3_days INTEGER NOT NULL DEFAULT 1,
    reminder_1_day INTEGER NOT NULL DEFAULT 1, reminder_due_day INTEGER NOT NULL DEFAULT 1,
    dark_mode INTEGER NOT NULL DEFAULT 0, large_text INTEGER NOT NULL DEFAULT 0,
    theme_mode TEXT NOT NULL DEFAULT 'light',
    FOREIGN KEY(parent_id) REFERENCES parents(id) ON DELETE CASCADE
  )''');
  await db.execute('''CREATE TABLE growth_measurement (
    id TEXT PRIMARY KEY, child_id TEXT NOT NULL, measured_at TEXT NOT NULL, height_cm REAL NOT NULL,
    weight_kg REAL NOT NULL, notes TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
    FOREIGN KEY(child_id) REFERENCES children(id) ON DELETE CASCADE
  )''');
}
