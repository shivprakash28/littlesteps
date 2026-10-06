import 'package:child_vaccination_tracker/core/database/database_helper.dart';
import 'package:child_vaccination_tracker/data/repositories/vaccination_repository.dart';
import 'package:child_vaccination_tracker/data/services/central_sync_service.dart';
import 'package:child_vaccination_tracker/features/schedule/schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'two children keep separate schedules and parent access is isolated',
    () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await _schema(db);
      for (final id in ['parent-a', 'parent-b']) {
        await db.insert('parents', {
          'id': id,
          'name': id,
          'email': '$id@example.test',
          'password_hash': 'hash',
          'password_salt': 'salt',
          'password_iterations': 1000,
          'phone': id == 'parent-a' ? '9000000001' : '9000000002',
          'language': 'en',
          'created_at': '2026-01-01',
          'updated_at': '2026-01-01',
        });
      }
      final repo = VaccinationRepository(
        DatabaseHelper.withDatabase(db),
        VaccinationScheduleService(),
      );
      try {
        await repo.seedVaccineMaster();
        final first = await repo.addChild(
          parentId: 'parent-a',
          name: 'Child One',
          dob: DateTime(2024, 1, 1),
          gender: 'female',
          scheduleId: 'uip',
        );
        final otherParentChild = await repo.addChild(
          parentId: 'parent-b',
          name: 'Private Child',
          dob: DateTime(2024, 2, 1),
          gender: 'male',
          scheduleId: 'uip',
        );
        final second = await repo.addChild(
          parentId: 'parent-a',
          name: 'Child Two',
          dob: DateTime(2024, 3, 1),
          gender: 'male',
          scheduleId: 'uip',
        );

        expect(await repo.childrenForParent('parent-a'), hasLength(2));
        expect(await repo.childrenForParent('parent-b'), hasLength(1));
        expect(
          await repo.childForParent(otherParentChild.id, 'parent-a'),
          isNull,
        );

        final firstItems = await repo.vaccinationsForChild(
          first.id,
          parentId: 'parent-a',
        );
        final secondItems = await repo.vaccinationsForChild(
          second.id,
          parentId: 'parent-a',
        );
        expect(firstItems, isNotEmpty);
        expect(secondItems, hasLength(firstItems.length));
        expect(
          (await repo.vaccinationStatsForChild(
            first.id,
            parentId: 'parent-a',
          ))['total'],
          firstItems.length,
        );
        expect(
          firstItems
              .map((v) => v.recordId)
              .toSet()
              .intersection(secondItems.map((v) => v.recordId).toSet()),
          isEmpty,
        );
        expect(
          firstItems.firstWhere((v) => v.name == 'BCG').dueDate,
          isNot(secondItems.firstWhere((v) => v.name == 'BCG').dueDate),
        );

        final firstBcg = firstItems.firstWhere((v) => v.name == 'BCG');
        await repo.markGiven(
          recordId: firstBcg.recordId,
          childId: first.id,
          parentId: 'parent-a',
          givenDate: DateTime(2024, 1, 1),
          hospital: 'Local clinic',
          batchNo: 'B1',
          photoPath: 'card-one.jpg',
        );
        expect(
          (await repo.vaccinationsForChild(
            first.id,
            parentId: 'parent-a',
          )).firstWhere((v) => v.name == 'BCG').status,
          'completed',
        );
        final siblingBcg = (await repo.vaccinationsForChild(
          second.id,
          parentId: 'parent-a',
        )).firstWhere((v) => v.name == 'BCG');
        expect(siblingBcg.givenDate, isNull);
        await repo.markGiven(
          recordId: siblingBcg.recordId,
          childId: second.id,
          parentId: 'parent-a',
          givenDate: DateTime(2024, 3, 1),
          hospital: 'Local clinic',
          batchNo: 'B2',
        );
        final firstStats = await repo.vaccinationStatsForChild(
          first.id,
          parentId: 'parent-a',
        );
        final firstUpdatedItems = await repo.vaccinationsForChild(
          first.id,
          parentId: 'parent-a',
        );
        expect(firstStats['completed'], 1);
        expect(firstStats['total'], firstUpdatedItems.length);
        expect(
          firstStats['completed'],
          firstUpdatedItems.where((v) => v.status == 'completed').length,
        );
        expect(
          firstStats['upcoming'],
          firstUpdatedItems.where((v) => v.status == 'upcoming').length,
        );
        expect(
          firstStats['overdue'],
          firstUpdatedItems.where((v) => v.status == 'overdue').length,
        );
        expect(
          (await repo.vaccinationStatsForChild(
            second.id,
            parentId: 'parent-a',
          ))['completed'],
          1,
        );
        expect(
          (await repo.vaccinationStatsForChild(
            first.id,
            parentId: 'parent-b',
          ))['total'],
          0,
        );
        expect(
          (await repo.vaccinationsForChild(second.id, parentId: 'parent-b')),
          isEmpty,
        );
        final stored = await db.query(
          'vaccination_record',
          where: 'id=?',
          whereArgs: [firstBcg.recordId],
        );
        expect(stored.single['hospital'], 'Local clinic');
        expect(stored.single['batch_no'], 'B1');
        expect(stored.single['photo_path'], 'card-one.jpg');
      } finally {
        await db.close();
      }
    },
  );

  test(
    'new child is included in sync after its SQLite transaction commits',
    () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await _schema(db);
      await db.insert('parents', {
        'id': 'sync-parent',
        'name': 'Sync Parent',
        'email': 'sync-parent@example.test',
        'password_hash': 'hash',
        'password_salt': 'salt',
        'password_iterations': 1000,
        'phone': '9000000003',
        'language': 'en',
        'created_at': '2026-01-01',
        'updated_at': '2026-01-01',
      });
      final sync = _CapturingCentralSyncService();
      final repo = VaccinationRepository(
        DatabaseHelper.withDatabase(db),
        VaccinationScheduleService(),
        centralSync: sync,
        tokenProvider: (parentId) async => 'test-token-for-$parentId',
      );

      try {
        await repo.seedVaccineMaster();
        final child = await repo.addChild(
          parentId: 'sync-parent',
          name: 'New Child',
          dob: DateTime(2025, 4, 12),
          gender: 'female',
          scheduleId: 'uip',
        );

        expect(sync.snapshots, hasLength(1));
        expect(sync.snapshots.single.parentId, 'sync-parent');
        expect(sync.snapshots.single.token, 'test-token-for-sync-parent');
        expect(
          sync.snapshots.single.children.map((row) => row['id']),
          contains(child.id),
        );
        expect(
          sync.snapshots.single.children.single['parent_id'],
          'sync-parent',
        );
        expect(sync.snapshots.single.children.single['id'], child.id);
      } finally {
        await db.close();
      }
    },
  );
}

