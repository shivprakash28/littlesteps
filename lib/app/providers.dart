import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/database/database_helper.dart';
import '../core/notifications/notification_service.dart';
import '../data/models/models.dart';
import '../data/repositories/auth_repository.dart';
import '../data/repositories/vaccination_repository.dart';
import '../data/services/otp_auth_api.dart';
import '../data/services/central_sync_service.dart';
import '../features/schedule/schedule_service.dart';
import '../features/backup/backup_service.dart';
import '../features/auth/app_lock_service.dart';

final databaseProvider = Provider<DatabaseHelper>(
  (ref) => DatabaseHelper.instance,
);
final notificationServiceProvider = Provider<NotificationService>(
  (ref) => NotificationService(ref.read(databaseProvider)),
);
final scheduleServiceProvider = Provider<VaccinationScheduleService>(
  (ref) => VaccinationScheduleService(),
);
final otpAuthApiProvider = Provider<OtpAuthApi>(
  (ref) => OtpAuthApi.fromEnvironment(),
);
final centralSyncServiceProvider = Provider<CentralSyncService>(
  (ref) => CentralSyncService(baseUrl: CentralSyncService.configuredBaseUrl),
);
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(
    ref.read(databaseProvider),
    otpAuthApi: ref.read(otpAuthApiProvider),
  ),
);
final vaccinationRepositoryProvider = Provider<VaccinationRepository>(
  (ref) => VaccinationRepository(
    ref.read(databaseProvider),
    ref.read(scheduleServiceProvider),
    centralSync: ref.read(centralSyncServiceProvider),
    tokenProvider: (parentId) =>
        ref.read(authRepositoryProvider).centralParentToken(parentId),
  ),
);
final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(
    ref.read(databaseProvider),
    ref.read(scheduleServiceProvider),
  ),
);
final appLockServiceProvider = Provider<AppLockService>(
  (ref) => AppLockService(),
);
final appControllerProvider = NotifierProvider<AppController, AppState>(
  AppController.new,
);
final parentChildrenProvider = FutureProvider.autoDispose<List<ChildProfile>>((
  ref,
) async {
  final s = ref.watch(appControllerProvider);
  if (s.user?.role != UserRole.parent) return [];
  return ref.watch(vaccinationRepositoryProvider).childrenForParent(s.user!.id);
});
final childVaccinesProvider = FutureProvider.autoDispose<List<VaccinationItem>>(
  (ref) async {
    final s = ref.watch(appControllerProvider);
    final c = s.selectedChild;
    if (s.user?.role != UserRole.parent || c == null) return [];
    return ref
        .watch(vaccinationRepositoryProvider)
        .vaccinationsForChild(c.id, parentId: s.user!.id);
  },
);
final childGrowthProvider =
    FutureProvider.autoDispose<List<Map<String, Object?>>>((ref) async {
      final s = ref.watch(appControllerProvider);
      if (s.user?.role != UserRole.parent || s.selectedChild == null) return [];
      return ref
          .watch(vaccinationRepositoryProvider)
          .growthHistory(s.selectedChild!.id, parentId: s.user!.id);
    });
final childVaccinesByIdProvider = FutureProvider.autoDispose
    .family<List<VaccinationItem>, String>((ref, id) async {
      final s = ref.watch(appControllerProvider);
      if (s.user?.role != UserRole.parent || !s.children.any((c) => c.id == id))
        return [];
      return ref
          .watch(vaccinationRepositoryProvider)
          .vaccinationsForChild(id, parentId: s.user!.id);
    });
final parentStatsProvider = FutureProvider.autoDispose<Map<String, int>>((
  ref,
) async {
  final s = ref.watch(appControllerProvider);
  final child = s.selectedChild;
  if (s.user?.role != UserRole.parent || child == null) {
    return {'total': 0, 'completed': 0, 'upcoming': 0, 'overdue': 0};
  }
  return ref
      .watch(vaccinationRepositoryProvider)
      .vaccinationStatsForChild(child.id, parentId: s.user!.id);
});
final merchantStatsProvider = FutureProvider.autoDispose<Map<String, int>>((
  ref,
) async {
  final token = await ref.read(authRepositoryProvider).centralAdminToken();
  if (token != null) {
    final data = await ref
        .read(centralSyncServiceProvider)
        .adminGet('/api/admin/dashboard', token);
    return {
      for (final key in [
        'parents',
        'children',
        'completed',
        'upcoming',
        'overdue',
      ])
        key: (data[key] as num?)?.toInt() ?? 0,
    };
  }
  return ref.watch(vaccinationRepositoryProvider).merchantStats();
});
final merchantLastSyncProvider = FutureProvider.autoDispose<String?>((
  ref,
) async {
  final token = await ref.read(authRepositoryProvider).centralAdminToken();
  if (token == null) return null;
  final data = await ref
      .read(centralSyncServiceProvider)
      .adminGet('/api/admin/dashboard', token);
  return data['last_sync_at'] as String?;
});
final merchantParentsProvider = FutureProvider.autoDispose
    .family<List<Map<String, Object?>>, String>((ref, query) async {
      final token = await ref.read(authRepositoryProvider).centralAdminToken();
      if (token == null)
        return ref
            .watch(vaccinationRepositoryProvider)
            .parentsForMerchant(query: query);
      final result = await ref
          .read(centralSyncServiceProvider)
          .adminGet('/api/admin/parents', token, query: query);
      return (result['data'] as List)
          .map((e) => Map<String, Object?>.from(e as Map))
          .toList();
    });
