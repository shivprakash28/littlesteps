import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../core/database/database_helper.dart';
import 'backup_crypto.dart';
import '../../features/schedule/schedule_service.dart';

/// Password-encrypted, parent-scoped backup. Authentication secrets and local
/// file paths are excluded; vaccination card photo bytes are encrypted inside
/// the backup and written to app storage when restored.
class BackupService {
  BackupService(
    this._database,
    this._schedule, {
    Future<Directory> Function()? documentsDirectory,
  }) : _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory;
  final DatabaseHelper _database;
  final VaccinationScheduleService _schedule;
  final Future<Directory> Function() _documentsDirectory;
  static const _format = BackupCrypto.format;
  static const _maxPhotoBackupBytes = 24 * 1024 * 1024;
  final _uuid = const Uuid();

  Future<Uint8List> createBackup({
    required String parentId,
    required String password,
  }) async {
    final db = await _database.database;
    final data = await db.transaction((txn) async {
      final parents = await txn.query(
        'parents',
        columns: [
          'id',
          'name',
          'email',
          'phone',
          'language',
          'created_at',
          'updated_at',
        ],
        where: 'id=?',
        whereArgs: [parentId],
        limit: 1,
      );
      if (parents.isEmpty) throw StateError('Parent account was not found.');
      final children = await txn.query(
        'children',
        where: 'parent_id=?',
        whereArgs: [parentId],
      );
      final childIds = children.map((row) => row['id'] as String).toList();
      final records = childIds.isEmpty
          ? <Map<String, Object?>>[]
          : await txn.query(
              'vaccination_record',
              where:
                  'child_id IN (${List.filled(childIds.length, '?').join(',')})',
              whereArgs: childIds,
            );
      final reminders = childIds.isEmpty
          ? <Map<String, Object?>>[]
          : await txn.rawQuery(
              'SELECT r.* FROM reminder r JOIN vaccination_record v ON v.id=r.vaccination_record_id JOIN children c ON c.id=v.child_id WHERE c.parent_id=?',
              [parentId],
            );
      final settings = await txn.query(
        'settings',
        where: 'parent_id=?',
        whereArgs: [parentId],
        limit: 1,
      );
      final growthMeasurements = childIds.isEmpty
          ? <Map<String, Object?>>[]
          : await txn.query(
              'growth_measurement',
              where: 'child_id IN (${List.filled(childIds.length, '?').join(',')})',
              whereArgs: childIds,
            );
      return <String, Object?>{
        'format': _format,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'parent': parents.single,
        'children': children,
        'vaccinationRecords': records,
        'growthMeasurements': growthMeasurements,
        'reminders': reminders,
        'settings': settings.isEmpty ? null : settings.single,
        'scheduleRules': await _schedule.loadRules(),
      };
    });
    final records = (data['vaccinationRecords'] as List)
        .cast<Map<String, Object?>>();
    final recordsWithPhotos = <Map<String, Object?>>[];
    var photoBytesTotal = 0;
    for (final record in records) {
      final item = await _includePhotoData(record);
      photoBytesTotal += item.remove('_photo_byte_length') as int;
      if (photoBytesTotal > _maxPhotoBackupBytes) {
        throw const FormatException(
          'Vaccination card photos exceed the 24 MB backup limit.',
        );
      }
      recordsWithPhotos.add(item);
    }
    data['vaccinationRecords'] = recordsWithPhotos;
    return BackupCrypto.encrypt(payload: data, password: password);
  }

  Future<Map<String, Object?>> _includePhotoData(
    Map<String, Object?> record,
  ) async {
    final storedPath = record['photo_path'] as String?;
    if (storedPath == null || storedPath.isEmpty) {
      return {
        ...record,
        'photo_path': null,
        'photo_data': null,
        '_photo_byte_length': 0,
      };
    }
    final documents = await _documentsDirectory();
    final photoRoot = p.normalize(p.join(documents.path, 'vaccination_cards'));
    final photoPath = p.normalize(storedPath);
    if (!p.isWithin(photoRoot, photoPath)) {
      throw StateError('A vaccination card photo is outside app storage.');
    }
    final file = File(photoPath);
    if (!await file.exists()) {
      throw StateError('A saved vaccination card photo could not be found.');
    }
    final extension = p.extension(photoPath).toLowerCase();
    if (!const {
      '.jpg',
      '.jpeg',
      '.png',
      '.webp',
      '.heic',
    }.contains(extension)) {
      throw StateError(
        'A saved vaccination card photo has an unsupported type.',
      );
    }
    final length = await file.length();
    if (length <= 0) {
      throw StateError('A saved vaccination card photo is empty.');
    }
    if (length > _maxPhotoBackupBytes) {
      throw const FormatException(
        'A vaccination card photo exceeds the backup size limit.',
      );
    }
    final bytes = await file.readAsBytes();
    return {
      ...record,
      'photo_path': null,
      'photo_extension': extension,
      'photo_data': base64Encode(bytes),
      '_photo_byte_length': bytes.length,
    };
  }

