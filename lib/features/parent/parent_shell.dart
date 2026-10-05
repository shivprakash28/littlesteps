import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../data/models/models.dart';
import '../../l10n/app_localizations.dart';
import '../vaccination/vaccination_screens.dart';
import '../vaccination/pdf_card_service.dart';
import '../backup/backup_restore_card.dart';
import '../growth/growth_screen.dart';
import '../vaccination/vaccination_qr.dart';

class ParentShell extends ConsumerStatefulWidget {
  const ParentShell({super.key});
  @override
  ConsumerState<ParentShell> createState() => _ParentShellState();
}

class _ParentShellState extends ConsumerState<ParentShell> {
  int _index = 0;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final pages = [
      const _ParentHome(),
      const _ChildrenPage(),
      const _VaccinationsPage(),
      const _RecordsPage(),
      const _SettingsPage(),
    ];
    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home_rounded),
            label: l.text('home'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.child_care_outlined),
            selectedIcon: const Icon(Icons.child_care_rounded),
            label: l.text('children'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.vaccines_outlined),
            selectedIcon: const Icon(Icons.vaccines_rounded),
            label: l.text('vaccinations'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.assignment_outlined),
            selectedIcon: const Icon(Icons.assignment_rounded),
            label: l.text('records'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_outlined),
            selectedIcon: const Icon(Icons.settings_rounded),
            label: l.text('settings'),
          ),
        ],
      ),
    );
  }
}

class _ParentHome extends ConsumerWidget {
  const _ParentHome();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final s = ref.watch(appControllerProvider);
    final user = s.user!;
    final children = ref.watch(parentChildrenProvider);
    final stats = ref.watch(parentStatsProvider);
    final doses = ref.watch(childVaccinesProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          l.text('hello').replaceAll('{name}', user.name.split(' ').first),
        ),
        actions: [
          IconButton(
            tooltip: l.text('logout'),
            onPressed: () => _signOut(context, ref),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(parentChildrenProvider);
          ref.invalidate(parentStatsProvider);
          ref.invalidate(childVaccinesProvider);
          await ref.read(parentChildrenProvider.future);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 26),
          children: [
            Text(
              l.text('yourChildren'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 12),
            children.when(
              data: (list) => list.isEmpty
                  ? _EmptyChildren(onAdd: () => _addChild(context))
                  : Column(
                      children: [
                        ...list.map(
                          (c) => _ChildCard(
                            child: c,
                            onTap: () => ref
                                .read(appControllerProvider.notifier)
                                .selectChild(c.id),
                          ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () => _addChild(context),
                          icon: const Icon(Icons.add_rounded),
                          label: Text(l.text('addChild')),
                        ),
                      ],
                    ),
              loading: () => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (_, __) => _errorCard(
                context,
                () => ref.invalidate(parentChildrenProvider),
              ),
            ),
            if (s.selectedChild != null) ...[
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${s.selectedChild!.name} · ${s.selectedChild!.ageYears} ${l.text(s.selectedChild!.ageYears == 1 ? 'year' : 'years')}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  Icon(Icons.expand_more, color: AppTheme.primary),
                ],
              ),
              if (children.value?.length case final count? when count > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    l.text('tapChildSchedule'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              const SizedBox(height: 13),
              stats.when(
                data: (v) => Row(
                  children: [
                    _StatTile(
                      label: l.text('upcoming'),
                      count: v['upcoming'] ?? 0,
                      color: AppTheme.orange,
                      icon: Icons.event_available_outlined,
                    ),
                    const SizedBox(width: 9),
                    _StatTile(
                      label: l.text('completed'),
                      count: v['completed'] ?? 0,
                      color: AppTheme.green,
                      icon: Icons.check_circle_outline,
                    ),
                    const SizedBox(width: 9),
                    _StatTile(
                      label: l.text('overdue'),
                      count: v['overdue'] ?? 0,
                      color: AppTheme.red,
                      icon: Icons.warning_amber_rounded,
                    ),
                  ],
                ),
                loading: () => const LinearProgressIndicator(),
                error: (_, __) => const SizedBox.shrink(),
              ),
              const SizedBox(height: 17),
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.show_chart,
                    color: AppTheme.primary,
                  ),
                  title: const Text('Growth tracker'),
                  subtitle: const Text(
                    'Height and weight history for this child',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const GrowthScreen()),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _ProgressCard(
                child: s.selectedChild!,
                items: doses.value ?? const [],
                loading: doses.isLoading,
              ),
              const SizedBox(height: 16),
              doses.when(
                data: (items) {
                  final next =
                      items
                          .where(
                            (i) =>
                                i.status == 'upcoming' || i.status == 'overdue',
                          )
                          .toList()
                        ..sort((a, b) => a.dueDate.compareTo(b.dueDate));
                  if (next.isEmpty)
                    return _InfoCard(
                      icon: Icons.celebration_outlined,
                      title: l.text('allDosesRecorded'),
                      subtitle: l.text('noPendingDoses'),
                    );
                  return _DoseTile(
                    item: next.first,
                    onTap: () => _openDose(context, next.first),
                  );
                },
                loading: () => const LinearProgressIndicator(),
                error: (_, __) => const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _addChild(BuildContext context) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => const AddChildScreen()),
  );
  void _openDose(BuildContext context, VaccinationItem item) => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => VaccineDetailScreen(item: item)),
  );
}

class _ChildrenPage extends ConsumerWidget {
  const _ChildrenPage();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final children = ref.watch(parentChildrenProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.text('children')),
        actions: [
          IconButton(
            onPressed: () => _signOut(context, ref),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const AddChildScreen()),
        ),
        icon: const Icon(Icons.add_rounded),
        label: Text(l.text('addChild')),
      ),
      body: children.when(
        data: (list) => list.isEmpty
            ? _EmptyChildren(
                onAdd: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AddChildScreen()),
                ),
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: list
                    .map(
                      (c) => _ChildCard(
                        child: c,
                        onTap: () => ref
                            .read(appControllerProvider.notifier)
                            .selectChild(c.id),
                      ),
                    )
                    .toList(),
              ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) =>
            _errorCard(context, () => ref.invalidate(parentChildrenProvider)),
      ),
    );
  }
}