final merchantChildProvider = FutureProvider.autoDispose
    .family<ChildProfile?, String>((ref, id) async {
      final token = await ref.read(authRepositoryProvider).centralAdminToken();
      if (token == null)
        return ref.watch(vaccinationRepositoryProvider).childForMerchant(id);
      final result = await ref
          .read(centralSyncServiceProvider)
          .adminGet('/api/admin/children', token);
      final rows = (result['data'] as List).map(
        (e) => Map<String, Object?>.from(e as Map),
      );
      for (final row in rows) {
        if (row['id'] == id) return ChildProfile.fromMap(row);
      }
      return null;
    });
final merchantChildVaccinesProvider = FutureProvider.autoDispose
    .family<List<VaccinationItem>, String>((ref, id) async {
      final token = await ref.read(authRepositoryProvider).centralAdminToken();
      if (token == null)
        return ref
            .watch(vaccinationRepositoryProvider)
            .vaccinationsForMerchantChild(id);
      final result = await ref
          .read(centralSyncServiceProvider)
          .adminGet('/api/admin/vaccinations', token);
      return (result['data'] as List)
          .map((e) => _centralVaccine(Map<String, Object?>.from(e as Map)))
          .where((e) => e.childId == id)
          .toList();
    });
final merchantChildrenProvider = FutureProvider.autoDispose
    .family<List<ChildProfile>, ({String query, String status})>((
      ref,
      f,
    ) async {
      final token = await ref.read(authRepositoryProvider).centralAdminToken();
      if (token == null)
        return ref
            .watch(vaccinationRepositoryProvider)
            .allChildrenForMerchant(query: f.query, status: f.status);
      final result = await ref
          .read(centralSyncServiceProvider)
          .adminGet('/api/admin/children', token, query: f.query);
      return (result['data'] as List)
          .map((e) => ChildProfile.fromMap(Map<String, Object?>.from(e as Map)))
          .toList();
    });
final merchantVaccinesProvider = FutureProvider.autoDispose
    .family<List<VaccinationItem>, ({String query, String status})>((
      ref,
      f,
    ) async {
      final token = await ref.read(authRepositoryProvider).centralAdminToken();
      if (token == null)
        return ref
            .watch(vaccinationRepositoryProvider)
            .allVaccinationsForMerchant(query: f.query, status: f.status);
      final result = await ref
          .read(centralSyncServiceProvider)
          .adminGet('/api/admin/vaccinations', token, query: f.query);
      final items = (result['data'] as List)
          .map((e) => _centralVaccine(Map<String, Object?>.from(e as Map)))
          .toList();
      return f.status == 'all'
          ? items
          : items.where((e) => e.status == f.status).toList();
    });
final merchantGrowthProvider = FutureProvider.autoDispose
    .family<List<Map<String, Object?>>, String>((ref, childId) async {
      final token = await ref.read(authRepositoryProvider).centralAdminToken();
      if (token == null) return [];
      final result = await ref
          .read(centralSyncServiceProvider)
          .adminGet('/api/admin/growth', token);
      return (result['data'] as List)
          .map((e) => Map<String, Object?>.from(e as Map))
          .where((e) => e['child_id'] == childId)
          .toList();
    });

VaccinationItem _centralVaccine(Map<String, Object?> row) =>
    VaccinationItem.fromMap({
      ...row,
      'record_id': row['id'],
      'name': row['vaccine_name'],
      'disease': '',
      'protects': '',
      'notes': '',
      'age_label': row['schedule_id'] ?? '',
      'is_optional': 0,
      'applicability': '',
      'side_effects': '',
    });

