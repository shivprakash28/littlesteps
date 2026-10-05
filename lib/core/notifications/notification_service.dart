import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:sqflite/sqflite.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../../core/database/database_helper.dart';

class NotificationService {
  NotificationService(this._database);
  final DatabaseHelper _database;
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    tzdata.initializeTimeZones();
    try {
      final zone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zone.identifier));
    } catch (_) {
      tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
    }
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    _initialized = true;
  }

  Future<bool> requestPermission() async {
    await initialize();
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.requestNotificationsPermission() ?? false;
  }

  Future<void> rescheduleAll() async {
    await initialize();
    final db = await _database.database;
    await _plugin.cancelAll();
    final rows = await db.rawQuery(
      '''SELECT vr.id AS record_id,vr.due_date,c.id AS child_id,c.name AS child_name,p.id AS parent_id,p.language,
      s.reminder_3_days,s.reminder_1_day,s.reminder_due_day,vm.name AS vaccine_name
      FROM vaccination_record vr JOIN children c ON c.id=vr.child_id JOIN parents p ON p.id=c.parent_id
      JOIN settings s ON s.parent_id=p.id JOIN vaccine_master vm ON vm.id=vr.vaccine_id
      WHERE vr.given_date IS NULL ORDER BY vr.due_date''',
    );
    final today = DateTime.now();
    final now = tz.TZDateTime.now(tz.local);
    await db.delete('reminder');
    for (final row in rows) {
      final due = DateTime.parse(row['due_date'] as String);
      final daysToDue = DateTime(
        due.year,
        due.month,
        due.day,
      ).difference(DateTime(today.year, today.month, today.day)).inDays;
      if (daysToDue < 0) continue;
      final options = [
        (3, '3_days', 'reminder_3_days'),
        (1, '1_day', 'reminder_1_day'),
        (0, 'due_day', 'reminder_due_day'),
      ];
      for (final option in options) {
        if (row[option.$3] != 1) continue;
        final reminderDay = DateTime(
          due.year,
          due.month,
          due.day,
        ).subtract(Duration(days: option.$1));
        final fire = tz.TZDateTime(
          tz.local,
          reminderDay.year,
          reminderDay.month,
          reminderDay.day,
          9,
        );
        if (!fire.isAfter(now)) continue;
        final id = _stableId('${row['record_id']}:${option.$2}');
        final delta = option.$1;
        final child = row['child_name'] as String;
        final vaccine = row['vaccine_name'] as String;
        final copy = vaccinationReminderCopy(
          language: row['language'] as String? ?? 'en',
          childName: child,
          vaccineName: vaccine,
          daysToDue: delta,
        );
        await _plugin.zonedSchedule(
          id: id,
          title: copy.title,
          body: copy.body,
          scheduledDate: fire,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'vaccination_reminders',
              'Vaccination reminders',
              channelDescription: 'Reminders for upcoming child vaccinations',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: '${row['child_id']}|${row['record_id']}',
        );
        await db.insert('reminder', {
          'id': '$id',
          'vaccination_record_id': row['record_id'],
          'reminder_date': fire.toIso8601String(),
          'reminder_type': option.$2,
          'is_sent': 0,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }

  Future<void> cancelRecord(String recordId) async {
    await initialize();
    final db = await _database.database;
    final rows = await db.query(
      'reminder',
      columns: ['id'],
      where: 'vaccination_record_id=?',
      whereArgs: [recordId],
    );
    for (final r in rows) {
      await _plugin.cancel(id: int.tryParse(r['id'] as String) ?? 0);
    }
    await db.delete(
      'reminder',
      where: 'vaccination_record_id=?',
      whereArgs: [recordId],
    );
  }

  Future<void> cancelAll() async {
    await initialize();
    await _plugin.cancelAll();
    final db = await _database.database;
    await db.delete('reminder');
  }

  int _stableId(String input) {
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }
}

({String title, String body}) vaccinationReminderCopy({
  required String language,
  required String childName,
  required String vaccineName,
  required int daysToDue,
}) {
  switch (language) {
    case 'hi':
      return (
        title: 'टीकाकरण अनुस्मारक',
        body: daysToDue == 0
            ? 'आज $childName को $vaccineName की खुराक देनी है।'
            : '$childName को $vaccineName की खुराक $daysToDue दिन में देनी है।',
      );
    case 'kn':
      return (
        title: 'ಲಸಿಕೆ ಜ್ಞಾಪನೆ',
        body: daysToDue == 0
            ? 'ಇಂದು $childName ಅವರಿಗೆ $vaccineName ಲಸಿಕೆ ನೀಡಬೇಕಾಗಿದೆ.'
            : '$childName ಅವರಿಗೆ $vaccineName ಲಸಿಕೆ ಇನ್ನೂ $daysToDue ದಿನಗಳಲ್ಲಿ ನೀಡಬೇಕಾಗಿದೆ.',
      );
    default:
      return (
        title: 'Vaccination Reminder',
        body: daysToDue == 0
            ? '$childName’s $vaccineName vaccination is due today.'
            : '$vaccineName is due in $daysToDue day${daysToDue == 1 ? '' : 's'} for $childName.',
      );
  }
}