class _VaccinationsPage extends ConsumerStatefulWidget {
  const _VaccinationsPage();
  @override
  ConsumerState<_VaccinationsPage> createState() => _VaccinationsPageState();
}

class _VaccinationsPageState extends ConsumerState<_VaccinationsPage> {
  String _filter = 'all';
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final s = ref.watch(appControllerProvider);
    final child = s.selectedChild;
    final items = ref.watch(childVaccinesProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.text('vaccinations')),
        actions: [
          if (child != null)
            IconButton(
              tooltip: 'QR vaccination card',
              onPressed: () async {
                final list = await ref.read(childVaccinesProvider.future);
                if (context.mounted)
                  await VaccinationQrCard.show(context, child, list);
              },
              icon: const Icon(Icons.qr_code_2),
            ),
          if (child != null)
            IconButton(
              tooltip: l.text('printPdf'),
              onPressed: () => PdfCardService.printCard(context, ref, child),
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
          if (child != null)
            IconButton(
              tooltip: 'Share PDF',
              onPressed: () => PdfCardService.shareCard(context, ref, child),
              icon: const Icon(Icons.share_outlined),
            ),
          IconButton(
            onPressed: () => _signOut(context, ref),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: child == null
          ? _EmptyChildren(
              onAdd: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AddChildScreen()),
              ),
            )
          : items.when(
              data: (list) {
                final shown = list
                    .where((x) => _filter == 'all' || x.status == _filter)
                    .toList();
                return Column(
                  children: [
                    if (s.children.length > 1)
                      _ChildSelector(
                        children: s.children,
                        selected: child,
                        onSelect: (id) => ref
                            .read(appControllerProvider.notifier)
                            .selectChild(id),
                      ),
                    _FilterRow(
                      value: _filter,
                      onChanged: (v) => setState(() => _filter = v),
                    ),
                    Expanded(
                      child: shown.isEmpty
                          ? Center(child: Text(l.text('emptyRecords')))
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                              itemCount: shown.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, i) => _DoseTile(
                                item: shown[i],
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        VaccineDetailScreen(item: shown[i]),
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ],
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => _errorCard(
                context,
                () => ref.invalidate(childVaccinesProvider),
              ),
            ),
    );
  }
}

class _RecordsPage extends ConsumerWidget {
  const _RecordsPage();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final s = ref.watch(appControllerProvider);
    final items = ref.watch(childVaccinesProvider);
    final child = s.selectedChild;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.text('records')),
        actions: [
          if (child != null)
            IconButton(
              onPressed: () => PdfCardService.printCard(context, ref, child),
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
          IconButton(
            onPressed: () => _signOut(context, ref),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: items.when(
        data: (list) {
          final done = list.where((x) => x.status == 'completed').toList();
          if (done.isEmpty)
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.assignment_outlined,
                    size: 44,
                    color: AppTheme.green,
                  ),
                  const SizedBox(height: 12),
                  Text(l.text('emptyRecords')),
                  const SizedBox(height: 12),
                  Text(
                    l.text('privacy'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            );
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: done.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) => _DoseTile(
              item: done[i],
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => VaccineDetailScreen(item: done[i]),
                ),
              ),
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) =>
            _errorCard(context, () => ref.invalidate(childVaccinesProvider)),
      ),
    );
  }
}

