import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import 'backup_service.dart';
import 'archive_spool_fixture.dart';

/// Fresh installation only. No active-vault import/merge/reset.
class FreshRestoreScreen extends StatefulWidget {
  const FreshRestoreScreen({super.key, required this.restore, required this.documents,
    this.restoreSpool,this.spool});
  final Future<void> Function(ImportedArchiveSpool,String)? restoreSpool;
  final ArchiveSpoolFixture? spool;
  final Future<void> Function(Uint8List,String) restore;
  final BackupDocuments documents;
  @override State<FreshRestoreScreen> createState() => _FreshRestoreScreenState();
}
class _FreshRestoreScreenState extends State<FreshRestoreScreen> {
  final _key = TextEditingController();
  bool _busy = false, _show = false, _attempted = false;
  String? _message;
  @override void dispose() { _key.dispose(); super.dispose(); }

  Future<void> _restore() async {
    if (_busy || _attempted || _key.text.trim().length != 43) return;
    final approved = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Restore to this device?'),
      content: const Text('Only a fresh installation can be restored. A separate device key will be created. Existing journals will not be replaced.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Choose archive'))]));
    if (approved != true || !mounted || _busy) return;
    setState(() { _busy = true; _message = null; });
    Uint8List? bytes;
    try {
      final selected=widget.spool!=null?await widget.spool!.import():null;
      if(widget.spool==null)bytes=await widget.documents.read();
      if (selected==null&&bytes == null) {
        if (mounted) setState(() => _message = 'Selection cancelled.');
        return;
      }
      if (!mounted) return;
      setState(() => _attempted = true);
      if(selected!=null){await widget.restoreSpool!(selected,_key.text.trim());}
      else{await widget.restore(bytes!,_key.text.trim());}
      if (mounted) {
        _key.clear();
        setState(() => _busy = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context, true);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message =
        'Restore could not be confirmed. Return to the opening screen to check the journal state before another attempt. No existing journal was replaced.');
    } finally {
      if (bytes != null) bytes.fillRange(0, bytes.length, 0);
      if (mounted) { _key.clear(); setState(() => _busy = false); }
    }
  }

  @override Widget build(BuildContext context) => PopScope(canPop: !_busy,
    child: Scaffold(appBar: AppBar(title: const Text('Restore a journal')),
      body: JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Bring your pages back', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 16),
        Text('You need the encrypted archive and its separate recovery key. This test flow is for non-sensitive QA entries only.',
          style: JournalTheme.reading(context)),
        const SizedBox(height: 24),
        TextField(controller: _key, readOnly: _busy || _attempted, obscureText: !_show,
          autocorrect: false, enableSuggestions: false, maxLength: 43,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: 'Recovery key',
            suffixIcon: IconButton(tooltip: _show ? 'Hide key' : 'Show key',
              onPressed: _busy ? null : () => setState(() => _show = !_show),
              icon: Icon(_show ? Icons.visibility_off : Icons.visibility)))),
        const SizedBox(height: 16),
        JournalAction(label: 'Restore from archive',
          onPressed: _busy || _attempted || _key.text.trim().length != 43 ? null : _restore),
        if (_busy) const Padding(padding: EdgeInsets.all(20), child: LinearProgressIndicator()),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_message!)),
        if (_attempted && !_busy) TextButton(onPressed: () => Navigator.pop(context),
          child: const Text('Return and check journal')),
      ]))));
}
