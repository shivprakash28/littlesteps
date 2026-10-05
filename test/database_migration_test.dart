import 'package:child_vaccination_tracker/core/database/database_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main(){TestWidgetsFlutterBinding.ensureInitialized();sqfliteFfiInit();
 test('v4 to v5 adds growth and recovery tables without changing existing records',() async {
  final db=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath); await db.execute('PRAGMA foreign_keys=ON');
  await db.execute('CREATE TABLE parents(id TEXT PRIMARY KEY,name TEXT,email TEXT,password_hash TEXT,password_salt TEXT,password_iterations INTEGER,phone TEXT,language TEXT,created_at TEXT,updated_at TEXT)');
  await db.execute('CREATE TABLE children(id TEXT PRIMARY KEY,parent_id TEXT,name TEXT,dob TEXT,gender TEXT,schedule_id TEXT,created_at TEXT,updated_at TEXT,FOREIGN KEY(parent_id) REFERENCES parents(id))');
  await db.execute('CREATE TABLE settings(id TEXT PRIMARY KEY,parent_id TEXT,language TEXT,schedule_id TEXT,dark_mode INTEGER,large_text INTEGER,theme_mode TEXT)');
  await db.execute('CREATE TABLE vaccine_master(id TEXT PRIMARY KEY, minimum_age_type TEXT, minimum_age_offset INTEGER, maximum_age_type TEXT, maximum_age_offset INTEGER)');
  await db.execute('CREATE TABLE vaccination_record(id TEXT PRIMARY KEY,child_id TEXT,photo_path TEXT,FOREIGN KEY(child_id) REFERENCES children(id))');
  await db.insert('parents',{'id':'p','name':'Parent','email':'p@test','password_hash':'h','password_salt':'s','password_iterations':10,'phone':'9','language':'en','created_at':'now','updated_at':'now'});
  await db.insert('children',{'id':'c','parent_id':'p','name':'Child','dob':'2024-01-01','gender':'female','schedule_id':'uip','created_at':'now','updated_at':'now'});
  await db.insert('settings',{'id':'s','parent_id':'p','language':'kn','schedule_id':'uip','dark_mode':1,'large_text':0,'theme_mode':'dark'});
  await db.insert('vaccination_record',{'id':'v','child_id':'c','photo_path':'cards/card.jpg'});
  await DatabaseHelper.withDatabase(db).upgrade(db,4,5);
  expect((await db.query('parents')).single['email'],'p@test');expect((await db.query('children')).single['name'],'Child');
  expect((await db.query('settings')).single['language'],'kn');expect((await db.query('vaccination_record')).single['photo_path'],'cards/card.jpg');
  expect(await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name IN ('growth_measurement','account_recovery')"),hasLength(2)); await db.close();
 });
}
