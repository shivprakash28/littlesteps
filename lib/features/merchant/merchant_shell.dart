import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../data/models/models.dart';
import '../../l10n/app_localizations.dart';
import '../vaccination/vaccination_screens.dart';

class MerchantShell extends ConsumerStatefulWidget {
  const MerchantShell({super.key});
  @override
  ConsumerState<MerchantShell> createState() => _MerchantShellState();
}

class _MerchantShellState extends ConsumerState<MerchantShell> {
  int _index = 0;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const [
          _MerchantDashboard(),
          _MerchantParentsPage(),
          _MerchantChildrenPage(),
          _MerchantVaccinationsPage(),
          _MerchantSettingsPage(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (v) => setState(() => _index = v),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.dashboard_outlined),
            selectedIcon: const Icon(Icons.dashboard_rounded),
            label: l.text('dashboard'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.people_outline),
            selectedIcon: const Icon(Icons.people_rounded),
            label: l.text('parents'),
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
            icon: const Icon(Icons.settings_outlined),
            selectedIcon: const Icon(Icons.settings_rounded),
            label: l.text('settings'),
          ),
        ],
      ),
    );
  }
}

class _MerchantDashboard extends ConsumerWidget {
  const _MerchantDashboard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final stats = ref.watch(merchantStatsProvider);
    final lastSync = ref.watch(merchantLastSyncProvider);
    final doses = ref.watch(
      merchantVaccinesProvider((query: '', status: 'all')),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(l.text('dashboard')),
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
          ref.invalidate(merchantStatsProvider);
          ref.invalidate(merchantLastSyncProvider);
          ref.invalidate(merchantVaccinesProvider);
          await ref.read(merchantStatsProvider.future);
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              l.text('communityOverview'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 5),
            Text(
              l.text('merchantLocalOnlyExplanation'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 15),
            stats.when(
              data: (s) => Column(
                children: [
                  Row(
                    children: [
                      _MetricCard(
                        label: l.text('parents'),
                        value: s['parents'] ?? 0,
                        icon: Icons.people_outline,
                        color: AppTheme.primary,
                      ),
                      const SizedBox(width: 9),
                      _MetricCard(
                        label: l.text('children'),
                        value: s['children'] ?? 0,
                        icon: Icons.child_care_outlined,
                        color: AppTheme.green,
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Row(
                    children: [
                      _MetricCard(
                        label: l.text('completedVaccinations'),
                        value: s['completed'] ?? 0,
                        icon: Icons.check_circle_outline,
                        color: AppTheme.green,
                      ),
                      const SizedBox(width: 9),
                      _MetricCard(
                        label: l.text('pendingVaccinations'),
                        value: s['upcoming'] ?? 0,
                        icon: Icons.schedule_outlined,
                        color: AppTheme.orange,
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  _MetricCard(
                    label: l.text('overdue'),
                    value: s['overdue'] ?? 0,
                    icon: Icons.warning_amber_rounded,
                    color: AppTheme.red,
                  ),
                ],
              ),
              loading: () => const LinearProgressIndicator(),
              error: (_, __) => Text(l.text('loadError')),
            ),
            const SizedBox(height: 8),
            lastSync.when(
              data: (value) => Text(value == null
                  ? 'Central server is not connected.'
                  : 'Last synchronized: ${DateFormat.yMMMd().add_jm().format(DateTime.parse(value).toLocal())}'),
              loading: () => const SizedBox.shrink(),
              error: (_, __) => const Text('Unable to connect to the central server.'),
            ),
            const SizedBox(height: 22),
            Text(
              'Recent and pending vaccinations',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            doses.when(
              data: (list) {
                final upcoming = list
                    .where(
                      (i) => i.status == 'overdue' || i.status == 'upcoming',
                    )
                    .take(12)
                    .toList();
                if (upcoming.isEmpty)
                  return Card(
                    child: ListTile(
                      leading: Icon(
                        Icons.check_circle_outline,
                        color: AppTheme.green,
                      ),
                      title: Text(l.text('noPendingVaccinations')),
                    ),
                  );
                return Column(
                  children: upcoming
                      .map((i) => _MerchantDoseTile(item: i))
                      .toList(),
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => Text(l.text('loadError')),
            ),
          ],
        ),
      ),
    );
  }
}

class _MerchantParentsPage extends ConsumerStatefulWidget {
  const _MerchantParentsPage();
  @override
  ConsumerState<_MerchantParentsPage> createState() =>
      _MerchantParentsPageState();
}

class _MerchantParentsPageState extends ConsumerState<_MerchantParentsPage> {
  final _search = TextEditingController();
  String _q = '';
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final data = ref.watch(merchantParentsProvider(_q));
    return Scaffold(
      appBar: AppBar(
        title: Text(l.text('parents')),
        actions: [
          IconButton(
            onPressed: () => _signOut(context, ref),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: l.text('search'),
                suffixIcon: _q.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _search.clear();
                          setState(() => _q = '');
                        },
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
          ),
          Expanded(
            child: data.when(
              data: (parents) => parents.isEmpty
                  ? Center(child: Text(l.text('noParentsFound')))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: parents.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 7),
                      itemBuilder: (context, index) {
                        final p = parents[index];
                        return Card(
                          child: ListTile(
                            leading: CircleAvatar(
                              backgroundColor: const Color(0xFFE8F2E8),
                              foregroundColor: AppTheme.primary,
                              child: Text(
                                (p['name'] as String)[0].toUpperCase(),
                              ),
                            ),
                            title: Text(p['name'] as String),
                            subtitle: Text(
                              '${p['email']} · ${p['children_count']} children',
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => _MerchantParentDetail(
                                  parentId: p['id'] as String,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => Center(child: Text(l.text('loadError'))),
            ),
          ),
        ],
      ),
    );
  }
}

class _MerchantParentDetail extends ConsumerWidget {
  const _MerchantParentDetail({required this.parentId});
  final String parentId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final results = ref.watch(merchantParentsProvider(''));
    final children = ref.watch(
      merchantChildrenProvider((query: '', status: 'all')),
    );
    return Scaffold(
      appBar: AppBar(title: Text(l.text('parent'))),
      body: results.when(
        data: (parents) {
          final found = _findParent(parents, parentId);
          if (found == null)
            return Center(child: Text(l.text('parentNotFound')));
          final family =
              children.value?.where((c) => c.parentId == parentId).toList() ??
              [];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.person_outline,
                    color: AppTheme.primary,
                  ),
                  title: Text(found['name'] as String),
                  subtitle: Text('${found['email']}\n${found['phone'] ?? ''}'),
                  isThreeLine: true,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                l.text('children'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 9),
              if (children.isLoading)
                const LinearProgressIndicator()
              else if (family.isEmpty)
                Text(l.text('noChildrenRegistered'))
              else
                ...family.map((c) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _ChildMerchantCard(child: c),
                  _AdminGrowthHistory(childId: c.id),
                ])),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => Center(child: Text(l.text('loadError'))),
      ),
    );
  }
}

class _AdminGrowthHistory extends ConsumerWidget {
  const _AdminGrowthHistory({required this.childId});
  final String childId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(merchantGrowthProvider(childId));
    return data.when(
      loading: () => const LinearProgressIndicator(),
      error: (_, __) => const SizedBox.shrink(),
      data: (rows) => rows.isEmpty ? const SizedBox.shrink() : Card(
        margin: const EdgeInsets.only(left: 12, right: 12, bottom: 12),
        child: ExpansionTile(
          leading: const Icon(Icons.monitor_weight_outlined),
          title: Text('Growth records · ${rows.length}'),
          children: rows.map((row) => ListTile(
            dense: true,
            title: Text('${row['height_cm']} cm · ${row['weight_kg']} kg'),
            subtitle: Text(DateFormat.yMMMd().format(DateTime.parse(row['measurement_date'] as String))),
          )).toList(),
        ),
      ),
    );
  }
}

class _MerchantChildrenPage extends ConsumerStatefulWidget {
  const _MerchantChildrenPage();
  @override
  ConsumerState<_MerchantChildrenPage> createState() =>
      _MerchantChildrenPageState();
}

class _MerchantChildrenPageState extends ConsumerState<_MerchantChildrenPage> {
  final _search = TextEditingController();
  String _q = '', _status = 'all', _age = 'all';
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final data = ref.watch(
      merchantChildrenProvider((query: _q, status: _status)),
    );
    return Scaffold(
      appBar: AppBar(title: Text(l.text('children'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: l.text('search'),
              ),
            ),
          ),
          _StatusFilter(
            value: _status,
            onChanged: (v) => setState(() => _status = v),
          ),
          _AgeFilter(value: _age, onChanged: (v) => setState(() => _age = v)),
          Expanded(
            child: data.when(
              data: (children) {
                final filtered = children
                    .where(
                      (c) =>
                          _age == 'all' ||
                          (_age == 'under1' && c.ageYears < 1) ||
                          (_age == '1to5' &&
                              c.ageYears >= 1 &&
                              c.ageYears < 5) ||
                          (_age == '5plus' && c.ageYears >= 5),
                    )
                    .toList();
                return filtered.isEmpty
                    ? Center(child: Text(l.text('noChildrenMatchFilters')))
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, index) =>
                            _ChildMerchantCard(child: filtered[index]),
                      );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => Center(child: Text(l.text('loadError'))),
            ),
          ),
        ],
      ),
    );
  }
}