class AppState {
  const AppState({
    this.ready = false,
    this.busy = false,
    this.user,
    this.children = const [],
    this.selectedChildId,
    this.language = 'en',
    this.scheduleId = 'uip',
    this.reminders = const ReminderPreferences(),
  });
  final bool ready, busy;
  final AppUser? user;
  final List<ChildProfile> children;
  final String? selectedChildId;
  final String language, scheduleId;
  final ReminderPreferences reminders;
  ChildProfile? get selectedChild {
    for (final c in children) {
      if (c.id == selectedChildId) return c;
    }
    return children.isEmpty ? null : children.first;
  }

  AppState copyWith({
    bool? ready,
    bool? busy,
    AppUser? user,
    bool clearUser = false,
    List<ChildProfile>? children,
    String? selectedChildId,
    bool clearSelectedChild = false,
    String? language,
    String? scheduleId,
    ReminderPreferences? reminders,
  }) => AppState(
    ready: ready ?? this.ready,
    busy: busy ?? this.busy,
    user: clearUser ? null : (user ?? this.user),
    children: children ?? this.children,
    selectedChildId: clearSelectedChild
        ? null
        : (selectedChildId ?? this.selectedChildId),
    language: language ?? this.language,
    scheduleId: scheduleId ?? this.scheduleId,
    reminders: reminders ?? this.reminders,
  );
}

class AppController extends Notifier<AppState> {
  AuthRepository get _auth => ref.read(authRepositoryProvider);
  VaccinationRepository get _vaccines =>
      ref.read(vaccinationRepositoryProvider);

  // Notifications are a convenience provided by the operating system. A
  // denied permission or unavailable notification plugin must never make a
  // local database write appear to fail.
  Future<void> _rescheduleNotificationsBestEffort() async {
    try {
      await ref.read(notificationServiceProvider).rescheduleAll();
    } catch (_) {
      // Data remains saved; reminders can be retried from Settings or startup.
    }
  }

  @override
  AppState build() => const AppState();

  Future<void> initialize() async {
    state = state.copyWith(busy: true);
    try {
      await ref.read(databaseProvider).database;
      await _vaccines.seedVaccineMaster();
      await _auth.ensureMerchantSeed();
      // Notifications are optional OS integration. A device that blocks them
      // must still be able to use the offline tracker.
      try {
        await ref.read(notificationServiceProvider).initialize();
        await ref.read(notificationServiceProvider).rescheduleAll();
      } catch (_) {
        // The reminder settings screen can be used to retry after permissions
        // or platform services become available.
      }
      final user = await _auth.restoreSession();
      if (user == null) {
        state = state.copyWith(ready: true, busy: false, clearUser: true);
      } else {
        await _activate(user);
      }
    } catch (_) {
      state = state.copyWith(ready: true, busy: false, clearUser: true);
      rethrow;
    }
  }

  Future<void> parentLogin(String email, String password) async {
    state = state.copyWith(busy: true);
    try {
      final user = await _auth.loginParent(email, password);
      await _auth.saveSession(user);
      await _activate(user);
    } catch (_) {
      state = state.copyWith(busy: false);
      rethrow;
    }
  }

  Future<void> merchantLogin(String email, String password) async {
    state = state.copyWith(busy: true);
    try {
      final user = await _auth.loginMerchant(email, password);
      await _auth.saveSession(user);
      await _activate(user);
    } catch (_) {
      state = state.copyWith(busy: false);
      rethrow;
    }
  }

  Future<void> registerParent({
    required String name,
    required String email,
    required String password,
    required String firstChildName,
    required DateTime firstChildDob,
    required String firstChildGender,
    required String phone,
    required String registrationVerificationReference,
    String language = 'en',
  }) async {
    state = state.copyWith(busy: true);
    try {
      final user = await _auth.registerParent(
        name: name,
        email: email,
        password: password,
        phone: phone,
        registrationVerificationReference: registrationVerificationReference,
        language: language,
      );
      await _auth.saveSession(user);
      await _activate(user);
      await addChild(
        name: firstChildName,
        dob: firstChildDob,
        gender: firstChildGender,
      );
    } catch (_) {
      state = state.copyWith(busy: false);
      rethrow;
    }
  }

  Future<void> _activate(AppUser user) async {
    if (user.role == UserRole.parent) {
      await _vaccines.syncParentNow(user.id);
      final children = await _vaccines.childrenForParent(user.id);
      final p = await _vaccines.reminderSettings(user.id);
      state = state.copyWith(
        ready: true,
        busy: false,
        user: user,
        children: children,
        selectedChildId: children.isNotEmpty ? children.first.id : null,
        language: (p?['language'] as String?) ?? user.language,
        scheduleId: (p?['schedule_id'] as String?) ?? 'uip',
        reminders: ReminderPreferences.fromMap(p),
      );
    } else {
      state = state.copyWith(
        ready: true,
        busy: false,
        user: user,
        children: const [],
        clearSelectedChild: true,
        language: 'en',
      );
    }
  }

