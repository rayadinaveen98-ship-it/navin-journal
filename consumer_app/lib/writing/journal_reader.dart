import 'package:flutter/material.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import 'editor_route.dart';
import 'revision_history.dart';

class JournalReader extends StatefulWidget {
  const JournalReader({super.key, required this.worker, required this.entryId,
    required this.journalId, required this.journalName, required this.writable});
  final JournalEditorWorker worker;
  final String entryId, journalId, journalName;
  final bool writable;
  @override
  State<JournalReader> createState() => _JournalReaderState();
}
class _JournalReaderState extends State<JournalReader> {
  late Future<Map<String, Object?>?> _entry;
  bool _changingDate = false;
  @override
  void initState() { super.initState(); _entry = widget.worker.readEntry(widget.entryId); }
  void _reload() => setState(() => _entry = widget.worker.readEntry(widget.entryId));
  Future<void> _edit() async {
    await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => EditorRoute(
      worker: widget.worker, journalId: widget.journalId,
      journalName: widget.journalName, entryId: widget.entryId)));
    if (mounted) _reload();
  }
  Future<void> _history(Map<String, Object?> entry) async {
    await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) =>
      RevisionHistory(worker: widget.worker, current: entry, writable: widget.writable)));
    if (mounted) _reload();
  }
  Future<void> _changeDate(Map<String, Object?> entry) async {
    if (_changingDate) return;
    setState(() => _changingDate = true);
    try {
      final existing = entry['eventAtMs'] as int?;
      final current = DateTime.fromMillisecondsSinceEpoch(existing ?? entry['createdAtMs'] as int);
      final today = DateTime.now();
      final first = DateTime(current.year < 1900 ? current.year : 1900);
      final last = DateTime(current.year > today.year + 10 ? current.year : today.year + 10, 12, 31);
      final option = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Memory date'),
        content: const Text('Choose when this memory happened. Your original writing date stays unchanged.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          if (existing != null) TextButton(onPressed: () => Navigator.pop(ctx, 'clear'),
            child: const Text('Use writing date')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'pick'), child: const Text('Choose date')),
        ]));
      if (option == null || !mounted) return;
      int? event;
      if (option == 'pick') {
        final picked = await showDatePicker(context: context, initialDate: current,
          firstDate: first, lastDate: last, helpText: 'When did this happen?');
        if (picked == null || !mounted) return;
        event = DateTime(picked.year, picked.month, picked.day).millisecondsSinceEpoch;
      }
      if (event == existing) return;
      await widget.worker.changeConsumerEntry(entryId: widget.entryId,
        journalId: widget.journalId, expectedVersion: entry['version'] as int,
        operation: 'event_date', eventAtMs: event);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Date change not confirmed. Check the latest saved entry.')));
    } finally {
      if (mounted) setState(() { _changingDate = false; _entry = widget.worker.readEntry(widget.entryId); });
    }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, Object?>?>(
    future: _entry, builder: (context, s) {
      final entry = s.data;
      final valid = s.connectionState == ConnectionState.done && !s.hasError &&
        entry != null && entry['deletedAtMs'] == null && entry['journalId'] == widget.journalId;
      return Scaffold(
        backgroundColor: JournalPalette.of(context).paper,
        appBar: AppBar(title: Text(widget.journalName), actions: [
          if (valid) IconButton(tooltip: 'Version history', icon: const Icon(Icons.history), onPressed: _changingDate ? null : () => _history(entry!)),
          if (valid && widget.writable) TextButton(onPressed: _changingDate ? null : _edit, child: const Text('Edit')),
        ]),
        body: s.connectionState != ConnectionState.done
          ? const Center(child: CircularProgressIndicator())
          : !valid ? JournalPage(child: JournalMessage(icon: Icons.book_outlined,
            title: 'This entry is unavailable', description: 'It could not be read from your journal.',
            actionLabel: 'Try again', onAction: _reload))
          : JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(MaterialLocalizations.of(context).formatFullDate(
              DateTime.fromMillisecondsSinceEpoch(entry!['createdAtMs'] as int)),
              style: Theme.of(context).textTheme.bodyMedium),
            if (entry['eventAtMs'] != null)
              Text('Memory date: ' + MaterialLocalizations.of(context).formatFullDate(
                DateTime.fromMillisecondsSinceEpoch(entry['eventAtMs'] as int))),
            if (widget.writable) Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: _changingDate ? null : () => _changeDate(entry),
              icon: const Icon(Icons.event_outlined), label: const Text('Set memory date'))),
            const SizedBox(height: 20),
            if ((entry['title'] as String).trim().isNotEmpty) ...[
              Text(entry['title'] as String, style: Theme.of(context).textTheme.headlineLarge),
              const SizedBox(height: 20),
            ],
            SelectableText(entry['body'] as String, style: JournalTheme.reading(context)),
          ])),
      );
    });
}
