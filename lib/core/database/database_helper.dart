import 'package:sqflite/sqflite.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

class DatabaseHelper {
  DatabaseHelper._();
  DatabaseHelper.withDatabase(Database database) : _database = database;
  static final DatabaseHelper instance = DatabaseHelper._();
  Database? _database;
  Future<Database> get database async => _database ??= await _open();

  Future<Database> _open() async {
    final path = p.join(
      await getDatabasesPath(),
      'child_vaccination_tracker.db',
    );
    return openDatabase(
      path,
      version: 5,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _create,
      onUpgrade: upgrade,
    );
  }

  Future<void> _create(Database db, int version) async {
    await db.execute('''CREATE TABLE parents (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, email TEXT NOT NULL COLLATE NOCASE UNIQUE,
      password_hash TEXT NOT NULL, password_salt TEXT NOT NULL, password_iterations INTEGER NOT NULL,
      phone TEXT, language TEXT NOT NULL DEFAULT 'en', created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    )''');
    await db.execute('''CREATE TABLE merchant_account (
      id TEXT PRIMARY KEY, email TEXT NOT NULL COLLATE NOCASE UNIQUE, password_hash TEXT NOT NULL,
      password_salt TEXT NOT NULL, password_iterations INTEGER NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    )''');
    await db.execute('''CREATE TABLE children (
      id TEXT PRIMARY KEY, parent_id TEXT NOT NULL, name TEXT NOT NULL, dob TEXT NOT NULL,
      gender TEXT NOT NULL CHECK(gender IN ('male','female','other')), schedule_id TEXT NOT NULL DEFAULT 'uip',
      blood_group TEXT, notes TEXT, allergies TEXT, doctor_name TEXT, doctor_contact TEXT,
      emergency_contact TEXT, emergency_phone TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      FOREIGN KEY(parent_id) REFERENCES parents(id) ON DELETE CASCADE
    )''');
    await db.execute('''CREATE TABLE vaccine_master (
      id TEXT PRIMARY KEY, schedule_id TEXT NOT NULL, name TEXT NOT NULL, short_name TEXT NOT NULL,
      disease TEXT NOT NULL, dose_number INTEGER NOT NULL, age_type TEXT NOT NULL, due_offset INTEGER NOT NULL,
      age_label TEXT NOT NULL, protects TEXT NOT NULL, side_effects TEXT NOT NULL DEFAULT '', notes TEXT NOT NULL DEFAULT '',
      source TEXT NOT NULL DEFAULT '', is_optional INTEGER NOT NULL DEFAULT 0, applicability TEXT NOT NULL DEFAULT '',
      minimum_interval_days INTEGER NOT NULL DEFAULT 0, minimum_age_type TEXT, minimum_age_offset INTEGER,
      maximum_age_type TEXT, maximum_age_offset INTEGER
    )''');
    await db.execute('''CREATE TABLE vaccination_record (
      id TEXT PRIMARY KEY, child_id TEXT NOT NULL, vaccine_id TEXT NOT NULL, schedule_id TEXT NOT NULL,
      due_date TEXT NOT NULL, given_date TEXT, status TEXT NOT NULL CHECK(status IN ('upcoming','overdue','completed')),
      hospital TEXT, batch_no TEXT, photo_path TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      FOREIGN KEY(child_id) REFERENCES children(id) ON DELETE CASCADE,
      FOREIGN KEY(vaccine_id) REFERENCES vaccine_master(id), UNIQUE(child_id,vaccine_id)
    )''');
    await db.execute('''CREATE TABLE reminder (
      id TEXT PRIMARY KEY, vaccination_record_id TEXT NOT NULL, reminder_date TEXT NOT NULL,
      reminder_type TEXT NOT NULL CHECK(reminder_type IN ('3_days','1_day','due_day')), is_sent INTEGER NOT NULL DEFAULT 0,
      FOREIGN KEY(vaccination_record_id) REFERENCES vaccination_record(id) ON DELETE CASCADE,
      UNIQUE(vaccination_record_id,reminder_type)
    )''');
    await db.execute('''CREATE TABLE settings (
      id TEXT PRIMARY KEY, parent_id TEXT NOT NULL UNIQUE, language TEXT NOT NULL DEFAULT 'en',
      schedule_id TEXT NOT NULL DEFAULT 'uip', reminder_3_days INTEGER NOT NULL DEFAULT 1,
      reminder_1_day INTEGER NOT NULL DEFAULT 1, reminder_due_day INTEGER NOT NULL DEFAULT 1,
      dark_mode INTEGER NOT NULL DEFAULT 0, large_text INTEGER NOT NULL DEFAULT 0,
      theme_mode TEXT NOT NULL DEFAULT 'light',
      FOREIGN KEY(parent_id) REFERENCES parents(id) ON DELETE CASCADE
    )''');
    await _createGrowthTables(db);
    await db.execute('''CREATE TABLE account_recovery (
      parent_id TEXT PRIMARY KEY, secret_hash TEXT NOT NULL, secret_salt TEXT NOT NULL,
      iterations INTEGER NOT NULL, created_at TEXT NOT NULL,
      FOREIGN KEY(parent_id) REFERENCES parents(id) ON DELETE CASCADE
    )''');
    await db.execute('CREATE INDEX idx_children_parent ON children(parent_id)');
    await db.execute(
      'CREATE INDEX idx_vaccine_schedule ON vaccine_master(schedule_id)',
    );
    await db.execute(
      'CREATE INDEX idx_record_child ON vaccination_record(child_id)',
    );
    await db.execute(
      'CREATE INDEX idx_record_vaccine ON vaccination_record(vaccine_id)',
    );
    await db.execute(
      'CREATE INDEX idx_record_due ON vaccination_record(due_date)',
    );
    await db.execute(
      'CREATE INDEX idx_record_status ON vaccination_record(status)',
    );
    await db.execute(
      'CREATE INDEX idx_reminder_date ON reminder(reminder_date,is_sent)',
    );
  }