class _SettingsPage extends ConsumerWidget {
  const _SettingsPage();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appControllerProvider);
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.text('settings')),
        actions: [
          IconButton(
            onPressed: () => _signOut(context, ref),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(
                    Icons.language_rounded,
                    color: AppTheme.primary,
                  ),
                  title: Text(l.text('language')),
                  subtitle: Text(
                    'English · हिन्दी · ಕನ್ನಡ · मराठी · தமிழ் · తెలుగు',
                  ),
                  trailing: DropdownButton<String>(
                    value: s.language,
                    underline: const SizedBox.shrink(),
                    items: [
                      DropdownMenuItem(value: 'en', child: Text('English')),
                      DropdownMenuItem(value: 'hi', child: Text('हिन्दी')),
                      DropdownMenuItem(value: 'kn', child: Text('ಕನ್ನಡ')),
                      DropdownMenuItem(value: 'mr', child: Text('मराठी')),
                      DropdownMenuItem(value: 'ta', child: Text('தமிழ்')),
                      DropdownMenuItem(value: 'te', child: Text('తెలుగు')),
                    ],
                    onChanged: (v) {
                      if (v != null)
                        ref
                            .read(appControllerProvider.notifier)
                            .updateSettings(language: v);
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.vaccines_outlined,
                    color: AppTheme.primary,
                  ),
                  title: Text(l.text('defaultSchedule')),
                  subtitle: Text(
                    s.scheduleId == 'uip'
                        ? l.text('indiaNationalSchedule')
                        : l.text('iapAcvip2025Schedule'),
                  ),
                  trailing: DropdownButton<String>(
                    value: s.scheduleId,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 'uip', child: Text('UIP')),
                      DropdownMenuItem(value: 'iap', child: Text('IAP')),
                    ],
                    onChanged: (v) {
                      if (v != null)
                        ref
                            .read(appControllerProvider.notifier)
                            .updateSettings(scheduleId: v);
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.notifications_active_outlined,
                    color: AppTheme.primary,
                  ),
                  title: Text(l.text('reminderSettings')),
                  subtitle: Text(l.text('notificationPermission')),
                  trailing: TextButton(
                    onPressed: () async {
                      final enabled = await ref
                          .read(appControllerProvider.notifier)
                          .requestNotificationPermission();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            l.text(
                              enabled
                                  ? 'notificationsEnabled'
                                  : 'notificationsDenied',
                            ),
                          ),
                        ),
                      );
                    },
                    child: Text(l.text('enableNotifications')),
                  ),
                ),
                const Divider(height: 1),
                _ReminderSwitch(
                  label: l.text('threeDays'),
                  value: s.reminders.threeDays,
                  onChanged: (v) => ref
                      .read(appControllerProvider.notifier)
                      .updateSettings(threeDays: v),
                ),
                _ReminderSwitch(
                  label: l.text('oneDay'),
                  value: s.reminders.oneDay,
                  onChanged: (v) => ref
                      .read(appControllerProvider.notifier)
                      .updateSettings(oneDay: v),
                ),
                _ReminderSwitch(
                  label: l.text('dueDay'),
                  value: s.reminders.dueDay,
                  onChanged: (v) => ref
                      .read(appControllerProvider.notifier)
                      .updateSettings(dueDay: v),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.dark_mode_outlined,
                    color: AppTheme.primary,
                  ),
                  title: Text(l.text('appearance')),
                  trailing: DropdownButton<String>(
                    value: s.reminders.themeMode,
                    underline: const SizedBox.shrink(),
                    items: [
                      DropdownMenuItem(
                        value: 'system',
                        child: Text(l.text('system')),
                      ),
                      DropdownMenuItem(
                        value: 'light',
                        child: Text(l.text('light')),
                      ),
                      DropdownMenuItem(
                        value: 'dark',
                        child: Text(l.text('dark')),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null)
                        ref
                            .read(appControllerProvider.notifier)
                            .updateSettings(themeMode: v);
                    },
                  ),
                ),
                SwitchListTile(
                  secondary: const Icon(
                    Icons.text_fields_rounded,
                    color: AppTheme.primary,
                  ),
                  title: Text(l.text('largerText')),
                  subtitle: Text(l.text('increaseTextSize')),
                  value: s.reminders.largeText,
                  onChanged: (v) => ref
                      .read(appControllerProvider.notifier)
                      .updateSettings(largeText: v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 13),
          const BackupRestoreCard(),
          const SizedBox(height: 8),
          const _AppLockSettingsTile(),
          const SizedBox(height: 13),
          Card(
            child: ListTile(
              leading: const Icon(Icons.shield_outlined, color: AppTheme.green),
              title: Text(l.text('privacy')),
              subtitle: Text(l.text('coreOffline')),
              isThreeLine: true,
            ),
          ),
          const SizedBox(height: 13),
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.menu_book_outlined,
                color: AppTheme.primary,
              ),
              title: Text(l.text('scheduleSources')),
              subtitle: Text(l.text('scheduleSourcesHelp')),
              onTap: () => _showScheduleSources(context, ref, s.scheduleId),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.compare_arrows_rounded,
                color: AppTheme.primary,
              ),
              title: Text(l.text('compareSchedule')),
              subtitle: Text(l.text('compareScheduleHelp')),
              onTap: () => _showScheduleComparison(context, ref),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(
                Icons.medical_information_outlined,
                color: AppTheme.orange,
              ),
              title: Text(l.text('medicalDisclaimer')),
              subtitle: Text(l.text('medicalDisclaimerBody')),
              isThreeLine: true,
            ),
          ),
          const SizedBox(height: 13),
          Card(
            child: ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(s.user?.name ?? ''),
              subtitle: Text(s.user?.email ?? ''),
              trailing: TextButton(
                onPressed: () => _signOut(context, ref),
                child: Text(l.text('logout')),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _changeAppLock(
  BuildContext context,
  WidgetRef ref,
  bool enable,
) async {
  final svc = ref.read(appLockServiceProvider);
  if (!enable) {
    await svc.disable();
    return;
  }
  final a = TextEditingController(), b = TextEditingController();
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Set app PIN'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: a,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            decoration: const InputDecoration(labelText: '6-digit PIN'),
          ),
          TextField(
            controller: b,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            decoration: const InputDecoration(labelText: 'Confirm PIN'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (result == true) {
    if (a.text.length != 6 || a.text != b.text) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('PINs must match and contain 6 digits.'),
          ),
        );
    } else
      await svc.setPin(a.text);
  }
  a.dispose();
  b.dispose();
}

