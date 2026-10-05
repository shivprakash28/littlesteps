import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../data/models/models.dart';
import '../../l10n/app_localizations.dart';
import 'pdf_card_service.dart';

class VaccineDetailScreen extends ConsumerWidget {
  const VaccineDetailScreen({
    super.key,
    required this.item,
    this.readOnly = false,
  });
  final VaccinationItem item;
  final bool readOnly;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final color = _statusColor(item.status);
    final selectedChild = ref.watch(appControllerProvider).selectedChild;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.text('vaccinations')),
        actions: [
          if (!readOnly && selectedChild != null)
            IconButton(
              tooltip: l.text('printPdf'),
              onPressed: () =>
                  PdfCardService.printCard(context, ref, selectedChild),
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
          if (!readOnly && selectedChild != null)
            IconButton(
              tooltip: l.text('sharePdf'),
              onPressed: () =>
                  PdfCardService.shareCard(context, ref, selectedChild),
              icon: const Icon(Icons.share_outlined),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: color.withValues(alpha: .12),
                        child: Icon(_statusIcon(item.status), color: color),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.name,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            Text(
                              '${l.text(item.status)} · ${DateFormat.yMMMd(l.locale.languageCode).format(DateTime.parse(item.dueDate))}',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (item.givenDate != null) ...[
                    const Divider(height: 25),
                    _Fact(
                      label: l.text('givenDate'),
                      value: DateFormat.yMMMd().format(
                        DateTime.parse(item.givenDate!),
                      ),
                    ),
                    if (item.hospital?.isNotEmpty == true)
                      _Fact(label: l.text('hospital'), value: item.hospital!),
                    if (item.batchNo?.isNotEmpty == true)
                      _Fact(label: l.text('batchNumber'), value: item.batchNo!),
                    if (item.photoPath?.isNotEmpty == true &&
                        File(item.photoPath!).existsSync())
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.file(
                            File(item.photoPath!),
                            height: 180,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          _InfoSection(
            title: l.text('protectsAgainst'),
            body: l.vaccineProtection(
              item.protects.isEmpty ? item.disease : item.protects,
            ),
            icon: Icons.shield_outlined,
          ),
          _InfoSection(
            title: l.text('commonEffects'),
            body: l.vaccineSideEffects(item.sideEffects),
            icon: Icons.info_outline_rounded,
          ),
          _InfoSection(
            title: l.text('importantNotes'),
            body: item.notes.isEmpty ? l.text('noAdditionalNote') : item.notes,
            icon: Icons.notes_rounded,
          ),
          if (item.status == 'overdue')
            _InfoSection(
              title: l.text('catchUp'),
              body: l.text('catchUpNotice'),
              icon: Icons.warning_amber_rounded,
            ),
          if (item.isOptional)
            _InfoSection(
              title: l.text('applicability'),
              body: item.applicability.isNotEmpty
                  ? item.applicability
                  : l.text('localAvailability'),
              icon: Icons.location_on_outlined,
            ),
          if (!readOnly && item.status != 'completed')
            FilledButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => MarkVaccineGivenScreen(item: item),
                ),
              ),
              icon: const Icon(Icons.check_rounded),
              label: Text(l.text('markGiven')),
            ),
        ],
      ),
    );
  }
}

class MarkVaccineGivenScreen extends ConsumerStatefulWidget {
  const MarkVaccineGivenScreen({super.key, required this.item});
  final VaccinationItem item;
  @override
  ConsumerState<MarkVaccineGivenScreen> createState() =>
      _MarkVaccineGivenScreenState();
}

