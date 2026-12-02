import 'package:flutter/material.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import '../design/journal_components.dart';
import '../design/journal_navigation.dart';
import '../design/journal_theme.dart';
import '../writing/editor_route.dart';
import '../writing/journal_reader.dart';
import '../library/journal_library.dart';
import '../discovery/entry_queries.dart';
import '../discovery/discovery_screens.dart';
import '../settings/local_preferences.dart';
import '../settings/profile_screen.dart';

/// Real encrypted catalog reads; no seeded entries or fake actions.
/// Writer and reader use the same encrypted worker; other destinations follow.
class ConsumerHome extends StatefulWidget {
  const ConsumerHome({super.key, required this.worker, required this.preferences});
  final JournalEditorWorker worker;
  final PreferencesController preferences;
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
    final entries = visibleEntries(await widget.worker.listEntries(), journals);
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
  bool _creating = false;
  Future<void> _create() async {
    if (_creating) return;
    final name = await askJournalName(context);
    if (name == null || !mounted || _creating) return;
    setState(() => _creating = true);
    try {
      await widget.worker.createJournal(name);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Creation not confirmed. Check the library before retrying.')));
    } finally {
      if (mounted) { setState(() => _creating = false); _refresh(); }
    }
  }
  Future<void> _openJournal(Map<String, Object?> journal) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) =>
      JournalDetail(worker: widget.worker, journalId: journal['id'] as String)));
    if (mounted) _refresh();
  }
  Future<void> _openTrash() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => JournalTrash(worker: widget.worker)));
    if (mounted) _refresh();
  }
  Future<void> _chooseJournal(List<Map<String, Object?>> rows) async {
    if (rows.length == 1) { await _write(rows.first); return; }
    final picked = await showModalBottomSheet<Map<String, Object?>>(context: context,
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        const ListTile(title: Text('Choose a journal')),
        for (final j in rows) ListTile(title: Text(j['name'] as String),
          onTap: () => Navigator.pop(ctx, j)),
      ])));
    if (picked != null && mounted) await _write(picked);
  }
  Future<void> _openProfile() async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) =>
      ProfileScreen(worker: widget.worker, preferences: widget.preferences)));
    if (mounted) _refresh();
  }
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(_destination.label),
        actions: [IconButton(onPressed: _refresh, tooltip: 'Refresh journals',
          icon: const Icon(Icons.refresh)), IconButton(tooltip: 'Your profile',
            onPressed: _openProfile, icon: const Icon(Icons.account_circle_outlined))]),
      body: JournalNavigation(
        selected: _destination, onSelected: (v) => setState(() => _destination = v),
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
          void openEntry(EntryRow entry) {
            final journal = byId[entry['journalId']];
            if (journal != null) _read(entry, journal);
          }
          if (_destination == JournalDestination.memories) return MemoriesScreen(entries: data.entries, journals: data.journals, onOpen: openEntry);
          if (_destination == JournalDestination.discover) return DiscoverScreen(entries: data.entries, journals: data.journals, onOpen: openEntry);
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
                if (writable.isNotEmpty) JournalAction(label: 'Write an entry', onPressed: () => _chooseJournal(writable)),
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
                JournalAction(label: 'Create a journal', onPressed: _creating ? null : _create),
                TextButton(onPressed: _openTrash, child: const Text('Journal Trash')),
                for (final journal in data.journals) Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: JournalSurface(child: ListTile(contentPadding: EdgeInsets.zero,
                    onTap: () => _openJournal(journal),
                    leading: Icon(Icons.menu_book_outlined, color: p.action, size: 30),
                    title: Text(journal['name'] as String),
                    subtitle: journal['archived'] == true ? const Text('Archived') : null,
                    trailing: const Icon(Icons.chevron_right)))),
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