class _AppLockSettingsTile extends ConsumerStatefulWidget {
  const _AppLockSettingsTile();
  @override
  ConsumerState<_AppLockSettingsTile> createState() =>
      _AppLockSettingsTileState();
}

class _AppLockSettingsTileState extends ConsumerState<_AppLockSettingsTile> {
  late Future<bool> _enabled;
  @override
  void initState() {
    super.initState();
    _enabled = ref.read(appLockServiceProvider).enabled;
  }

  @override
  Widget build(BuildContext context) => Card(
    child: FutureBuilder<bool>(
      future: _enabled,
      builder: (context, snapshot) => SwitchListTile(
        secondary: const Icon(Icons.lock_outline),
        title: const Text('App lock PIN'),
        subtitle: Text(
          snapshot.data == true
              ? 'Enabled · locks when you leave the app'
              : 'Protect this app with a 6-digit PIN',
        ),
        value: snapshot.data ?? false,
        onChanged: (value) async {
          await _changeAppLock(context, ref, value);
          setState(() => _enabled = ref.read(appLockServiceProvider).enabled);
        },
      ),
    ),
  );
}

class AddChildScreen extends ConsumerStatefulWidget {
  const AddChildScreen({super.key, this.existing});
  final ChildProfile? existing;
  @override
  ConsumerState<AddChildScreen> createState() => _AddChildScreenState();
}