  Future<void> signOut() async {
    await _auth.signOut();
    state = state.copyWith(
      ready: true,
      busy: false,
      clearUser: true,
      children: const [],
      clearSelectedChild: true,
    );
  }

  void setWelcomeLanguage(String language) {
    if (state.user == null) state = state.copyWith(language: language);
  }

  Future<void> selectChild(String id) async {
    if (state.children.any((c) => c.id == id))
      state = state.copyWith(selectedChildId: id);
  }

  Future<void> reloadChildren() async {
    final u = state.user;
    if (u?.role != UserRole.parent) return;
    final children = await _vaccines.childrenForParent(u!.id);
    state = state.copyWith(
      children: children,
      selectedChildId: children.any((c) => c.id == state.selectedChildId)
          ? state.selectedChildId
          : children.isNotEmpty
          ? children.first.id
          : null,
      clearSelectedChild: children.isEmpty,
    );
  }

  Future<void> updateChild(ChildProfile child) async {
    final u = state.user;
    if (u?.role != UserRole.parent || child.parentId != u!.id)
      throw StateError('Parent access required.');
    await _vaccines.updateChild(child);
    await reloadChildren();
    await _rescheduleNotificationsBestEffort();
  }

  Future<void> addChild({
    required String name,
    required DateTime dob,
    required String gender,
    String? bloodGroup,
    String? notes,
    String? allergies,
    String? emergencyContact,
    String? emergencyPhone,
    String? doctorName,
    String? doctorContact,
  }) async {
    final u = state.user;
    if (u == null || u.role != UserRole.parent)
      throw StateError('Only a parent can add a child.');
    state = state.copyWith(busy: true);
    try {
      final c = await _vaccines.addChild(
        parentId: u.id,
        name: name,
        dob: dob,
        gender: gender,
        scheduleId: state.scheduleId,
        bloodGroup: bloodGroup,
        notes: notes,
        allergies: allergies,
        emergencyContact: emergencyContact,
        emergencyPhone: emergencyPhone,
        doctorName: doctorName,
        doctorContact: doctorContact,
      );
      final children = await _vaccines.childrenForParent(u.id);
      state = state.copyWith(
        busy: false,
        children: children,
        selectedChildId: c.id,
      );
      await _rescheduleNotificationsBestEffort();
    } catch (_) {
      state = state.copyWith(busy: false);
      rethrow;
    }
  }

  Future<List<VaccinationItem>> childVaccines(String childId) async {
    final u = state.user;
    if (u?.role != UserRole.parent) throw StateError('Parent access required.');
    return _vaccines.vaccinationsForChild(childId, parentId: u!.id);
  }

  Future<void> saveGiven({
    required VaccinationItem item,
    required DateTime givenDate,
    String hospital = '',
    String batchNo = '',
    String? photoPath,
  }) async {
    final u = state.user;
    if (u?.role != UserRole.parent) throw StateError('Parent access required.');
    await _vaccines.markGiven(
      recordId: item.recordId,
      childId: item.childId,
      parentId: u!.id,
      givenDate: givenDate,
      hospital: hospital,
      batchNo: batchNo,
      photoPath: photoPath,
    );
    await _rescheduleNotificationsBestEffort();
    await reloadChildren();
  }

  Future<bool> requestNotificationPermission() async {
    final result = await ref
        .read(notificationServiceProvider)
        .requestPermission();
    if (result) await ref.read(notificationServiceProvider).rescheduleAll();
    return result;
  }

  Future<void> updateSettings({
    String? language,
    String? scheduleId,
    bool? threeDays,
    bool? oneDay,
    bool? dueDay,
    String? themeMode,
    bool? largeText,
  }) async {
    final u = state.user;
    if (u?.role != UserRole.parent) throw StateError('Parent access required.');
    final next = ReminderPreferences(
      threeDays: threeDays ?? state.reminders.threeDays,
      oneDay: oneDay ?? state.reminders.oneDay,
      dueDay: dueDay ?? state.reminders.dueDay,
      themeMode: themeMode ?? state.reminders.themeMode,
      largeText: largeText ?? state.reminders.largeText,
    );
    final lang = language ?? state.language;
    final schedule = scheduleId ?? state.scheduleId;
    await _vaccines.updateReminderSettings(
      u!.id,
      language: lang,
      scheduleId: schedule,
      threeDays: next.threeDays,
      oneDay: next.oneDay,
      dueDay: next.dueDay,
      themeMode: next.themeMode,
      largeText: next.largeText,
    );
    state = state.copyWith(
      language: lang,
      scheduleId: schedule,
      reminders: next,
    );
    await _rescheduleNotificationsBestEffort();
  }
}
