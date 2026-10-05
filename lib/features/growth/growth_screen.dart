import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';

class GrowthScreen extends ConsumerWidget {
  const GrowthScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appControllerProvider);
    final child = state.selectedChild;
    final records = ref.watch(childGrowthProvider);
    return Scaffold(
      appBar: AppBar(title: Text('Growth · ${child?.name ?? ''}')),
      floatingActionButton: child == null ? null : FloatingActionButton.extended(
        onPressed: () => _edit(context, ref), icon: const Icon(Icons.add), label: const Text('Add measurement')),
      body: child == null ? const Center(child: Text('Add a child to track growth.')) : records.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (rows) => ListView(padding: const EdgeInsets.all(16), children: [
          Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Measurements over time', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6), const Text('For personal tracking only. No percentiles or medical assessment.'),
            const SizedBox(height: 14), SizedBox(height: 190, child: rows.length < 2
              ? const Center(child: Text('Add at least two measurements to see a trend.'))
              : _GrowthChart(rows: rows)),
          ]))),
          const SizedBox(height: 12), Text('History', style: Theme.of(context).textTheme.titleLarge),
          if (rows.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('No measurements saved yet.')),
          ...rows.reversed.map((r) => Card(child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.monitor_weight_outlined)),
            title: Text('${r['height_cm']} cm  ·  ${r['weight_kg']} kg'),
            subtitle: Text('${DateFormat.yMMMd().format(DateTime.parse(r['measured_at'] as String))}${(r['notes'] as String?)?.isNotEmpty == true ? '\n${r['notes']}' : ''}'),
            isThreeLine: (r['notes'] as String?)?.isNotEmpty == true,
            onTap: () => _edit(context, ref, row: r),
            trailing: IconButton(tooltip: 'Delete measurement', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(context, ref, r)),
          ))),
        ]),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, {Map<String,Object?>? row}) async {
    final state = ref.read(appControllerProvider); final child = state.selectedChild; final user = state.user;
    if (child == null || user == null) return;
    final height = TextEditingController(text: row?['height_cm']?.toString() ?? '');
    final weight = TextEditingController(text: row?['weight_kg']?.toString() ?? '');
    final notes = TextEditingController(text: row?['notes'] as String? ?? '');
    var date = row == null ? DateTime.now() : DateTime.parse(row['measured_at'] as String);
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(row == null ? 'Add measurement' : 'Edit measurement'), content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextButton.icon(onPressed: () async { final d = await showDatePicker(context: ctx, initialDate: date, firstDate: child.birthDate, lastDate: DateTime.now()); if (d != null) set(() => date=d); }, icon: const Icon(Icons.calendar_today), label: Text(DateFormat.yMMMd().format(date))),
        TextField(controller: height, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Height (cm)')),
        TextField(controller: weight, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Weight (kg)')),
        TextField(controller: notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes (optional)')),
      ])), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))])));
    if (ok == true) {
      final h = double.tryParse(height.text); final w = double.tryParse(weight.text);
      if (h == null || w == null || h < 30 || h > 250 || w < 1 || w > 250 || date.isAfter(DateTime.now())) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Check the date, height and weight values.')));
      } else {
        await ref.read(vaccinationRepositoryProvider).saveGrowth(id: row?['id'] as String?, childId: child.id, parentId: user.id, measuredAt: date, heightCm: h, weightKg: w, notes: notes.text);
        ref.invalidate(childGrowthProvider);
      }
    }
    height.dispose(); weight.dispose(); notes.dispose();
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Map<String,Object?> row) async {
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Delete measurement?'), content: const Text('This removes the selected growth entry.'), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete'))]));
    if (confirmed == true) { final s=ref.read(appControllerProvider); final c=s.selectedChild; final u=s.user; if(c!=null&&u!=null) await ref.read(vaccinationRepositoryProvider).deleteGrowth(id: row['id'] as String, childId: c.id, parentId: u.id); ref.invalidate(childGrowthProvider); }
  }
}

class _GrowthChart extends StatelessWidget {
  const _GrowthChart({required this.rows}); final List<Map<String,Object?>> rows;
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _GrowthPainter(rows, Theme.of(context).colorScheme.primary), child: const SizedBox.expand());
}
class _GrowthPainter extends CustomPainter {
  _GrowthPainter(this.rows, this.color); final List<Map<String,Object?>> rows; final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final left=32.0, top=14.0, width=size.width-left-8, height=size.height-top-20;
    final line=Paint()..color=AppTheme.muted.withValues(alpha:.25)..strokeWidth=1;
    for(var i=0;i<4;i++){final y=top+height*i/3; canvas.drawLine(Offset(left,y),Offset(size.width-4,y),line);}
    final heights=rows.map((r)=>(r['height_cm'] as num).toDouble()).toList(); final weights=rows.map((r)=>(r['weight_kg'] as num).toDouble()).toList();
    void draw(List<double> values, Color c){final min=values.reduce((a,b)=>a<b?a:b), max=values.reduce((a,b)=>a>b?a:b), spread=(max-min).abs()<.1?1:(max-min); final p=Paint()..color=c..strokeWidth=2.5..strokeCap=StrokeCap.round;
      final pts=<Offset>[]; for(var i=0;i<values.length;i++){pts.add(Offset(left+width*i/(values.length-1),top+height*(1-(values[i]-min)/spread)));}
      for(var i=1;i<pts.length;i++) canvas.drawLine(pts[i-1],pts[i],p); for(final pt in pts) canvas.drawCircle(pt,4,p);
    }
    draw(heights,color); draw(weights,AppTheme.orange);
  }
  @override bool shouldRepaint(covariant _GrowthPainter old) => old.rows != rows || old.color != color;
}