class _AddChildScreenState extends ConsumerState<AddChildScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(),
      _blood = TextEditingController(),
      _notes = TextEditingController(),
      _allergies = TextEditingController(),
      _emergency = TextEditingController(),
      _emergencyPhone = TextEditingController(),
      _doctor = TextEditingController(),
      _doctorPhone = TextEditingController();
  DateTime? _dob;
  String? _gender;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    final child = widget.existing;
    if (child != null) {
      _name.text = child.name;
      _blood.text = child.bloodGroup ?? '';
      _notes.text = child.notes ?? '';
      _allergies.text = child.allergies ?? '';
      _emergency.text = child.emergencyContact ?? '';
      _emergencyPhone.text = child.emergencyPhone ?? '';
      _doctor.text = child.doctorName ?? '';
      _doctorPhone.text = child.doctorContact ?? '';
      _dob = child.birthDate;
      _gender = child.gender;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _blood.dispose();
    _notes.dispose();
    _allergies.dispose();
    _emergency.dispose();
    _emergencyPhone.dispose();
    _doctor.dispose();
    _doctorPhone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final s = ref.watch(appControllerProvider);
    final editing = widget.existing != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? l.text('editChildDetails') : l.text('addChild')),
      ),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                l.text('childName'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 17),
              TextFormField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: l.text('childName'),
                  prefixIcon: const Icon(Icons.child_care_outlined),
                ),
                validator: (v) => v == null || v.trim().isEmpty
                    ? l.text('enterChildName')
                    : null,
              ),
              const SizedBox(height: 13),
              InkWell(
                onTap: _pickDob,
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: l.text('dateOfBirth'),
                    prefixIcon: const Icon(Icons.calendar_month_outlined),
                    errorText: _dob == null
                        ? l.text('chooseDateOfBirth')
                        : null,
                  ),
                  child: Text(
                    _dob == null
                        ? l.text('selectDate')
                        : DateFormat.yMMMd(s.language).format(_dob!),
                  ),
                ),
              ),
              const SizedBox(height: 13),
              DropdownButtonFormField<String>(
                initialValue: _gender,
                decoration: InputDecoration(
                  labelText: l.text('gender'),
                  prefixIcon: const Icon(Icons.wc_outlined),
                ),
                items: [
                  DropdownMenuItem(value: 'male', child: Text(l.text('male'))),
                  DropdownMenuItem(
                    value: 'female',
                    child: Text(l.text('female')),
                  ),
                  DropdownMenuItem(
                    value: 'other',
                    child: Text(l.text('other')),
                  ),
                ],
                validator: (v) => v == null ? l.text('chooseGender') : null,
                onChanged: (v) => setState(() => _gender = v),
              ),
              const SizedBox(height: 13),
              TextField(
                controller: _blood,
                decoration: InputDecoration(
                  labelText: l.text('bloodGroupOptional'),
                  prefixIcon: Icon(Icons.bloodtype_outlined),
                ),
              ),
              const SizedBox(height: 13),
              TextField(
                controller: _notes,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: l.text('notesOptional'),
                  alignLabelWithHint: true,
                  prefixIcon: Icon(Icons.notes_rounded),
                ),
              ),
              const SizedBox(height: 13),
              TextField(
                controller: _allergies,
                decoration: InputDecoration(
                  labelText: l.text('allergiesOptional'),
                  prefixIcon: Icon(Icons.warning_amber_outlined),
                ),
              ),
              const SizedBox(height: 13),
              TextField(
                controller: _emergency,
                decoration: InputDecoration(
                  labelText: l.text('emergencyContactName'),
                  prefixIcon: Icon(Icons.contact_phone_outlined),
                ),
              ),
              const SizedBox(height: 13),
              TextField(
                controller: _emergencyPhone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: l.text('emergencyContactPhone'),
                ),
              ),
              const SizedBox(height: 13),
              TextField(
                controller: _doctor,
                decoration: InputDecoration(
                  labelText: l.text('doctorOrClinicOptional'),
                  prefixIcon: Icon(Icons.medical_services_outlined),
                ),
              ),
              const SizedBox(height: 13),
              TextField(
                controller: _doctorPhone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: l.text('doctorPhoneOptional'),
                ),
              ),
              const SizedBox(height: 25),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_rounded),
                label: Text(
                  editing ? l.text('saveChanges') : l.text('addChild'),
                ),
              ),
              if (!editing) ...[
                const SizedBox(height: 12),
                Text(
                  l
                      .text('scheduleCreated')
                      .replaceAll('{schedule}', s.scheduleId.toUpperCase()),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickDob() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime(now.year - 1, now.month, now.day),
      firstDate: DateTime(1900),
      lastDate: now,
    );
    if (d != null) setState(() => _dob = d);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _dob == null) {
      setState(() {});
      return;
    }
    setState(() => _saving = true);
    try {
      final existing = widget.existing;
      if (existing == null) {
        await ref
            .read(appControllerProvider.notifier)
            .addChild(
              name: _name.text,
              dob: _dob!,
              gender: _gender!,
              bloodGroup: _optional(_blood.text),
              notes: _optional(_notes.text),
              allergies: _optional(_allergies.text),
              emergencyContact: _optional(_emergency.text),
              emergencyPhone: _optional(_emergencyPhone.text),
              doctorName: _optional(_doctor.text),
              doctorContact: _optional(_doctorPhone.text),
            );
      } else {
        final updated = ChildProfile(
          id: existing.id,
          parentId: existing.parentId,
          name: _name.text.trim(),
          dob:
              '${_dob!.year.toString().padLeft(4, '0')}-${_dob!.month.toString().padLeft(2, '0')}-${_dob!.day.toString().padLeft(2, '0')}',
          gender: _gender!,
          scheduleId: existing.scheduleId,
          bloodGroup: _optional(_blood.text),
          notes: _optional(_notes.text),
          allergies: _optional(_allergies.text),
          emergencyContact: _optional(_emergency.text),
          emergencyPhone: _optional(_emergencyPhone.text),
          doctorName: _optional(_doctor.text),
          doctorContact: _optional(_doctorPhone.text),
        );
        await ref.read(appControllerProvider.notifier).updateChild(updated);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ArgumentError
                  ? e.message.toString()
                  : AppLocalizations.of(context).text('childSaveError'),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _optional(String value) => value.trim().isEmpty ? null : value.trim();
}

class _ChildCard extends ConsumerWidget {
  const _ChildCard({required this.child, required this.onTap});
  final ChildProfile child;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final selected =
        ref.watch(appControllerProvider).selectedChildId == child.id;
    final items = ref.watch(childVaccinesByIdProvider(child.id));
    final upcoming =
        items.value
            ?.where((x) => x.status == 'upcoming' || x.status == 'overdue')
            .toList() ??
        [];
    upcoming.sort((a, b) => a.dueDate.compareTo(b.dueDate));
    final next = upcoming.isEmpty ? null : upcoming.first;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: selected
                        ? const Color(0xFFE0EEE1)
                        : const Color(0xFFF1F3EF),
                    foregroundColor: AppTheme.primary,
                    child: Text(
                      child.name.trim().isEmpty
                          ? '?'
                          : child.name.trim()[0].toUpperCase(),
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          child.name,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          '${DateFormat.yMMMd().format(child.birthDate)} · ${child.ageYears} years · ${child.gender}',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    const Icon(Icons.check_circle, color: AppTheme.green),
                ],
              ),
              const SizedBox(height: 13),
              items.when(
                data: (list) {
                  final total = list.length,
                      done = list.where((x) => x.status == 'completed').length;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            l.text('progress'),
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          Text(
                            '$done / $total',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      LinearProgressIndicator(
                        value: total == 0 ? 0 : done / total,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(5),
                        backgroundColor: const Color(0xFFE8EEE7),
                        color: AppTheme.green,
                      ),
                      const SizedBox(height: 11),
                      Text(
                        next == null
                            ? 'All listed doses recorded'
                            : '${l.text('nextVaccine')}: ${next.name} · ${l.text('dueDate')}: ${DateFormat.yMMMd().format(DateTime.parse(next.dueDate))}',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  );
                },
                loading: () => const LinearProgressIndicator(),
                error: (_, __) => const SizedBox.shrink(),
              ),
              _EmergencyInfoButton(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmergencyInfoButton extends StatelessWidget {
  const _EmergencyInfoButton({required this.child});
  final ChildProfile child;
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            '${child.name} · ${AppLocalizations.of(context).text('emergencyInfo')}',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _emergencyFact(context, 'bloodGroupLabel', child.bloodGroup),
                _emergencyFact(context, 'allergiesLabel', child.allergies),
                _emergencyFact(context, 'doctorClinicLabel', child.doctorName),
                _emergencyFact(
                  context,
                  'doctorContactLabel',
                  child.doctorContact,
                ),
                _emergencyFact(
                  context,
                  'emergencyContactLabel',
                  child.emergencyContact,
                ),
                _emergencyFact(
                  context,
                  'emergencyPhoneLabel',
                  child.emergencyPhone,
                ),
                _emergencyFact(context, 'notesLabel', child.notes),
              ].whereType<Widget>().toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => AddChildScreen(existing: child),
                ),
              ),
              child: Text(AppLocalizations.of(context).text('editDetails')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(AppLocalizations.of(context).text('close')),
            ),
            FilledButton.icon(
              onPressed: () =>
                  PdfCardService.shareEmergencyCard(context, child),
              icon: const Icon(Icons.share_outlined),
              label: Text(
                AppLocalizations.of(context).text('shareEmergencyCard'),
              ),
            ),
          ],
        ),
      ),
      icon: const Icon(Icons.health_and_safety_outlined),
      label: Text(AppLocalizations.of(context).text('emergencyInfo')),
    ),
  );
}