  Future<void> restoreBackup({
    required Uint8List bytes,
    required String parentId,
    required String password,
    bool replaceExisting = false,
  }) async {
    final payload = await BackupCrypto.decrypt(
      bytes: bytes,
      password: password,
    );
    final parent = _map(payload['parent'], 'parent');
    final db = await _database.database;
    final current = await db.query(
      'parents',
      columns: ['email'],
      where: 'id=?',
      whereArgs: [parentId],
      limit: 1,
    );
    if (current.isEmpty)
      throw StateError('Signed-in parent account was not found.');
    if ((current.single['email'] as String).toLowerCase() !=
        (parent['email'] as String? ?? '').toLowerCase())
      throw const FormatException(
        'Sign in with the parent account used to create this backup.',
      );
    final previousPhotoPaths = replaceExisting
        ? (await db.rawQuery(
            '''SELECT vr.photo_path FROM vaccination_record vr
                JOIN children c ON c.id=vr.child_id
                WHERE c.parent_id=? AND vr.photo_path IS NOT NULL''',
            [parentId],
          )).map((row) => row['photo_path'] as String).toList()
        : const <String>[];
    final children = _list(payload['children'], 'children');
    final records = _list(payload['vaccinationRecords'], 'vaccination records');
    final growthMeasurements = payload['growthMeasurements'] == null
        ? <Map<String, Object?>>[]
        : _list(payload['growthMeasurements'], 'growth measurements');
    final scheduleRules = _map(payload['scheduleRules'], 'schedule rules');
    final scheduleIds = children
        .map((row) => row['schedule_id'] as String? ?? 'uip')
        .toSet();
    for (final scheduleId in scheduleIds) {
      _schedule.parseSchedule(scheduleRules, scheduleId);
    }
    _validateRows(children, records);
    final photos = <String, Uint8List>{};
    final photoExtensions = <String, String>{};
    var totalPhotoBytes = 0;
    for (final row in records) {
      final encoded = row['photo_data'];
      if (encoded == null) continue;
      if (encoded is! String) {
        throw const FormatException('A vaccination card photo is invalid.');
      }
      final recordId = row['id'] as String;
      final extension = row['photo_extension'];
      if (extension is! String ||
          !const {
            '.jpg',
            '.jpeg',
            '.png',
            '.webp',
            '.heic',
          }.contains(extension.toLowerCase())) {
        throw const FormatException(
          'A vaccination card photo type is invalid.',
        );
      }
      late Uint8List bytes;
      try {
        bytes = base64Decode(encoded);
      } catch (_) {
        throw const FormatException('A vaccination card photo is damaged.');
      }
      totalPhotoBytes += bytes.length;
      if (totalPhotoBytes > BackupCrypto.maxBackupBytes) {
        throw const FormatException(
          'Vaccination card photos exceed the supported backup size.',
        );
      }
      photos[recordId] = bytes;
      photoExtensions[recordId] = extension.toLowerCase();
    }
    final createdPhotoFiles = <String>[];
    try {
      await db.transaction((txn) async {
        if (replaceExisting)
          await txn.delete(
            'children',
            where: 'parent_id=?',
            whereArgs: [parentId],
          );
        final ids = <String, String>{};
        for (final row in children) {
          final sourceId = row['id'] as String;
          final name = (row['name'] as String).trim();
          final dob = row['dob'] as String;
          final gender = row['gender'] as String;
          Map<String, Object?>? existing;
          if (!replaceExisting) {
            final match = await txn.query(
              'children',
              where:
                  'parent_id=? AND (id=? OR (name=? AND dob=? AND gender=?))',
              whereArgs: [parentId, sourceId, name, dob, gender],
              limit: 1,
            );
            if (match.isNotEmpty) existing = match.single;
          }
          String targetId;
          if (existing != null) {
            targetId = existing['id'] as String;
          } else {
            final collision = await txn.query(
              'children',
              columns: ['id'],
              where: 'id=?',
              whereArgs: [sourceId],
              limit: 1,
            );
            targetId = collision.isEmpty ? sourceId : _uuid.v4();
            await txn.insert('children', {
              'id': targetId,
              'parent_id': parentId,
              'name': name,
              'dob': dob,
              'gender': gender,
              'schedule_id': row['schedule_id'] ?? 'uip',
              'blood_group': row['blood_group'],
              'notes': row['notes'],
              'allergies': row['allergies'],
              'doctor_name': row['doctor_name'],
              'doctor_contact': row['doctor_contact'],
              'emergency_contact': row['emergency_contact'],
              'emergency_phone': row['emergency_phone'],
              'created_at':
                  row['created_at'] ?? DateTime.now().toIso8601String(),
              'updated_at': DateTime.now().toIso8601String(),
            });
          }
          ids[sourceId] = targetId;
        }
        for (final scheduleId in scheduleIds) {
          for (final vaccine in _schedule.parseSchedule(
            scheduleRules,
            scheduleId,
          )) {
            final existingRule = await txn.query(
              'vaccine_master',
              columns: ['id'],
              where: 'id=?',
              whereArgs: [vaccine.id],
              limit: 1,
            );
            if (existingRule.isNotEmpty) continue;
            await txn.insert('vaccine_master', {
              'id': vaccine.id,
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
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        }
        for (final row in records) {
          final childId = ids[row['child_id'] as String];
          if (childId == null) continue;
          final vaccine = await txn.query(
            'vaccine_master',
            columns: ['id'],
            where: 'id=?',
            whereArgs: [row['vaccine_id']],
            limit: 1,
          );
          if (vaccine.isEmpty)
            throw FormatException(
              'The installed schedule does not include a vaccine in this backup. Update the app schedule before restoring.',
            );
          final existingRecord = await txn.query(
            'vaccination_record',
            columns: ['id', 'photo_path'],
            where: 'child_id=? AND vaccine_id=?',
            whereArgs: [childId, row['vaccine_id']],
            limit: 1,
          );
          final photoBytes = photos[row['id'] as String];
          if (existingRecord.isNotEmpty) {
            final currentPhoto = existingRecord.single['photo_path'] as String?;
            if (photoBytes != null &&
                (currentPhoto == null || currentPhoto.isEmpty)) {
              final restoredPhotoPath = await _writeRestoredPhoto(
                photoBytes,
                photoExtensions[row['id'] as String] ?? '.jpg',
              );
              createdPhotoFiles.add(restoredPhotoPath);
              await txn.update(
                'vaccination_record',
                {'photo_path': restoredPhotoPath},
                where: 'id=?',
                whereArgs: [existingRecord.single['id']],
              );
            }
            continue;
          }
          final due = row['due_date'] as String;
          final given = row['given_date'] as String?;
          final status = given != null
              ? 'completed'
              : (DateTime.parse(due).isBefore(DateTime.now())
                    ? 'overdue'
                    : 'upcoming');
          final restoredRecordId = _uuid.v4();
          final restoredPhotoPath = photoBytes == null
              ? null
              : await _writeRestoredPhoto(
                  photoBytes,
                  photoExtensions[row['id'] as String] ?? '.jpg',
                  id: restoredRecordId,
                );
          if (restoredPhotoPath != null) {
            createdPhotoFiles.add(restoredPhotoPath);
          }
          await txn.insert('vaccination_record', {
            'id': restoredRecordId,
            'child_id': childId,
            'vaccine_id': row['vaccine_id'],
            'schedule_id': row['schedule_id'],
            'due_date': due,
            'given_date': given,
            'status': status,
            'hospital': row['hospital'],
            'batch_no': row['batch_no'],
            'photo_path': restoredPhotoPath,
            'created_at': row['created_at'] ?? DateTime.now().toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        for (final row in growthMeasurements) {
          final childId = ids[row['child_id'] as String];
          if (childId == null) continue;
          if (!replaceExisting) {
            final duplicate = await txn.query(
              'growth_measurement', columns: ['id'],
              where: 'child_id=? AND measured_at=? AND height_cm=? AND weight_kg=?',
              whereArgs: [childId, row['measured_at'], row['height_cm'], row['weight_kg']], limit: 1,
            );
            if (duplicate.isNotEmpty) continue;
          }
          await txn.insert('growth_measurement', {
            'id': _uuid.v4(), 'child_id': childId, 'measured_at': row['measured_at'],
            'height_cm': row['height_cm'], 'weight_kg': row['weight_kg'], 'notes': row['notes'],
            'created_at': row['created_at'] ?? DateTime.now().toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          });
        }
        final settings = payload['settings'];
        if (settings is Map) {
          await txn.update(
            'settings',
            {
              'language': settings['language'] ?? 'en',
              'schedule_id': settings['schedule_id'] ?? 'uip',
              'reminder_3_days': settings['reminder_3_days'] ?? 1,
              'reminder_1_day': settings['reminder_1_day'] ?? 1,
              'reminder_due_day': settings['reminder_due_day'] ?? 1,
              'theme_mode':
                  settings['theme_mode'] ??
                  ((settings['dark_mode'] as int? ?? 0) == 1
                      ? 'dark'
                      : 'light'),
              'dark_mode': settings['dark_mode'] ?? 0,
              'large_text': settings['large_text'] ?? 0,
            },
            where: 'parent_id=?',
            whereArgs: [parentId],
          );
        }
        await txn.update(
          'parents',
          {
            'name': parent['name'],
            'phone': parent['phone'],
            'language': parent['language'] ?? 'en',
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id=?',
          whereArgs: [parentId],
        );
      });
      if (previousPhotoPaths.isNotEmpty) {
        final documents = await _documentsDirectory();
        final photoRoot = p.normalize(
          p.join(documents.path, 'vaccination_cards'),
        );
        for (final storedPath in previousPhotoPaths) {
          final oldPath = p.normalize(storedPath);
          if (!p.isWithin(photoRoot, oldPath)) continue;
          try {
            await File(oldPath).delete();
          } catch (_) {}
        }
      }
    } catch (_) {
      for (final path in createdPhotoFiles) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<String> _writeRestoredPhoto(
    Uint8List bytes,
    String extension, {
    String? id,
  }) async {
    final documents = await _documentsDirectory();
    final photoDir = Directory(p.join(documents.path, 'vaccination_cards'));
    await photoDir.create(recursive: true);
    final path = p.join(photoDir.path, '${id ?? _uuid.v4()}$extension');
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  static Map<String, Object?> _map(Object? value, String label) {
    if (value is! Map) throw FormatException('Invalid $label.');
    final result = <String, Object?>{};
    value.forEach((key, item) => result[key.toString()] = item);
    return result;
  }

  static List<Map<String, Object?>> _list(Object? value, String label) {
    if (value is! List) throw FormatException('Invalid $label.');
    return value.map((row) => _map(row, label)).toList();
  }

  static void _validateRows(
    List<Map<String, Object?>> children,
    List<Map<String, Object?>> records,
  ) {
    final ids = <String>{};
    for (final row in children) {
      for (final key in ['id', 'name', 'dob', 'gender']) {
        if (row[key] is! String || (row[key] as String).trim().isEmpty)
          throw const FormatException(
            'A child profile in this backup is incomplete.',
          );
      }
      if (!['male', 'female', 'other'].contains(row['gender']))
        throw const FormatException('A child gender value is invalid.');
      try {
        DateTime.parse(row['dob'] as String);
      } catch (_) {
        throw const FormatException('A child birth date is invalid.');
      }
      ids.add(row['id'] as String);
    }
    for (final row in records) {
      if (row['id'] is! String ||
          (row['id'] as String).trim().isEmpty ||
          row['child_id'] is! String ||
          !ids.contains(row['child_id']) ||
          row['vaccine_id'] is! String ||
          row['due_date'] is! String)
        throw const FormatException(
          'A vaccination record in this backup is invalid.',
        );
      try {
        DateTime.parse(row['due_date'] as String);
        if (row['given_date'] is String)
          DateTime.parse(row['given_date'] as String);
      } catch (_) {
        throw const FormatException(
          'A vaccination date in this backup is invalid.',
        );
      }
    }
  }
}
