import 'package:flutter/material.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import '../design/journal_components.dart';
import '../design/journal_navigation.dart';
import '../design/journal_theme.dart';
import '../writing/editor_route.dart';
import '../writing/journal_reader.dart';

/// Real encrypted catalog reads; no seeded entries or fake actions.
/// Writer and reader use the same encrypted worker; other destinations follow.
class ConsumerHome extends StatefulWidget {
  const ConsumerHome({super.key, required this.worker});
  final JournalEditorWorker worker;
  @override
  State<ConsumerHome> createState() => _ConsumerHomeState();
}
class _ConsumerHomeState extends State<ConsumerHome> {
  JournalDestination _destination = JournalDestination.today;
  late Future<_Library> _library;
  @override
  void initState() {
    super.initState();
    _library = _load();
  }
  Future<_Library> _load() async {
    final journals = (await widget.worker.listJournals())
        .where((j) => j['deletedAtMs'] == null).toList();
    final active = journals.where((j) => j['archived'] == false).map((j) => j['id']).toSet();
    final entries = (await widget.worker.listEntries())
        .where((e) => e['deletedAtMs'] == null && active.contains(e['journalId'])).toList();
    entries.sort((a, b) => (b['updatedAtMs'] as int).compareTo(a['updatedAtMs'] as int));
    return _Library(journals, entries);
  }
  void _refresh() => setState(() => _library = _load());
  Future<void> _write(Map<String, Object?> journal) async {
    await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => EditorRoute(
      worker: widget.worker, journalId: journal['id'] as String,
      journalName: journal['name'] as String)));
    if (mounted) _refresh();
  }
  Future<void> _read(Map<String, Object?> entry, Map<String, Object?> journal) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => JournalReader(
      worker: widget.worker, entryId: entry['id'] as String,
      journalId: journal['id'] as String, journalName: journal['name'] as String,
      writable: journal['archived'] == false)));
    if (mounted) _refresh();
  }
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(_destination.label),
        actions: [IconButton(onPressed: _refresh, tooltip: 'Refresh journals',
          icon: const Icon(Icons.refresh))]),
      body: JournalNavigation(
        selected: _destination, onSelected: (v) => setState(() => _destination = v),
        available: const [JournalDestination.today, JournalDestination.journals],
        child: FutureBuilder<_Library>(future: _library, builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || !snapshot.hasData) {
            return JournalPage(child: JournalMessage(icon: Icons.error_outline,
              title: 'Could not open your journals',
              description: 'Try reading your library again. No data has been reset.',
              isError: true, actionLabel: 'Try again', onAction: _refresh));
          }
          final data = snapshot.data!;
          final writable = data.journals.where((j) => j['archived'] == false).toList();
          final byId = {for (final j in data.journals) j['id']: j};
          return JournalPage(child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_destination == JournalDestination.today ? 'A little time for yourself.' : 'Your personal library',
                style: Theme.of(context).textTheme.headlineLarge),
              const SizedBox(height: 12),
              Text(_destination == JournalDestination.today
                ? 'Your thoughts and memories, in one place.' : 'The journals saved on this device.',
                style: JournalTheme.reading(context)),
              const SizedBox(height: 24),
              if (_destination == JournalDestination.today) ...[
                if (writable.isNotEmpty) JournalAction(label: 'Write an entry', onPressed: () => _write(writable.first)),
                const SizedBox(height: 24),
                Text('Recent entries', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                if (data.entries.isEmpty) const JournalMessage(icon: Icons.book_outlined,
                  title: 'A new page awaits', description: 'There are no saved entries yet.'),
                for (final entry in data.entries.take(12)) Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: JournalSurface(child: ListTile(contentPadding: EdgeInsets.zero,
                    title: Text(_entryTitle(entry), style: Theme.of(context).textTheme.titleLarge),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _read(entry, byId[entry['journalId']]!)))),
              ] else ...[
                for (final journal in data.journals) Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: JournalSurface(child: Row(children: [
                    Icon(Icons.menu_book_outlined, color: p.action, size: 30),
                    const SizedBox(width: 16),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(journal['name'] as String, style: Theme.of(context).textTheme.titleLarge),
                      if (journal['archived'] == true) const Text('Archived'),
                      if (journal['archived'] == false) TextButton(onPressed: () => _write(journal), child: const Text('Write')),
                    ])),
                  ]))),
              ],
            ],
          ));
        }),
      ),
    );
  }

  String _entryTitle(Map<String, Object?> entry) {
    final title = (entry['title'] as String).trim();
    if (title.isNotEmpty) return title;
    final body = (entry['body'] as String).trim();
    return body.isEmpty ? 'Untitled' : body.split('\n').first;
  }
}
class _Library {
  const _Library(this.journals, this.entries);
  final List<Map<String, Object?>> journals, entries;
}
