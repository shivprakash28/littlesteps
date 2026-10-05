import 'dart:convert';
import 'package:flutter/services.dart';
import '../../data/models/models.dart';

class VaccinationScheduleService {
  Future<Map<String, Object?>> loadRules() async =>
      (jsonDecode(
                await rootBundle.loadString(
                  'assets/data/vaccine_schedule.json',
                ),
              )
              as Map)
          .cast<String, Object?>();

  List<VaccineMaster> parseSchedule(
    Map<String, Object?> root,
    String scheduleId,
  ) {
    final schedules = (root['schedules'] as Map).cast<String, Object?>();
    final schedule = (schedules[scheduleId] as Map).cast<String, Object?>();
    final source = <String>[
      (schedule['sourceOrganization'] as String?) ?? '',
      (schedule['sourceTitle'] as String?) ??
          (schedule['scheduleName'] as String? ?? ''),
      (schedule['sourceDate'] as String?) ?? '',
      ...((schedule['sources'] as List)
          .map((s) => (s as Map)['url'])
          .whereType<String>()),
    ].where((part) => part.isNotEmpty).join(' · ');
    final events = schedule['events'] as List;
    final result = <VaccineMaster>[];
    for (final eventValue in events) {
      final event = (eventValue as Map).cast<String, Object?>();
      final age = (event['age'] as Map).cast<String, Object?>();
      final targetAge = _parseAge(age);
      if (targetAge == null)
        throw FormatException(
          'Schedule event ${event['id']} has no supported age.',
        );
      final range = (event['ageRange'] as Map?)?.cast<String, Object?>();
      final eventMinimum = event['minimumAge'] as Map?;
      final eventMaximum = event['maximumAge'] as Map?;
      final items = event['items'] as List;
      for (var i = 0; i < items.length; i++) {
        final item = (items[i] as Map).cast<String, Object?>();
        final minAge = _parseAge(
          item['minimumAge'] as Map? ??
              range?['minimum'] as Map? ??
              eventMinimum,
        );
        final maxAge = _parseAge(
          item['maximumAge'] as Map? ??
              range?['maximum'] as Map? ??
              eventMaximum,
        );
        final name = item['name'] as String;
        final doseMatch = RegExp(r'(\d+)(?!.*\d)').firstMatch(name);
        final disease =
            (item['disease'] as String?) ?? (item['protects'] as String? ?? '');
        final nameLower = name.toLowerCase();
        // JE is included only for children in endemic districts. Core UIP vaccines
        // remain part of the schedule even when local availability varies.
        final inferredOptional = nameLower.startsWith('je-');
        result.add(
          VaccineMaster(
            // Explicit JSON IDs survive item reordering and insertion. The
            // positional fallback keeps older schedule assets compatible.
            id: (item['id'] as String?) ?? '${scheduleId}_${event['id']}_$i',
            scheduleId: scheduleId,
            name: name,
            shortName: (item['shortName'] as String?) ?? name,
            disease: disease,
            doseNumber:
                (item['doseNumber'] as int?) ??
                int.tryParse(doseMatch?.group(1) ?? '') ??
                1,
            ageType: targetAge['type'] as String,
            dueOffset: targetAge['offset'] as int,
            ageLabel: event['window'] as String,
            protects: (item['protects'] as String?) ?? disease,
            notes: (item['notes'] as String?) ?? '',
            sideEffects: (item['commonSideEffects'] as String?) ?? '',
            source: source,
            isOptional: (item['optional'] as bool?) ?? inferredOptional,
            applicability: (item['applicability'] as String?) ?? '',
            minimumIntervalDays: (item['minimumIntervalDays'] as int?) ?? 0,
            minimumAgeType: minAge?['type'] as String?,
            minimumAgeOffset: minAge?['offset'] as int?,
            maximumAgeType: maxAge?['type'] as String?,
            maximumAgeOffset: maxAge?['offset'] as int?,
          ),
        );
      }
    }
    return result;
  }