Widget? _emergencyFact(BuildContext context, String labelKey, String? value) =>
    value == null || value.trim().isEmpty
    ? null
    : Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text('${AppLocalizations.of(context).text(labelKey)}: $value'),
      );

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({
    required this.child,
    required this.items,
    required this.loading,
  });
  final ChildProfile child;
  final List<VaccinationItem> items;
  final bool loading;
  @override
  Widget build(BuildContext context) {
    final total = items.length,
        done = items.where((i) => i.status == 'completed').length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppLocalizations.of(context).text('progress'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Text(
                  '$done/${loading ? '…' : total}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: total == 0 ? 0 : done / total,
              minHeight: 7,
              borderRadius: BorderRadius.circular(8),
              color: AppTheme.green,
              backgroundColor: const Color(0xFFE9EFE8),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.count,
    required this.color,
    required this.icon,
  });
  final String label;
  final int count;
  final Color color;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Expanded(
    child: Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 9),
        child: Column(
          children: [
            Icon(icon, color: color, size: 19),
            const SizedBox(height: 6),
            Text(
              '$count',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(color: color),
            ),
            Text(
              label,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    ),
  );
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
  final IconData icon;
  final String title, subtitle;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(icon, color: AppTheme.green),
      title: Text(title),
      subtitle: Text(subtitle),
    ),
  );
}