class _MarkVaccineGivenScreenState
    extends ConsumerState<MarkVaccineGivenScreen> {
  final _form = GlobalKey<FormState>();
  final _hospital = TextEditingController(), _batch = TextEditingController();
  DateTime _given = DateTime.now();
  XFile? _photo;
  bool _saving = false;
  @override
  void dispose() {
    _hospital.dispose();
    _batch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.text('markGiven'))),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Card(
              child: ListTile(
                leading: const Icon(
                  Icons.vaccines_rounded,
                  color: AppTheme.primary,
                ),
                title: Text(widget.item.name),
                subtitle: Text(
                  '${l.text('dueDate')}: ${DateFormat.yMMMd(l.locale.languageCode).format(DateTime.parse(widget.item.dueDate))}',
                ),
              ),
            ),
            const SizedBox(height: 14),
            InkWell(
              onTap: _pickGivenDate,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: l.text('givenDate'),
                  prefixIcon: const Icon(Icons.calendar_today_outlined),
                ),
                child: Text(
                  DateFormat.yMMMd(l.locale.languageCode).format(_given),
                ),
              ),
            ),
            const SizedBox(height: 13),
            TextFormField(
              controller: _hospital,
              decoration: InputDecoration(
                labelText: l.text('hospital'),
                prefixIcon: const Icon(Icons.local_hospital_outlined),
              ),
            ),
            const SizedBox(height: 13),
            TextFormField(
              controller: _batch,
              decoration: InputDecoration(
                labelText: l.text('batchNumber'),
                prefixIcon: const Icon(Icons.tag_rounded),
              ),
            ),
            const SizedBox(height: 15),
            OutlinedButton.icon(
              onPressed: _choosePhoto,
              icon: const Icon(Icons.add_a_photo_outlined),
              label: Text(l.text('cardPhoto')),
            ),
            if (_photo != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    File(_photo!.path),
                    height: 190,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            const SizedBox(height: 22),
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
                  : const Icon(Icons.save_outlined),
              label: Text(l.text('saveRecord')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickGivenDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _given,
      firstDate: DateTime(1900),
      lastDate: now,
    );
    if (d != null) setState(() => _given = d);
  }

  Future<void> _choosePhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(AppLocalizations.of(context).text('chooseGallery')),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: Text(AppLocalizations.of(context).text('takePhoto')),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        imageQuality: 82,
        maxWidth: 1600,
      );
      if (picked != null) setState(() => _photo = picked);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).text('photoOpenError')),
          ),
        );
    }
  }

  Future<String?> _copyPhoto() async {
    if (_photo == null) return null;
    final root = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(root.path, 'vaccination_cards'));
    await dir.create(recursive: true);
    final ext = p.extension(_photo!.path).isEmpty
        ? '.jpg'
        : p.extension(_photo!.path);
    final path = p.join(dir.path, '${widget.item.recordId}$ext');
    await File(_photo!.path).copy(path);
    return path;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final photo = await _copyPhoto();
      await ref
          .read(appControllerProvider.notifier)
          .saveGiven(
            item: widget.item,
            givenDate: _given,
            hospital: _hospital.text,
            batchNo: _batch.text,
            photoPath: photo,
          );
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        final message = AppLocalizations.of(context).text('recordSaved');
        Navigator.pop(context);
        Navigator.pop(context);
        messenger.showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error, stackTrace) {
      debugPrint('Unable to save vaccination record: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).text('recordSaveError')),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _InfoSection extends StatelessWidget {
  const _InfoSection({
    required this.title,
    required this.body,
    required this.icon,
  });
  final String title, body;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 11),
    child: Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppTheme.primary, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            body,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
        ],
      ),
    ),
  );
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
        ),
        Expanded(
          child: Text(value, style: Theme.of(context).textTheme.bodyLarge),
        ),
      ],
    ),
  );
}

Color _statusColor(String status) => switch (status) {
  'completed' => AppTheme.green,
  'overdue' => AppTheme.red,
  _ => AppTheme.orange,
};
IconData _statusIcon(String status) => switch (status) {
  'completed' => Icons.check_circle_outline,
  'overdue' => Icons.warning_amber_rounded,
  _ => Icons.schedule_rounded,
};
