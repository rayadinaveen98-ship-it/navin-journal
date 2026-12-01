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
  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, Object?>?>(
    future: _entry, builder: (context, s) {
      final entry = s.data;
      final valid = s.connectionState == ConnectionState.done && !s.hasError &&
        entry != null && entry['deletedAtMs'] == null && entry['journalId'] == widget.journalId;
      return Scaffold(
        backgroundColor: JournalPalette.of(context).paper,
        appBar: AppBar(title: Text(widget.journalName), actions: [
          if (valid) IconButton(tooltip: 'Version history', icon: const Icon(Icons.history), onPressed: () => _history(entry!)),
          if (valid && widget.writable) TextButton(onPressed: _edit, child: const Text('Edit')),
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