class _EmptyChildren extends StatelessWidget {
  const _EmptyChildren({required this.onAdd});
  final VoidCallback onAdd;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.child_care_rounded, size: 48, color: AppTheme.green),
          const SizedBox(height: 12),
          Text(
            AppLocalizations.of(context).text('noChildren'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: Text(AppLocalizations.of(context).text('addFirstChild')),
          ),
        ],
      ),
    ),
  );
}

class _DoseTile extends StatelessWidget {
  const _DoseTile({required this.item, required this.onTap});
  final VaccinationItem item;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final color = switch (item.status) {
      'completed' => AppTheme.green,
      'overdue' => AppTheme.red,
      _ => AppTheme.orange,
    };
    final icon = switch (item.status) {
      'completed' => Icons.check_circle_outline,
      'overdue' => Icons.warning_amber_rounded,
      _ => Icons.schedule_rounded,
    };
    final l = AppLocalizations.of(context);
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: .12),
          child: Icon(icon, color: color, size: 20),
        ),
        title: Text(item.name, style: Theme.of(context).textTheme.titleMedium),
        subtitle: Text(
          '${l.text(item.status)} · ${DateFormat.yMMMd().format(DateTime.parse(item.dueDate))}${item.givenDate == null ? '' : ' · ${DateFormat.yMMMd().format(DateTime.parse(item.givenDate!))}'}',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
      ),
    );
  }
}

