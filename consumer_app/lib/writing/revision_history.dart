import 'package:flutter/material.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';

class RevisionHistory extends StatefulWidget {
  const RevisionHistory({super.key, required this.worker, required this.current, required this.writable});
  final JournalEditorWorker worker;
  final Map<String, Object?> current;
  final bool writable;
  @override
  State<RevisionHistory> createState() => _RevisionHistoryState();
}
class _RevisionHistoryState extends State<RevisionHistory> {
  late Future<List<Map<String, Object?>>> _history;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _history = widget.worker.readRevisions(widget.current['id'] as String);
  }
  Future<void> _preview(Map<String, Object?> revision) async {
    final restore = await Navigator.push<bool>(context, MaterialPageRoute(builder: (context) =>
      Scaffold(appBar: AppBar(title: Text('Version ${revision['version']}')),
        body: JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(revision['title'] as String, style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 16),
          SelectableText(revision['body'] as String, style: JournalTheme.reading(context)),
          const SizedBox(height: 24),
          if (widget.writable) JournalAction(label: 'Restore this text', onPressed: () => Navigator.pop(context, true)),
        ])))));
    if (restore != true || !mounted || _busy) return;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Restore this version?'),
      content: const Text('The current text will be preserved in history. Journal placement and attachments stay unchanged.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore'))]));
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.worker.changeConsumerEntry(entryId: widget.current['id'] as String,
        journalId: widget.current['journalId'] as String, expectedVersion: widget.current['version'] as int,
        operation: 'restore_revision', revision: revision['version'] as int);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(
          'Restore not confirmed. Return to the reader to check the latest saved version.')));
        setState(() => _busy = false);
      }
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Version history')),
    body: FutureBuilder<List<Map<String, Object?>>>(future: _history, builder: (context, s) {
      if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (s.hasError) return JournalPage(child: JournalMessage(icon: Icons.error_outline,
        title: 'History unavailable', description: 'The current entry has not been changed.',
        actionLabel: 'Retry', onAction: () => setState(() =>
          _history = widget.worker.readRevisions(widget.current['id'] as String))));
      final rows = s.data!.reversed;
      return JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Current version ${widget.current['version']}', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 16),
        if (rows.isEmpty) const Text('No previous versions yet.'),
        for (final r in rows) ListTile(title: Text('Version ${r['version']}'),
          subtitle: Text(MaterialLocalizations.of(context).formatFullDate(
            DateTime.fromMillisecondsSinceEpoch(r['updatedAtMs'] as int))),
          trailing: const Icon(Icons.chevron_right), onTap: _busy ? null : () => _preview(r)),
      ]));
    }));
}
