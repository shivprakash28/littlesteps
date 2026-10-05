import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/providers.dart';
import '../../data/models/models.dart';
import '../../l10n/app_localizations.dart';

class BackupRestoreCard extends ConsumerStatefulWidget {
  const BackupRestoreCard({super.key});
  @override
  ConsumerState<BackupRestoreCard> createState() => _BackupRestoreCardState();
}

class _BackupRestoreCardState extends ConsumerState<BackupRestoreCard> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.enhanced_encryption_outlined,
                  color: Color(0xFF286247),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l.text('backupRestoreTitle'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              l.text('backupRestoreDescription'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : _create,
                  icon: const Icon(Icons.backup_outlined),
                  label: Text(l.text('createBackup')),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _restore,
                  icon: const Icon(Icons.restore_outlined),
                  label: Text(l.text('restoreBackup')),
                ),
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _create() async {
    final l = AppLocalizations.of(context);
    final user = ref.read(appControllerProvider).user;
    if (user == null || user.role != UserRole.parent) return;
    final password = await _askPassword('setBackupPassword');
    if (password == null) return;
    final confirmation = await _askPassword('confirmBackupPassword');
    if (confirmation == null) return;
    if (password != confirmation) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l.text('backupPasswordMismatch'))),
        );
      return;
    }
    setState(() => _busy = true);
    try {
      final bytes = await ref
          .read(backupServiceProvider)
          .createBackup(parentId: user.id, password: password);
      final output = await FilePicker.saveFile(
        dialogTitle: l.text('saveEncryptedBackup'),
        fileName: 'littlesteps_backup.vaxbackup',
        bytes: bytes,
      );
      if (mounted && output != null)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l.text('backupSaved'))));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ArgumentError
                  ? l.text('backupPasswordLength')
                  : l.text('backupCreateFailed'),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final l = AppLocalizations.of(context);
    final user = ref.read(appControllerProvider).user;
    if (user == null || user.role != UserRole.parent) return;
    final mode = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.text('restoreBackup')),
        content: Text(l.text('restoreModeDescription')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, null),
            child: Text(l.text('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.text('merge')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.text('replace')),
          ),
        ],
      ),
    );
    if (mode == null) return;
    if (mode) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.text('replaceRecordsTitle')),
          content: Text(l.text('replaceRecordsDescription')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l.text('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.text('confirmReplaceRecords')),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['vaxbackup'],
    );
    if (file == null) return;
    final length = await file.length();
    if (length == null || length > 50 * 1024 * 1024) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l.text('backupFileTooLarge'))));
      return;
    }
    final password = await _askPassword('enterBackupPassword');
    if (password == null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(backupServiceProvider)
          .restoreBackup(
            bytes: await file.readAsBytes(),
            parentId: user.id,
            password: password,
            replaceExisting: mode,
          );
      // initialize() retries reminder registration as a best-effort OS
      // integration; a notification failure must not mask a successful restore.
      await ref.read(appControllerProvider.notifier).initialize();
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l.text('backupRestored'))));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l.text('backupRestoreFailed'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askPassword(String title) async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) {
          final l = AppLocalizations.of(context);
          return AlertDialog(
            title: Text(l.text(title)),
            content: TextField(
              controller: controller,
              autofocus: true,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: l.text('backupPassword'),
                helperText: l.text('backupPasswordLength'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l.text('cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, controller.text),
                child: Text(l.text('continue')),
              ),
            ],
          );
        },
      );
    } finally {
      controller.dispose();
    }
  }
}