class _AgeFilter extends StatelessWidget {
  const _AgeFilter({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(15, 0, 15, 5),
      child: Row(
        children:
            [
                  ['all', l.text('allAges')],
                  ['under1', l.text('under1')],
                  ['1to5', l.text('age1to4')],
                  ['5plus', l.text('age5plus')],
                ]
                .map(
                  (x) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(x[1]),
                      selected: value == x[0],
                      onSelected: (_) => onChanged(x[0]),
                    ),
                  ),
                )
                .toList(),
      ),
    );
  }
}

class _MerchantVaccinationsPage extends ConsumerStatefulWidget {
  const _MerchantVaccinationsPage();
  @override
  ConsumerState<_MerchantVaccinationsPage> createState() =>
      _MerchantVaccinationsPageState();
}

class _MerchantVaccinationsPageState
    extends ConsumerState<_MerchantVaccinationsPage> {
  final _search = TextEditingController();
  String _q = '', _status = 'all';
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final data = ref.watch(
      merchantVaccinesProvider((query: _q, status: _status)),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(l.text('vaccinations')),
        actions: [
          IconButton(
            tooltip: 'Export filtered CSV',
            onPressed: _export,
            icon: const Icon(Icons.file_download_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _q = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: l.text('search'),
              ),
            ),
          ),
          _StatusFilter(
            value: _status,
            onChanged: (v) => setState(() => _status = v),
          ),
          Expanded(
            child: data.when(
              data: (items) => items.isEmpty
                  ? Center(child: Text(l.text('noVaccinationsFound')))
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 7),
                      itemBuilder: (context, index) =>
                          _MerchantDoseTile(item: items[index]),
                    ),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => Center(child: Text(l.text('loadError'))),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _export() async {
    try {
      final items = await ref.read(
        merchantVaccinesProvider((query: _q, status: _status)).future,
      );
      final columns = [
        'Parent',
        'Child',
        'Vaccine',
        'Due date',
        'Given date',
        'Status',
        'Hospital',
        'Batch number',
      ];
      String csvValue(String? value) =>
          '"${(value ?? '').replaceAll('"', '""')}"';
      final lines = <String>[columns.map(csvValue).join(',')];
      for (final item in items) {
        lines.add(
          [
            item.parentName,
            item.childName,
            item.name,
            item.dueDate,
            item.givenDate,
            item.status,
            item.hospital,
            item.batchNo,
          ].map(csvValue).join(','),
        );
      }
      final text = '\uFEFF${lines.join('\r\n')}';
      final bytes = utf8.encode(text);
      await SharePlus.instance.share(
        ShareParams(
          title: 'Vaccination records CSV',
          subject: 'Device-local vaccination records',
          text:
              'This export contains only filtered records stored on this device.',
          files: [XFile.fromData(bytes, mimeType: 'text/csv')],
          fileNameOverrides: ['vaccination_records.csv'],
        ),
      );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).text('csvExportError')),
          ),
        );
    }
  }
}

