import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/database_helper.dart';
import '../../features/schedule/schedule_service.dart';
import '../models/models.dart';
import '../services/central_sync_service.dart';

class VaccinationRepository {
  VaccinationRepository(
    this._database,
    this._schedule, {
    CentralSyncService? centralSync,
    Future<String?> Function(String parentId)? tokenProvider,
  }) : _centralSync = centralSync,
       _tokenProvider = tokenProvider;
  final DatabaseHelper _database;
  final VaccinationScheduleService _schedule;
  final CentralSyncService? _centralSync;
  final Future<String?> Function(String parentId)? _tokenProvider;

  Future<void> _syncBestEffort(String parentId) async {
    try {
      await _centralSync?.syncParent(
        await _database.database,
        parentId,
        await _tokenProvider?.call(parentId),
      );
    } catch (_) {
      /* Keep local records pending for the next online sync. */
    }
  }

  Future<void> syncParentNow(String parentId) => _syncBestEffort(parentId);
  final _uuid = const Uuid();

  Future<List<Map<String, Object?>>> growthHistory(
    String childId, {
    required String parentId,
  }) async {
    final db = await _database.database;
    final rows = await db.rawQuery(
      '''SELECT g.* FROM growth_measurement g
      JOIN children c ON c.id=g.child_id WHERE g.child_id=? AND c.parent_id=?
      ORDER BY g.measured_at''',
      [childId, parentId],
    );
    return rows;
  }

  Future<void> saveGrowth({
    String? id,
    required String childId,
    required String parentId,
    required DateTime measuredAt,
    required double heightCm,
    required double weightKg,
    String notes = '',
  }) async {
    if (heightCm < 30 ||
        heightCm > 250 ||
        weightKg < 1 ||
        weightKg > 250 ||
        measuredAt.isAfter(DateTime.now())) {
      throw ArgumentError('Enter a valid date, height and weight.');
    }
    final db = await _database.database;
    final owns = await db.query(
      'children',
      columns: ['id'],
      where: 'id=? AND parent_id=?',
      whereArgs: [childId, parentId],
      limit: 1,
    );
    if (owns.isEmpty) throw StateError('Parent access required.');
    final now = DateTime.now().toIso8601String();
    if (id == null) {
      await db.insert('growth_measurement', {
        'id': _uuid.v4(),
        'child_id': childId,
        'measured_at': measuredAt.toIso8601String(),
        'height_cm': heightCm,
        'weight_kg': weightKg,
        'notes': notes.trim().isEmpty ? null : notes.trim(),
        'created_at': now,
        'updated_at': now,
      });
    } else {
      await db.update(
        'growth_measurement',
        {
          'measured_at': measuredAt.toIso8601String(),
          'height_cm': heightCm,
          'weight_kg': weightKg,
          'notes': notes.trim().isEmpty ? null : notes.trim(),
          'updated_at': now,
        },
        where: 'id=? AND child_id=?',
        whereArgs: [id, childId],
      );
    }
    await _syncBestEffort(parentId);
  }

  Future<void> deleteGrowth({
    required String id,
    required String childId,
    required String parentId,
  }) async {
    final db = await _database.database;
    await db.rawDelete(
      '''DELETE FROM growth_measurement WHERE id=? AND child_id=? AND EXISTS
      (SELECT 1 FROM children WHERE id=? AND parent_id=?)''',
      [id, childId, childId, parentId],
    );
    await _syncBestEffort(parentId);
  }

