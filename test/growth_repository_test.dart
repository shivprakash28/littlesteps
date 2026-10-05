import 'package:child_vaccination_tracker/core/database/database_helper.dart';
import 'package:child_vaccination_tracker/data/repositories/vaccination_repository.dart';
import 'package:child_vaccination_tracker/features/schedule/schedule_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main(){TestWidgetsFlutterBinding.ensureInitialized();sqfliteFfiInit();
 test('growth values persist per child and reject out-of-range or cross-parent writes',() async {
  final db=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);await db.execute('CREATE TABLE children(id TEXT PRIMARY KEY,parent_id TEXT)');
  await db.execute('''CREATE TABLE growth_measurement(id TEXT PRIMARY KEY,child_id TEXT,measured_at TEXT,height_cm REAL,weight_kg REAL,notes TEXT,created_at TEXT,updated_at TEXT)''');
  await db.insert('children',{'id':'c1','parent_id':'p1'});await db.insert('children',{'id':'c2','parent_id':'p2'});
  final repo=VaccinationRepository(DatabaseHelper.withDatabase(db),VaccinationScheduleService());
  await repo.saveGrowth(childId:'c1',parentId:'p1',measuredAt:DateTime(2025,1,1),heightCm:65,weightKg:7.4,notes:'Clinic');
  final row=(await repo.growthHistory('c1',parentId:'p1')).single;expect(row['height_cm'],65);expect(row['notes'],'Clinic');
  await repo.saveGrowth(id:row['id'] as String,childId:'c1',parentId:'p1',measuredAt:DateTime(2025,2,1),heightCm:67,weightKg:7.8);
  expect((await repo.growthHistory('c1',parentId:'p1')).single['height_cm'],67);
  await expectLater(repo.saveGrowth(childId:'c2',parentId:'p1',measuredAt:DateTime(2025),heightCm:70,weightKg:8),throwsStateError);
  await expectLater(repo.saveGrowth(childId:'c1',parentId:'p1',measuredAt:DateTime(2025,1),heightCm:2,weightKg:8),throwsArgumentError);
  await repo.deleteGrowth(id:row['id'] as String,childId:'c1',parentId:'p1');expect(await repo.growthHistory('c1',parentId:'p1'),isEmpty);await db.close();
 });
}