class _MerchantChildDetail extends ConsumerWidget {
  const _MerchantChildDetail({required this.child});
  final ChildProfile child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final items = ref.watch(merchantChildVaccinesProvider(child.id));
    return Scaffold(
      appBar: AppBar(title: Text(child.name)),
      body: items.when(
        data: (list) {
          final completed = list.where((v) => v.status == 'completed').length,
              overdue = list.where((v) => v.status == 'overdue').length;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.child_care_rounded,
                    color: AppTheme.primary,
                  ),
                  title: Text(child.name),
                  subtitle: Text(
                    '${l.text('dateOfBirth')}: ${DateFormat.yMMMd(l.locale.languageCode).format(child.birthDate)} · ${child.ageYears} ${l.text('years')}\n${l.text('parent')}: ${child.parentName ?? ''} · ${child.parentEmail ?? ''} · ${child.parentPhone ?? ''}',
                  ),
                  isThreeLine: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _MetricCard(
                    label: l.text('completed'),
                    value: completed,
                    icon: Icons.check_circle_outline,
                    color: AppTheme.green,
                  ),
                  const SizedBox(width: 8),
                  _MetricCard(
                    label: l.text('overdue'),
                    value: overdue,
                    icon: Icons.warning_amber_rounded,
                    color: AppTheme.red,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                l.text('vaccinations'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 7),
              ...list.map((i) => _MerchantDoseTile(item: i)),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => Center(child: Text(l.text('loadError'))),
      ),
    );
  }
}