  DateTime calculateDueDate(DateTime dob, VaccineMaster vaccine) {
    final date = DateTime(dob.year, dob.month, dob.day);
    final target = _addAge(date, vaccine.ageType, vaccine.dueOffset);
    final minimumType = vaccine.minimumAgeType,
        minimumOffset = vaccine.minimumAgeOffset;
    if (minimumType == null || minimumOffset == null) return target;
    final earliest = _addAge(date, minimumType, minimumOffset);
    return earliest.isAfter(target) ? earliest : target;
  }

  /// Earliest framework date from an explicitly configured minimum interval.
  /// A zero interval means no catch-up interval is configured in the data.
  DateTime? earliestDateAfterPreviousDose(
    DateTime previousGiven,
    VaccineMaster nextRule,
  ) {
    if (nextRule.minimumIntervalDays <= 0) return null;
    final previous = DateTime(
      previousGiven.year,
      previousGiven.month,
      previousGiven.day,
    );
    return previous.add(Duration(days: nextRule.minimumIntervalDays));
  }

  DateTime dueDateRespectingMinimumInterval(
    DateTime nominalDue,
    DateTime previousGiven,
    VaccineMaster nextRule,
  ) {
    final nominal = DateTime(nominalDue.year, nominalDue.month, nominalDue.day);
    final earliest = earliestDateAfterPreviousDose(previousGiven, nextRule);
    return earliest != null && earliest.isAfter(nominal) ? earliest : nominal;
  }

  DateTime? maximumRecommendedAgeDate(DateTime dob, VaccineMaster vaccine) {
    final type = vaccine.maximumAgeType, offset = vaccine.maximumAgeOffset;
    if (type == null || offset == null) return null;
    return _addAge(DateTime(dob.year, dob.month, dob.day), type, offset);
  }

  bool isWithinRecommendedAgeRange(
    DateTime dob,
    DateTime date,
    VaccineMaster vaccine,
  ) {
    final day = DateTime(date.year, date.month, date.day);
    final minType = vaccine.minimumAgeType,
        minOffset = vaccine.minimumAgeOffset;
    final earliest = minType == null || minOffset == null
        ? DateTime(dob.year, dob.month, dob.day)
        : _addAge(dob, minType, minOffset);
    final latest = maximumRecommendedAgeDate(dob, vaccine);
    return !day.isBefore(earliest) && (latest == null || !day.isAfter(latest));
  }

  DateTime _addAge(DateTime date, String type, int offset) {
    if (type == 'days') return date.add(Duration(days: offset));
    if (type == 'weeks') return date.add(Duration(days: offset * 7));
    if (type != 'months' && type != 'years')
      throw ArgumentError.value(type, 'type', 'Unsupported schedule age unit');
    final months = type == 'years' ? offset * 12 : offset;
    final index = date.year * 12 + date.month - 1 + months;
    final year = index ~/ 12, month = index % 12 + 1;
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, date.day > lastDay ? lastDay : date.day);
  }

  Map<String, Object?>? _parseAge(Object? value) {
    if (value is! Map || value.isEmpty) return null;
    const units = {'days', 'weeks', 'months', 'years'};
    for (final entry in value.entries) {
      final key = entry.key.toString();
      final unit = key.startsWith('min')
          ? key.substring(3).toLowerCase()
          : key.startsWith('max')
          ? key.substring(3).toLowerCase()
          : key;
      if (units.contains(unit) && entry.value is int)
        return {'type': unit, 'offset': entry.value as int};
    }
    return null;
  }

  String statusFor(
    DateTime dueDate, {
    DateTime? givenDate,
    DateTime? overdueAfter,
    DateTime? asOf,
  }) {
    if (givenDate != null) return 'completed';
    final today = asOf ?? DateTime.now();
    final date = DateTime(today.year, today.month, today.day);
    final overdueBoundary =
        overdueAfter != null && overdueAfter.isAfter(dueDate)
        ? overdueAfter
        : dueDate;
    return DateTime(
          overdueBoundary.year,
          overdueBoundary.month,
          overdueBoundary.day,
        ).isBefore(date)
        ? 'overdue'
        : 'upcoming';
  }

  String catchUpMessage(VaccinationItem dose) => dose.status == 'overdue'
      ? 'This dose appears overdue. Catch-up schedules should be confirmed with a qualified healthcare professional.'
      : 'Confirm timing with a qualified healthcare professional.';
}