  Future<void> seedVaccineMaster() async {
    final db = await _database.database;
    final root = await _schedule.loadRules();
    final rulesBySchedule = <String, List<VaccineMaster>>{
      for (final scheduleId in ['uip', 'iap'])
        scheduleId: _schedule.parseSchedule(root, scheduleId),
    };
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      for (final rules in rulesBySchedule.values) {
        for (final vaccine in rules) {
          final values = {
            'schedule_id': vaccine.scheduleId,
            'name': vaccine.name,
            'short_name': vaccine.shortName,
            'disease': vaccine.disease,
            'dose_number': vaccine.doseNumber,
            'age_type': vaccine.ageType,
            'due_offset': vaccine.dueOffset,
            'age_label': vaccine.ageLabel,
            'protects': vaccine.protects,
            'side_effects': vaccine.sideEffects,
            'notes': vaccine.notes,
            'source': vaccine.source,
            'is_optional': vaccine.isOptional ? 1 : 0,
            'applicability': vaccine.applicability,
            'minimum_interval_days': vaccine.minimumIntervalDays,
            'minimum_age_type': vaccine.minimumAgeType,
            'minimum_age_offset': vaccine.minimumAgeOffset,
            'maximum_age_type': vaccine.maximumAgeType,
            'maximum_age_offset': vaccine.maximumAgeOffset,
          };
          final found = await txn.query(
            'vaccine_master',
            columns: ['id'],
            where: 'id = ?',
            whereArgs: [vaccine.id],
            limit: 1,
          );
          if (found.isEmpty) {
            await txn.insert('vaccine_master', {
              'id': vaccine.id,
              ...values,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          } else {
            await txn.update(
              'vaccine_master',
              values,
              where: 'id = ?',
              whereArgs: [vaccine.id],
            );
          }
        }
      }

      // A bundled schedule update must also reach children already stored on
      // this phone. Completed doses remain immutable; pending doses are
      // recalculated and newly introduced rules receive a local record.
      final children = await txn.query(
        'children',
        columns: ['id', 'dob', 'schedule_id'],
      );
      for (final child in children) {
        final childId = child['id'] as String;
        final scheduleId = child['schedule_id'] as String? ?? 'uip';
        final rules = rulesBySchedule[scheduleId];
        if (rules == null) continue;
        final dob = DateTime.parse(child['dob'] as String);
        final records = await txn.query(
          'vaccination_record',
          where: 'child_id = ?',
          whereArgs: [childId],
        );
        final recordsByVaccine = {
          for (final record in records) record['vaccine_id'] as String: record,
        };
        final completedDoses = await txn.rawQuery(
          '''SELECT vm.name,vr.given_date FROM vaccination_record vr
          JOIN vaccine_master vm ON vm.id=vr.vaccine_id
          WHERE vr.child_id=? AND vr.given_date IS NOT NULL''',
          [childId],
        );
        final givenDatesByName = <String, DateTime>{
          for (final dose in completedDoses)
            dose['name'] as String: DateTime.parse(
              dose['given_date'] as String,
            ),
        };

        for (final vaccine in rules) {
          final existing = recordsByVaccine[vaccine.id];
          if (existing?['given_date'] != null) continue;

          var due = _schedule.calculateDueDate(dob, vaccine);
          final previousName = _previousDoseName(vaccine.name);
          final previousGiven = previousName == null
              ? null
              : givenDatesByName[previousName];
          if (previousGiven != null && vaccine.minimumIntervalDays > 0) {
            due = _schedule.dueDateRespectingMinimumInterval(
              due,
              previousGiven,
              vaccine,
            );
          }
          final dueDate = _date(due);
          final status = _schedule.statusFor(
            due,
            overdueAfter: _schedule.maximumRecommendedAgeDate(dob, vaccine),
          );
          if (existing == null) {
            await txn.insert('vaccination_record', {
              'id': _uuid.v4(),
              'child_id': childId,
              'vaccine_id': vaccine.id,
              'schedule_id': scheduleId,
              'due_date': dueDate,
              'status': status,
              'created_at': now,
              'updated_at': now,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          } else if (existing['due_date'] != dueDate ||
              existing['status'] != status) {
            await txn.update(
              'vaccination_record',
              {'due_date': dueDate, 'status': status, 'updated_at': now},
              where: 'id = ? AND given_date IS NULL',
              whereArgs: [existing['id']],
            );
          }
        }
      }
    });
  }

  String? _previousDoseName(String name) {
    final match = RegExp(r'^(.*?)-(\d+)$').firstMatch(name);
    if (match == null) return null;
    final doseNumber = int.parse(match.group(2)!);
    if (doseNumber <= 1) return null;
    return '${match.group(1)}-${doseNumber - 1}';
  }

  Future<ChildProfile> addChild({
    required String parentId,
    required String name,
    required DateTime dob,
    required String gender,
    required String scheduleId,
    String? bloodGroup,
    String? notes,
    String? allergies,
    String? emergencyContact,
    String? emergencyPhone,
    String? doctorName,
    String? doctorContact,
  }) async {
    final db = await _database.database;
    final childId = _uuid.v4();
    final now = DateTime.now().toIso8601String();
    final validDob = DateTime(dob.year, dob.month, dob.day);
    if (validDob.isAfter(DateTime.now()))
      throw ArgumentError('Date of birth cannot be in the future.');
    await db.transaction((txn) async {
      await txn.insert('children', {
        'id': childId,
        'parent_id': parentId,
        'name': name.trim(),
        'dob': _date(validDob),
        'gender': gender,
        'schedule_id': scheduleId,
        'blood_group': bloodGroup,
        'notes': notes,
        'allergies': allergies,
        'emergency_contact': emergencyContact,
        'emergency_phone': emergencyPhone,
        'doctor_name': doctorName,
        'doctor_contact': doctorContact,
        'created_at': now,
        'updated_at': now,
      });
      final vaccines = await txn.query(
        'vaccine_master',
        where: 'schedule_id = ?',
        whereArgs: [scheduleId],
        orderBy: 'id',
      );
      for (final row in vaccines) {
        final v = VaccineMaster.fromMap(row);
        final due = _schedule.calculateDueDate(validDob, v);
        final status = _schedule.statusFor(
          due,
          overdueAfter: _schedule.maximumRecommendedAgeDate(validDob, v),
        );
        await txn.insert('vaccination_record', {
          'id': _uuid.v4(),
          'child_id': childId,
          'vaccine_id': v.id,
          'schedule_id': scheduleId,
          'due_date': _date(due),
          'status': status,
          'created_at': now,
          'updated_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    await _syncBestEffort(parentId);
    return ChildProfile(
      id: childId,
      parentId: parentId,
      name: name.trim(),
      dob: _date(validDob),
      gender: gender,
      scheduleId: scheduleId,
      bloodGroup: bloodGroup,
      notes: notes,
      allergies: allergies,
      emergencyContact: emergencyContact,
      emergencyPhone: emergencyPhone,
      doctorName: doctorName,
      doctorContact: doctorContact,
    );
  }

  Future<List<ChildProfile>> childrenForParent(String parentId) async {
    final db = await _database.database;
    final rows = await db.rawQuery(
      'SELECT * FROM children WHERE parent_id = ? ORDER BY name COLLATE NOCASE',
      [parentId],
    );
    return rows.map(ChildProfile.fromMap).toList();
  }

  Future<List<ChildProfile>> allChildrenForMerchant({
    String query = '',
    String status = 'all',
  }) async {
    final db = await _database.database;
    await _refreshStatuses(db);
    final where = <String>[];
    final args = <Object?>[];
    if (query.trim().isNotEmpty) {
      where.add('(c.name LIKE ? OR p.name LIKE ? OR p.email LIKE ?)');
      final q = '%${query.trim()}%';
      args.addAll([q, q, q]);
    }
    if (status != 'all') {
      where.add(
        'EXISTS (SELECT 1 FROM vaccination_record vr WHERE vr.child_id=c.id AND vr.status=?)',
      );
      args.add(status);
    }
    final sql =
        'SELECT c.id,c.parent_id,c.name,c.dob,c.gender,c.schedule_id,c.created_at,c.updated_at,p.name AS parent_name,p.email AS parent_email,p.phone AS parent_phone FROM children c JOIN parents p ON p.id=c.parent_id ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY c.name COLLATE NOCASE';
    return (await db.rawQuery(sql, args)).map(ChildProfile.fromMap).toList();
  }

  Future<ChildProfile?> childForParent(String childId, String parentId) async {
    final db = await _database.database;
    final rows = await db.query(
      'children',
      where: 'id = ? AND parent_id = ?',
      whereArgs: [childId, parentId],
      limit: 1,
    );
    return rows.isEmpty ? null : ChildProfile.fromMap(rows.first);
  }

  Future<void> updateChild(ChildProfile child) async {
    final db = await _database.database;
    final validDob = DateTime(
      child.birthDate.year,
      child.birthDate.month,
      child.birthDate.day,
    );
    if (validDob.isAfter(DateTime.now()))
      throw ArgumentError('Date of birth cannot be in the future.');
    await db.transaction((txn) async {
      final owner = await txn.query(
        'children',
        columns: ['id'],
        where: 'id=? AND parent_id=?',
        whereArgs: [child.id, child.parentId],
        limit: 1,
      );
      if (owner.isEmpty)
        throw StateError('This child is not available to this parent.');
      final now = DateTime.now().toIso8601String();
      await txn.update(
        'children',
        {
          'name': child.name.trim(),
          'dob': _date(validDob),
          'gender': child.gender,
          'blood_group': child.bloodGroup,
          'notes': child.notes,
          'allergies': child.allergies,
          'doctor_name': child.doctorName,
          'doctor_contact': child.doctorContact,
          'emergency_contact': child.emergencyContact,
          'emergency_phone': child.emergencyPhone,
          'updated_at': now,
        },
        where: 'id=? AND parent_id=?',
        whereArgs: [child.id, child.parentId],
      );
      final vaccines = await txn.query(
        'vaccine_master',
        where: 'schedule_id=?',
        whereArgs: [child.scheduleId],
      );
      for (final row in vaccines) {
        final vaccine = VaccineMaster.fromMap(row);
        final due = _date(_schedule.calculateDueDate(validDob, vaccine));
        final records = await txn.query(
          'vaccination_record',
          columns: ['given_date'],
          where: 'child_id=? AND vaccine_id=?',
          whereArgs: [child.id, vaccine.id],
          limit: 1,
        );
        if (records.isNotEmpty && records.first['given_date'] == null) {
          await txn.update(
            'vaccination_record',
            {
              'due_date': due,
              'status': _schedule.statusFor(
                DateTime.parse(due),
                overdueAfter: _schedule.maximumRecommendedAgeDate(
                  validDob,
                  vaccine,
                ),
              ),
              'updated_at': now,
            },
            where: 'child_id=? AND vaccine_id=?',
            whereArgs: [child.id, vaccine.id],
          );
        }
      }
    });
    await _syncBestEffort(child.parentId);
  }

  Future<void> deleteChild(String childId, String parentId) async {
    final db = await _database.database;
    await db.delete(
      'children',
      where: 'id = ? AND parent_id = ?',
      whereArgs: [childId, parentId],
    );
  }

  Future<List<VaccinationItem>> vaccinationsForChild(
    String childId, {
    required String parentId,
  }) async {
    final db = await _database.database;
    final child = await childForParent(childId, parentId);
    if (child == null) return [];
    await _refreshStatuses(db, childId: childId);
    final rows = await db.rawQuery(
      '''SELECT vr.id AS record_id,vr.child_id,vr.vaccine_id,vr.schedule_id,vr.due_date,vr.given_date,vr.status,vr.hospital,vr.batch_no,vr.photo_path,
      vm.name,vm.disease,vm.protects,vm.notes,vm.side_effects,vm.age_label,vm.is_optional,vm.applicability
      FROM vaccination_record vr JOIN vaccine_master vm ON vm.id=vr.vaccine_id
      WHERE vr.child_id=? ORDER BY vr.due_date,vm.name''',
      [childId],
    );
    return rows.map(VaccinationItem.fromMap).toList();
  }

  Future<List<VaccinationItem>> allVaccinationsForMerchant({
    String query = '',
    String status = 'all',
  }) async {
    final db = await _database.database;
    await _refreshStatuses(db);
    final where = <String>[];
    final args = <Object?>[];
    if (query.trim().isNotEmpty) {
      where.add('(c.name LIKE ? OR p.name LIKE ? OR p.email LIKE ?)');
      final q = '%${query.trim()}%';
      args.addAll([q, q, q]);
    }
    if (status != 'all') {
      where.add('vr.status=?');
      args.add(status);
    }
    final sql =
        '''SELECT vr.id AS record_id,vr.child_id,vr.vaccine_id,vr.schedule_id,vr.due_date,vr.given_date,vr.status,vr.hospital,vr.batch_no,vr.photo_path,
      vm.name,vm.disease,vm.protects,vm.notes,vm.side_effects,vm.age_label,vm.is_optional,vm.applicability,c.name AS child_name,p.name AS parent_name
      FROM vaccination_record vr JOIN children c ON c.id=vr.child_id JOIN parents p ON p.id=c.parent_id JOIN vaccine_master vm ON vm.id=vr.vaccine_id
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY vr.due_date,vm.name''';
    return (await db.rawQuery(sql, args)).map(VaccinationItem.fromMap).toList();
  }

  Future<List<Map<String, Object?>>> parentsForMerchant({
    String query = '',
  }) async {
    final db = await _database.database;
    final q = query.trim();
    final args = <Object?>[];
    final where = q.isEmpty ? '' : 'WHERE p.name LIKE ? OR p.email LIKE ?';
    if (q.isNotEmpty) args.addAll(['%$q%', '%$q%']);
    return db.rawQuery(
      'SELECT p.id,p.name,p.email,p.phone,p.language,p.created_at,COUNT(c.id) AS children_count FROM parents p LEFT JOIN children c ON c.parent_id=p.id $where GROUP BY p.id ORDER BY p.name COLLATE NOCASE LIMIT 500',
      args,
    );
  }

  Future<ChildProfile?> childForMerchant(String childId) async {
    final db = await _database.database;
    final rows = await db.rawQuery(
      'SELECT c.id,c.parent_id,c.name,c.dob,c.gender,c.schedule_id,c.created_at,c.updated_at,p.name AS parent_name,p.email AS parent_email,p.phone AS parent_phone FROM children c JOIN parents p ON p.id=c.parent_id WHERE c.id=? LIMIT 1',
      [childId],
    );
    return rows.isEmpty ? null : ChildProfile.fromMap(rows.first);
  }

  Future<List<VaccinationItem>> vaccinationsForMerchantChild(
    String childId,
  ) async {
    final db = await _database.database;
    await _refreshStatuses(db, childId: childId);
    final rows = await db.rawQuery(
      '''SELECT vr.id AS record_id,vr.child_id,vr.vaccine_id,vr.schedule_id,vr.due_date,vr.given_date,vr.status,vr.hospital,vr.batch_no,vr.photo_path,
    vm.name,vm.disease,vm.protects,vm.notes,vm.side_effects,vm.age_label,vm.is_optional,vm.applicability,c.name AS child_name,p.name AS parent_name
    FROM vaccination_record vr JOIN children c ON c.id=vr.child_id JOIN parents p ON p.id=c.parent_id JOIN vaccine_master vm ON vm.id=vr.vaccine_id WHERE vr.child_id=? ORDER BY vr.due_date,vm.name''',
      [childId],
    );
    return rows.map(VaccinationItem.fromMap).toList();
  }

  Future<void> markGiven({
    required String recordId,
    required String childId,
    required String parentId,
    required DateTime givenDate,
    String hospital = '',
    String batchNo = '',
    String? photoPath,
  }) async {
    final db = await _database.database;
    final child = await childForParent(childId, parentId);
    if (child == null)
      throw StateError('This child is not available to this parent.');
    final date = DateTime(givenDate.year, givenDate.month, givenDate.day);
    if (date.isAfter(DateTime.now()))
      throw ArgumentError('Given date cannot be in the future.');
    if (date.isBefore(
      DateTime(
        child.birthDate.year,
        child.birthDate.month,
        child.birthDate.day,
      ),
    ))
      throw ArgumentError(
        'Given date cannot be before the child\'s date of birth.',
      );
    await db.transaction((txn) async {
      final current = await txn.rawQuery(
        '''SELECT vr.vaccine_id,vm.schedule_id,vm.name
        FROM vaccination_record vr JOIN vaccine_master vm ON vm.id=vr.vaccine_id
        WHERE vr.id=? AND vr.child_id=? LIMIT 1''',
        [recordId, childId],
      );
      if (current.isEmpty)
        throw StateError('Vaccination record was not found.');
      await txn.update(
        'vaccination_record',
        {
          'given_date': _date(date),
          'status': 'completed',
          'hospital': hospital.trim(),
          'batch_no': batchNo.trim(),
          'photo_path': photoPath,
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ? AND child_id = ?',
        whereArgs: [recordId, childId],
      );
      await txn.delete(
        'reminder',
        where: 'vaccination_record_id = ?',
        whereArgs: [recordId],
      );

      // Apply only an explicit interval from the schedule JSON. This handles
      // late first doses without inventing a catch-up interval for other rules.
      final match = RegExp(
        r'^(.*?)-(\d+)$',
      ).firstMatch(current.first['name'] as String);
      if (match == null) return;
      final series = match.group(1)!;
      final doseNumber = int.parse(match.group(2)!);
      final nextRules = await txn.query(
        'vaccine_master',
        where: 'schedule_id=?',
        whereArgs: [current.first['schedule_id']],
        orderBy: 'dose_number',
      );
      for (final row in nextRules) {
        final nextMatch = RegExp(
          r'^(.*?)-(\d+)$',
        ).firstMatch(row['name'] as String);
        if (nextMatch == null ||
            nextMatch.group(1) != series ||
            int.parse(nextMatch.group(2)!) != doseNumber + 1)
          continue;
        final nextRule = VaccineMaster.fromMap(row);
        if (nextRule.minimumIntervalDays <= 0) continue;
        final nextRecords = await txn.query(
          'vaccination_record',
          columns: ['id', 'due_date'],
          where: 'child_id=? AND vaccine_id=? AND given_date IS NULL',
          whereArgs: [childId, nextRule.id],
          limit: 1,
        );
        if (nextRecords.isEmpty) continue;
        final scheduled = DateTime.parse(
          nextRecords.first['due_date'] as String,
        );
        final adjusted = _schedule.dueDateRespectingMinimumInterval(
          scheduled,
          date,
          nextRule,
        );
        final due = _date(adjusted);
        await txn.update(
          'vaccination_record',
          {
            'due_date': due,
            'status': _schedule.statusFor(
              DateTime.parse(due),
              overdueAfter: _schedule.maximumRecommendedAgeDate(
                child.birthDate,
                nextRule,
              ),
            ),
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id=?',
          whereArgs: [nextRecords.first['id']],
        );
      }
    });
    await _syncBestEffort(parentId);
  }

  Future<Map<String, int>> vaccinationStatsForChild(
    String childId, {
    required String parentId,
  }) async {
    final db = await _database.database;
    final child = await childForParent(childId, parentId);
    if (child == null) {
      return {'total': 0, 'completed': 0, 'upcoming': 0, 'overdue': 0};
    }
    await _refreshStatuses(db, childId: childId);
    final rows = await db.rawQuery(
      '''SELECT vr.status,COUNT(*) AS count FROM vaccination_record vr
      JOIN children c ON c.id=vr.child_id
      WHERE vr.child_id=? AND c.parent_id=? GROUP BY vr.status''',
      [childId, parentId],
    );
    final result = {'total': 0, 'completed': 0, 'upcoming': 0, 'overdue': 0};
    for (final r in rows) {
      final count = r['count'] as int;
      result[r['status'] as String] = count;
      result['total'] = result['total']! + count;
    }
    return result;
  }

  Future<Map<String, int>> merchantStats() async {
    final db = await _database.database;
    await _refreshStatuses(db);
    final parents =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM parents'),
        ) ??
        0;
    final children =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM children'),
        ) ??
        0;
    final rows = await db.rawQuery(
      'SELECT status,COUNT(*) count FROM vaccination_record GROUP BY status',
    );
    final result = {
      'parents': parents,
      'children': children,
      'completed': 0,
      'upcoming': 0,
      'overdue': 0,
    };
    for (final r in rows) {
      result[r['status'] as String] = r['count'] as int;
    }
    return result;
  }

  Future<Map<String, Object?>?> reminderSettings(String parentId) async {
    final db = await _database.database;
    final r = await db.query(
      'settings',
      where: 'parent_id=?',
      whereArgs: [parentId],
      limit: 1,
    );
    return r.isEmpty ? null : r.first;
  }

  Future<void> updateReminderSettings(
    String parentId, {
    required String language,
    required String scheduleId,
    required bool threeDays,
    required bool oneDay,
    required bool dueDay,
    required String themeMode,
    required bool largeText,
  }) async {
    if (!['system', 'light', 'dark'].contains(themeMode))
      throw ArgumentError('Theme setting is invalid.');
    final db = await _database.database;
    await db.update(
      'settings',
      {
        'language': language,
        'schedule_id': scheduleId,
        'reminder_3_days': threeDays ? 1 : 0,
        'reminder_1_day': oneDay ? 1 : 0,
        'reminder_due_day': dueDay ? 1 : 0,
        'theme_mode': themeMode,
        'dark_mode': themeMode == 'dark' ? 1 : 0,
        'large_text': largeText ? 1 : 0,
      },
      where: 'parent_id=?',
      whereArgs: [parentId],
    );
    await db.update(
      'parents',
      {'language': language, 'updated_at': DateTime.now().toIso8601String()},
      where: 'id=?',
      whereArgs: [parentId],
    );
  }

  Future<List<Map<String, Object?>>> allParents() async {
    final db = await _database.database;
    return db.rawQuery(
      'SELECT p.id,p.name,p.email,p.phone,p.language,p.created_at,COUNT(c.id) AS children_count FROM parents p LEFT JOIN children c ON c.parent_id=p.id GROUP BY p.id ORDER BY p.name COLLATE NOCASE',
    );
  }

  Future<void> _refreshStatuses(DatabaseExecutor db, {String? childId}) async {
    final clause = childId == null ? '' : ' AND vr.child_id = ?';
    final args = childId == null ? <Object?>[] : <Object?>[childId];
    final rows = await db.rawQuery(
      '''SELECT vr.id AS record_id,vr.due_date,vr.given_date,c.dob,vm.*
      FROM vaccination_record vr
      JOIN children c ON c.id=vr.child_id
      JOIN vaccine_master vm ON vm.id=vr.vaccine_id
      WHERE 1=1$clause''',
      args,
    );
    final today = DateTime.now();
    for (final row in rows) {
      final vaccine = VaccineMaster.fromMap(row);
      final dob = DateTime.parse(row['dob'] as String);
      final overdueAfter = _schedule.maximumRecommendedAgeDate(dob, vaccine);
      final givenDate = row['given_date'] == null
          ? null
          : DateTime.parse(row['given_date'] as String);
      final status = _schedule.statusFor(
        DateTime.parse(row['due_date'] as String),
        givenDate: givenDate,
        overdueAfter: overdueAfter,
        asOf: today,
      );
      if (status != row['status']) {
        await db.update(
          'vaccination_record',
          {'status': status},
          where: 'id = ?',
          whereArgs: [row['record_id']],
        );
      }
    }
  }

  String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