class _ChildMerchantCard extends StatelessWidget {
  const _ChildMerchantCard({required this.child});
  final ChildProfile child;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const CircleAvatar(
        backgroundColor: Color(0xFFE8F2E8),
        child: Icon(Icons.child_care, color: AppTheme.primary),
      ),
      title: Text(child.name),
      subtitle: Text(
        '${DateFormat.yMMMd(AppLocalizations.of(context).locale.languageCode).format(child.birthDate)} · ${child.ageYears} ${AppLocalizations.of(context).text('years')}\n${AppLocalizations.of(context).text('parent')}: ${child.parentName ?? ''}',
      ),
      isThreeLine: true,
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => _MerchantChildDetail(child: child)),
      ),
    ),
  );
}

class _MerchantDoseTile extends StatelessWidget {
  const _MerchantDoseTile({required this.item});
  final VaccinationItem item;
  @override
  Widget build(BuildContext context) {
    final color = switch (item.status) {
      'completed' => AppTheme.green,
      'overdue' => AppTheme.red,
      _ => AppTheme.orange,
    };
    return Card(
      child: ListTile(
        leading: Icon(switch (item.status) {
          'completed' => Icons.check_circle_outline,
          'overdue' => Icons.warning_amber_rounded,
          _ => Icons.schedule_outlined,
        }, color: color),
        title: Text(item.name),
        subtitle: Text(
          '${item.childName ?? ''} · ${item.parentName ?? ''}\n${DateFormat.yMMMd(AppLocalizations.of(context).locale.languageCode).format(DateTime.parse(item.dueDate))} · ${AppLocalizations.of(context).text(item.status)}',
        ),
        isThreeLine: true,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => VaccineDetailScreen(item: item, readOnly: true),
          ),
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });
  final String label;
  final int value;
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Expanded(
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 19),
            const SizedBox(height: 7),
            Text(
              '$value',
              style: Theme.of(
                context,
              ).textTheme.headlineSmall?.copyWith(color: color),
            ),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    ),
  );
}

class _StatusFilter extends StatelessWidget {
  const _StatusFilter({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(15, 8, 15, 7),
      child: Row(
        children:
            [
                  ['all', l.text('all')],
                  ['upcoming', l.text('upcoming')],
                  ['completed', l.text('completed')],
                  ['overdue', l.text('overdue')],
                ]
                .map(
                  (x) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(x[1]),
                      selected: value == x[0],
                      onSelected: (_) => onChanged(x[0]),
                    ),
                  ),
                )
                .toList(),
      ),
    );
  }
}

class _MerchantSettingsPage extends ConsumerWidget {
  const _MerchantSettingsPage();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final user = ref.watch(appControllerProvider).user;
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
            child: ListTile(
              leading: const Icon(
                Icons.admin_panel_settings_outlined,
                color: AppTheme.primary,
              ),
              title: Text(user?.email ?? ''),
              subtitle: Text(l.text('merchantMonitoringOnly')),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.shield_outlined, color: AppTheme.green),
              title: Text(l.text('privacy')),
              subtitle: Text(l.text('merchantLocalData')),
            ),
          ),
          FilledButton.icon(
            onPressed: () => _signOut(context, ref),
            icon: const Icon(Icons.logout_rounded),
            label: Text(l.text('logout')),
          ),
        ],
      ),
    );
  }
}

Future<void> _signOut(BuildContext context, WidgetRef ref) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(AppLocalizations.of(c).text('logout')),
      content: Text(AppLocalizations.of(c).text('signInAgainLocalRecords')),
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

Map<String, Object?>? _findParent(
  List<Map<String, Object?>> parents,
  String id,
) {
  for (final p in parents) {
    if (p['id'] == id) return p;
  }
  return null;
}