class _CapturingCentralSyncService extends CentralSyncService {
  _CapturingCentralSyncService() : super(baseUrl: 'https://sync.example.test');

  final snapshots =
      <
        ({String parentId, String? token, List<Map<String, Object?>> children})
      >[];

  @override
  Future<void> syncParent(Database db, String parentId, String? token) async {
    final children = await db.query(
      'children',
      where: 'parent_id=?',
      whereArgs: [parentId],
    );
    snapshots.add((parentId: parentId, token: token, children: children));
  }
}

Future<void> _schema(Database db) async {
  await db.execute('PRAGMA foreign_keys=ON');
  await db.execute(
    '''CREATE TABLE parents(id TEXT PRIMARY KEY,name TEXT NOT NULL,email TEXT NOT NULL,
    password_hash TEXT NOT NULL,password_salt TEXT NOT NULL,password_iterations INTEGER NOT NULL,
    phone TEXT,language TEXT NOT NULL,created_at TEXT NOT NULL,updated_at TEXT NOT NULL)''',
  );
  await db.execute(
    '''CREATE TABLE children(id TEXT PRIMARY KEY,parent_id TEXT NOT NULL,name TEXT NOT NULL,dob TEXT NOT NULL,
    gender TEXT NOT NULL,schedule_id TEXT NOT NULL DEFAULT 'uip',blood_group TEXT,notes TEXT,allergies TEXT,
    doctor_name TEXT,doctor_contact TEXT,emergency_contact TEXT,emergency_phone TEXT,created_at TEXT NOT NULL,updated_at TEXT NOT NULL,
    FOREIGN KEY(parent_id) REFERENCES parents(id) ON DELETE CASCADE)''',
  );
  await db.execute(
    '''CREATE TABLE vaccine_master(id TEXT PRIMARY KEY,schedule_id TEXT NOT NULL,name TEXT NOT NULL,short_name TEXT NOT NULL,
    disease TEXT NOT NULL,dose_number INTEGER NOT NULL,age_type TEXT NOT NULL,due_offset INTEGER NOT NULL,age_label TEXT NOT NULL,
    protects TEXT NOT NULL,side_effects TEXT NOT NULL DEFAULT '',notes TEXT NOT NULL DEFAULT '',source TEXT NOT NULL DEFAULT '',
    is_optional INTEGER NOT NULL DEFAULT 0,applicability TEXT NOT NULL DEFAULT '',minimum_interval_days INTEGER NOT NULL DEFAULT 0,
    minimum_age_type TEXT,minimum_age_offset INTEGER,maximum_age_type TEXT,maximum_age_offset INTEGER)''',
  );
  await db.execute(
    '''CREATE TABLE vaccination_record(id TEXT PRIMARY KEY,child_id TEXT NOT NULL,vaccine_id TEXT NOT NULL,schedule_id TEXT NOT NULL,
    due_date TEXT NOT NULL,given_date TEXT,status TEXT NOT NULL,hospital TEXT,batch_no TEXT,photo_path TEXT,created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,UNIQUE(child_id,vaccine_id),FOREIGN KEY(child_id) REFERENCES children(id) ON DELETE CASCADE,
    FOREIGN KEY(vaccine_id) REFERENCES vaccine_master(id))''',
  );
  await db.execute(
    '''CREATE TABLE reminder(id TEXT PRIMARY KEY,vaccination_record_id TEXT NOT NULL,reminder_date TEXT NOT NULL,
    reminder_type TEXT NOT NULL,is_sent INTEGER NOT NULL DEFAULT 0)''',
  );
}
