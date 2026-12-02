import 'package:flutter/material.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import 'backup_service.dart';
import 'cloud_backup_panel.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key, required this.service, this.cloud,this.localCloudStatus});
  final String? localCloudStatus;
  final CloudBackupSettingsPort? cloud;
  final JournalBackupService service;
  @override State<BackupScreen> createState() => _BackupScreenState();
}
class _BackupScreenState extends State<BackupScreen> {
  bool _busy = false;
  String? _key, _message;
  ArchiveCheck? _report;
  bool _recorded = false;

  Future<void> _export() async {
    if (_busy || _key != null) return;
    setState(() { _busy = true; _report = null; _message = null; });
    try {
      final receipt = await widget.service.export();
      if (!mounted) return;
      setState(() {
        if (receipt == null) {
          _message = 'Export cancelled.';
        } else if (!receipt.providerReadbackVerified) {
          _message = 'The file could not be verified.';
        } else {
          _key = receipt.manualRecoveryKey;
          _recorded = false;
          _message = 'Encrypted file written and read back. Record its recovery key separately.';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _message =
        'Export not confirmed. A partial or unusable file may remain at the selected location. Your journal has not been changed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (_busy || _key != null) return;
    final entered = await showDialog<String>(context: context,
      builder: (_) => const _RecoveryKeyDialog());
    if (entered == null || !mounted || _busy) return;
    setState(() { _busy = true; _report = null; _message = null; });
    try {
      final report = await widget.service.verify(entered);
      if (!mounted) return;
      setState(() { _report = report; _message = report == null ? 'Verification cancelled.' : null; });
    } catch (_) {
      if (mounted) setState(() => _message =
        'Could not verify this archive. Check the key, file format and available storage. Your journal has not been changed.');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return PopScope(canPop: !_busy && _key == null, child: Scaffold(
      appBar: AppBar(title: const Text('Backup and verification')),
      body: JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Keep a separate copy', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 12),
        Text('Save an encrypted archive and keep its independent recovery key somewhere safe, away from this device.',
          style: JournalTheme.reading(context)),
        const SizedBox(height: 16),
        const Text('QA only. Recovery into an active journal is not available yet. Do not rely on this build for private diaries.'),
        const SizedBox(height: 24),
        if (_key == null) ...[
          CloudBackupPanel(port: widget.cloud, enabled: !_busy,localStatus:widget.localCloudStatus),
          const SizedBox(height: 28),
          Text('Manual archive', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text('Independent encrypted file. No cloud account required.'),
          const SizedBox(height: 16),
          JournalAction(label: 'Create encrypted archive', onPressed: _busy ? null : _export),
          const SizedBox(height: 12),
          JournalAction(label: 'Verify an existing archive', secondary: true, onPressed: _busy ? null : _verify),
        ],
        if (_busy) const Padding(padding: EdgeInsets.all(20), child: LinearProgressIndicator()),
        if (_message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(_message!)),
        if (_key != null) JournalSurface(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Recovery key', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          // No selection/copy affordance, no persistence. FLAG_SECURE is
          // enabled by the native host throughout the consumer QA process.
          Text(_key!, style: TextStyle(fontFamily: 'monospace', fontSize: 16,
            color: p.ink), softWrap: true),
          const SizedBox(height: 12),
          const Text('Write this down exactly. Without this key the archive cannot be opened. It will not be shown again after dismissal.'),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: _recorded,
            onChanged: (v) => setState(() => _recorded = v ?? false),
            title: const Text('I have recorded the key separately')),
          JournalAction(label: 'Hide recovery key', onPressed: _recorded ? () {
            setState(() { _key = null; _recorded = false; _message =
              'Archive exported. Verify the saved file with your recorded key before relying on it.'; });
          } : null),
          TextButton(onPressed: () async {
            final discard = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
              title: const Text('Discard this recovery key?'),
              content: const Text('You may no longer be able to open this exported archive. Your active journal will remain unchanged.'),
              actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep key')),
                TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Discard'))]));
            if (discard == true && mounted) setState(() {
              _key = null; _recorded = false; _message = 'Key discarded. Create a new archive if needed.';
            });
          }, child: const Text('Discard key')),
        ])),
        if (_report != null) JournalSurface(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_report!.restorationTested ? 'Separate recovery test passed' : _report!.authenticatedFormat + ' archive authenticated',
            style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Text('${_report!.journals} journals · ${_report!.entries} entries'),
          Text('${_report!.revisions} revisions · ${_report!.attachments} attachments'),
          const SizedBox(height: 12),
          Text(_report!.restorationTested
            ? 'A separate temporary encrypted vault was reopened and checked, then removed. Your active journal was not replaced.'
            : 'Archive authenticated. This is not a recovery test.' + (_report!.unknownProvenance ? ' Historical conflict-copy provenance is unknown.' : '')),
        ])),
      ])),
    ));
  }
}

class _RecoveryKeyDialog extends StatefulWidget {
  const _RecoveryKeyDialog();
  @override State<_RecoveryKeyDialog> createState() => _RecoveryKeyDialogState();
}
class _RecoveryKeyDialogState extends State<_RecoveryKeyDialog> {
  final _input = TextEditingController();
  bool _show = false;
  @override void dispose() { _input.dispose(); super.dispose(); }
  @override Widget build(BuildContext context) => AlertDialog(
    title: const Text('Enter recovery key'),
    content: TextField(controller: _input, obscureText: !_show,
      autocorrect: false, enableSuggestions: false, maxLength: 43,
      decoration: InputDecoration(labelText: '43-character key',
        suffixIcon: IconButton(tooltip: _show ? 'Hide key' : 'Show key',
          onPressed: () => setState(() => _show = !_show),
          icon: Icon(_show ? Icons.visibility_off : Icons.visibility)))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, _input.text.trim()), child: const Text('Choose archive')),
    ]);
}