class _ChildSelector extends StatelessWidget {
  const _ChildSelector({
    required this.children,
    required this.selected,
    required this.onSelect,
  });
  final List<ChildProfile> children;
  final ChildProfile selected;
  final ValueChanged<String> onSelect;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: DropdownButtonFormField<String>(
      initialValue: selected.id,
      decoration: InputDecoration(
        labelText: AppLocalizations.of(context).text('children'),
      ),
      items: children
          .map((c) => DropdownMenuItem(value: c.id, child: Text(c.name)))
          .toList(),
      onChanged: (id) {
        if (id != null) onSelect(id);
      },
    ),
  );
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 5),
      child: Row(
        children:
            [
                  ['all', l.text('all')],
                  ['upcoming', l.text('upcoming')],
                  ['overdue', l.text('overdue')],
                  ['completed', l.text('completed')],
                ]
                .map(
                  (f) => Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: ChoiceChip(
                      label: Text(f[1]),
                      selected: value == f[0],
                      onSelected: (_) => onChanged(f[0]),
                    ),
                  ),
                )
                .toList(),
      ),
    );
  }
}

class _ReminderSwitch extends StatelessWidget {
  const _ReminderSwitch({
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => SwitchListTile(
    title: Text(label, style: Theme.of(context).textTheme.bodyLarge),
    value: value,
    activeThumbColor: AppTheme.primary,
    onChanged: onChanged,
  );
}

Widget _errorCard(BuildContext context, VoidCallback retry) => Center(
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.error_outline, color: AppTheme.red),
      const SizedBox(height: 8),
      Text(AppLocalizations.of(context).text('loadError')),
      TextButton(
        onPressed: retry,
        child: Text(AppLocalizations.of(context).text('tryAgain')),
      ),
    ],
  ),
);
Future<void> _signOut(BuildContext context, WidgetRef ref) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(AppLocalizations.of(c).text('logout')),
      content: Text(AppLocalizations.of(c).text('signInAgain')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: Text(AppLocalizations.of(c).text('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text(AppLocalizations.of(c).text('logout')),
        ),
      ],
    ),
  );
  if (ok == true) await ref.read(appControllerProvider.notifier).signOut();
}

Future<void> _showScheduleSources(
  BuildContext context,
  WidgetRef ref,
  String scheduleId,
) async {
  try {
    final root = await ref.read(scheduleServiceProvider).loadRules();
    final schedules = root['schedules'] as Map;
    final schedule = schedules[scheduleId] as Map;
    final sources = (schedule['sources'] as List).cast<Map>();
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          schedule['scheduleName'] as String? ??
              AppLocalizations.of(context).text('scheduleSources'),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(schedule['version'] as String? ?? ''),
              const SizedBox(height: 10),
              for (final source in sources) ...[
                Text(
                  source['name'] as String? ??
                      AppLocalizations.of(context).text('scheduleReference'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                SelectableText(source['url'] as String? ?? ''),
                const SizedBox(height: 10),
              ],
              Text(
                schedule['disclaimer'] as String? ??
                    AppLocalizations.of(
                      context,
                    ).text('confirmScheduleWithClinician'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppLocalizations.of(context).text('close')),
          ),
        ],
      ),
    );
  } catch (_) {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).text('scheduleReferencesUnavailable'),
          ),
        ),
      );
  }
}

Future<void> _showScheduleComparison(
  BuildContext context,
  WidgetRef ref,
) async {
  try {
    final root = await ref.read(scheduleServiceProvider).loadRules();
    final schedules = root['schedules'] as Map;
    final sections = <Widget>[];
    for (final id in ['uip', 'iap']) {
      final schedule = schedules[id] as Map;
      final events = (schedule['events'] as List).cast<Map>();
      sections.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                schedule['scheduleName'] as String,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                schedule['version'] as String? ?? '',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              for (final event in events)
                Text(
                  '${event['window']}: ${(event['items'] as List).map((item) => (item as Map)['name']).join(', ')}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              const SizedBox(height: 8),
              Text(
                schedule['disclaimer'] as String? ?? '',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          AppLocalizations.of(context).text('scheduleComparisonTitle'),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...sections,
                const Divider(),
                Text(
                  AppLocalizations.of(
                    context,
                  ).text('confirmScheduleWithClinician'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppLocalizations.of(context).text('close')),
          ),
        ],
      ),
    );
  } catch (_) {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).text('scheduleComparisonUnavailable'),
          ),
        ),
      );
  }
}