  @visibleForTesting
  Future<void> upgrade(Database db, int oldVersion, int newVersion) async {
    // Keep migrations additive. Each schema version is migrated in order.
    if (oldVersion < 2) {
      for (final column in [
        'allergies TEXT',
        'doctor_name TEXT',
        'doctor_contact TEXT',
        'emergency_contact TEXT',
        'emergency_phone TEXT',
      ]) {
        await db.execute('ALTER TABLE children ADD COLUMN $column');
      }
      await db.execute(
        'ALTER TABLE settings ADD COLUMN dark_mode INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute(
        'ALTER TABLE settings ADD COLUMN large_text INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 3) {
      await db.execute(
        'ALTER TABLE vaccine_master ADD COLUMN minimum_age_type TEXT',
      );
      await db.execute(
        'ALTER TABLE vaccine_master ADD COLUMN minimum_age_offset INTEGER',
      );
      await db.execute(
        'ALTER TABLE vaccine_master ADD COLUMN maximum_age_type TEXT',
      );
      await db.execute(
        'ALTER TABLE vaccine_master ADD COLUMN maximum_age_offset INTEGER',
      );
    }
    if (oldVersion < 4) {
      await db.execute(
        "ALTER TABLE settings ADD COLUMN theme_mode TEXT NOT NULL DEFAULT 'light'",
      );
      await db.execute(
        "UPDATE settings SET theme_mode = CASE WHEN dark_mode=1 THEN 'dark' ELSE 'light' END",
      );
    }
    if (oldVersion < 5) {
      await _createGrowthTables(db);
      await db.execute('''CREATE TABLE account_recovery (
        parent_id TEXT PRIMARY KEY, secret_hash TEXT NOT NULL, secret_salt TEXT NOT NULL,
        iterations INTEGER NOT NULL, created_at TEXT NOT NULL,
        FOREIGN KEY(parent_id) REFERENCES parents(id) ON DELETE CASCADE
      )''');
    }
  }

  Future<void> _createGrowthTables(DatabaseExecutor db) async => db.execute('''
    CREATE TABLE growth_measurement (
      id TEXT PRIMARY KEY, child_id TEXT NOT NULL, measured_at TEXT NOT NULL,
      height_cm REAL NOT NULL, weight_kg REAL NOT NULL, notes TEXT,
      created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
      FOREIGN KEY(child_id) REFERENCES children(id) ON DELETE CASCADE
    )
  ''');
}
