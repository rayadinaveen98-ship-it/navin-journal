import 'package:flutter/material.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../writing/editor_route.dart';
import '../writing/journal_reader.dart';

String entryTitle(Map<String, Object?> entry) {
  final title = (entry['title'] as String).trim();
  if (title.isNotEmpty) return title;
  final body = (entry['body'] as String).trim();
  return body.isEmpty ? 'Untitled' : body.split('\n').first;
}

Future<String?> askJournalName(BuildContext context, {String initial = ''}) async {
  final field = TextEditingController(text: initial);
  final form = GlobalKey<FormState>();
  try {
    return await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: Text(initial.isEmpty ? 'New journal' : 'Rename journal'),
      content: Form(key: form, child: TextFormField(controller: field,
        autofocus: true, maxLength: 48,
        decoration: const InputDecoration(labelText: 'Journal name'),
        validator: (value) => value == null || value.trim().isEmpty ||
          value.trim().runes.length > 48 ? 'Use 1–48 characters.' : null)),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () {
          if (form.currentState!.validate()) Navigator.pop(ctx, field.text.trim());
        }, child: const Text('Save'))]));
  } finally {
    // Dialog exit animation may still hold the controller until its route
    // settles. Defer disposal to the end of that animation.
    Future<void>.delayed(const Duration(milliseconds: 500), field.dispose);
  }
}

Future<bool> confirmJournalAction(BuildContext context, String title, String body) async =>
  await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
    title: Text(title), content: Text(body), actions: [
      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
    ])) ?? false;

/// Uses actual encrypted worker reads. All mutations re-read durable state.
class JournalDetail extends StatefulWidget {
  const JournalDetail({super.key, required this.worker, required this.journalId});
  final JournalEditorWorker worker;
  final String journalId;
  @override
  State<JournalDetail> createState() => _JournalDetailState();
}
class _JournalDetailState extends State<JournalDetail> {
  late Future<EncryptedJournalShelf> _shelf;
  bool _busy = false, _trash = false;
  String? _error;
  @override
  void initState() { super.initState(); _shelf = widget.worker.loadJournalShelf(widget.journalId); }
  void _reload() => setState(() => _shelf = widget.worker.loadJournalShelf(widget.journalId));

  Future<void> _changeJournal(Map<String, Object?> j, String op) async {
    if (_busy) return;
    String? name;
    if (op == 'rename') {
      name = await askJournalName(context, initial: j['name'] as String);
      if (name == null || !mounted) return;
    } else {
      final ok = await confirmJournalAction(context, switch(op) {
        'archive' => 'Archive journal?', 'unarchive' => 'Return journal to library?',
        _ => 'Move journal to Trash?',
      }, op == 'trash' ? 'The journal and its entries can be restored from Trash.'
        : 'Your entries will remain saved. Archived journals are read-only.');
      if (!ok || !mounted) return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await widget.worker.changeConsumerJournal(journalId: widget.journalId,
        expectedName: j['name'] as String, expectedArchived: j['archived'] == true,
        expectedTrashed: false, operation: op, newName: name);
      if (!mounted) return;
      if (op == 'trash') { Navigator.pop(context); return; }
    } catch (_) {
      if (mounted) setState(() => _error =
        'Could not confirm the change. Check for a duplicate name or keep at least one writable journal.');
    } finally {
      if (mounted) { setState(() => _busy = false); _reload(); }
    }
  }

  Future<void> _changeEntry(Map<String, Object?> entry, String op) async {
    if (_busy || !await confirmJournalAction(context,
        op == 'trash' ? 'Move entry to Trash?' : 'Restore entry?',
        op == 'trash' ? 'You can restore it later from this journal’s Trash.' : 'Return this entry to the journal.')) return;
    if (!mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      await widget.worker.changeConsumerEntry(entryId: entry['id'] as String,
        journalId: widget.journalId, expectedVersion: entry['version'] as int, operation: op);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not confirm the change. The library has been refreshed.');
    } finally {
      if (mounted) { setState(() => _busy = false); _reload(); }
    }
  }

  Future<void> _write(Map<String, Object?> j) async {
    await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => EditorRoute(
      worker: widget.worker, journalId: widget.journalId, journalName: j['name'] as String)));
    if (mounted) _reload();
  }

  Future<void> _read(Map<String, Object?> j, Map<String, Object?> entry) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => JournalReader(
      worker: widget.worker, entryId: entry['id'] as String, journalId: widget.journalId,
      journalName: j['name'] as String, writable: j['archived'] == false)));
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<EncryptedJournalShelf>(
    future: _shelf, builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
      }
      if (snapshot.hasError || !snapshot.hasData) {
        return Scaffold(appBar: AppBar(), body: JournalPage(child: JournalMessage(
          icon: Icons.error_outline, title: 'Journal unavailable',
          description: 'The journal could not be read.', actionLabel: 'Try again', onAction: _reload)));
      }
      final shelf = snapshot.data!;
      final j = shelf.journals.firstWhere((j) => j['id'] == widget.journalId);
      final archived = j['archived'] == true;
      final rows = _trash ? shelf.trashedPages : shelf.pages;
      return Scaffold(appBar: AppBar(title: Text(j['name'] as String), actions: [
        PopupMenuButton<String>(enabled: !_busy, onSelected: (op) => _changeJournal(j, op),
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'rename', child: Text('Rename')),
            PopupMenuItem(value: archived ? 'unarchive' : 'archive',
              child: Text(archived ? 'Unarchive' : 'Archive')),
            const PopupMenuItem(value: 'trash', child: Text('Move journal to Trash')),
          ]),
      ]), body: JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(j['name'] as String, style: Theme.of(context).textTheme.headlineLarge),
        Text('${shelf.pages.length} entries${archived ? ' · Archived' : ''}'),
        const SizedBox(height: 20),
        if (!archived && !_trash) JournalAction(label: 'Write an entry', onPressed: _busy ? null : () => _write(j)),
        Wrap(spacing: 8, children: [
          ChoiceChip(label: const Text('Entries'), selected: !_trash,
            onSelected: _busy ? null : (_) => setState(() => _trash = false)),
          ChoiceChip(label: const Text('Trash'), selected: _trash,
            onSelected: _busy ? null : (_) => setState(() => _trash = true)),
        ]),
        if (_error != null) Text(_error!, style: TextStyle(color: JournalPalette.of(context).error)),
        if (rows.isEmpty) JournalMessage(icon: Icons.menu_book_outlined,
          title: _trash ? 'Nothing in Trash' : 'No entries yet',
          description: _trash ? 'Removed entries appear here.' : 'Your saved pages will appear here.'),
        for (final e in rows) Padding(padding: const EdgeInsets.only(top: 12), child: JournalSurface(
          child: ListTile(contentPadding: EdgeInsets.zero, title: Text(entryTitle(e), maxLines: 2,
            overflow: TextOverflow.ellipsis),
            subtitle: Text(MaterialLocalizations.of(context).formatMediumDate(
              DateTime.fromMillisecondsSinceEpoch(e['createdAtMs'] as int))),
            onTap: _trash || _busy ? null : () => _read(j, e),
            trailing: archived ? null : PopupMenuButton<String>(enabled: !_busy,
              onSelected: (op) => _changeEntry(e, op), itemBuilder: (_) => [
                PopupMenuItem(value: _trash ? 'restore' : 'trash',
                  child: Text(_trash ? 'Restore' : 'Move to Trash')),
              ])))),
      ])));
    });
}

class JournalTrash extends StatefulWidget {
  const JournalTrash({super.key, required this.worker});
  final JournalEditorWorker worker;
  @override
  State<JournalTrash> createState() => _JournalTrashState();
}
class _JournalTrashState extends State<JournalTrash> {
  late Future<List<Map<String, Object?>>> _rows;
  bool _busy = false;
  @override
  void initState() { super.initState(); _rows = _load(); }
  Future<List<Map<String, Object?>>> _load() async =>
    (await widget.worker.listJournals(includeTrash: true)).where((j) => j['deletedAtMs'] != null).toList();
  Future<void> _restore(Map<String, Object?> j) async {
    if (_busy || !await confirmJournalAction(context, 'Restore journal?', 'Return this journal and its entries to your library.')) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await widget.worker.changeConsumerJournal(journalId: j['id'] as String,
        expectedName: j['name'] as String, expectedArchived: j['archived'] == true,
        expectedTrashed: true, operation: 'restore');
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Restore not confirmed. Check for a duplicate journal name.')));
    } finally {
      if (mounted) setState(() { _busy = false; _rows = _load(); });
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Journal Trash')),
    body: FutureBuilder<List<Map<String, Object?>>>(future: _rows, builder: (context, s) {
      if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
      if (s.hasError) return JournalPage(child: JournalMessage(icon: Icons.error_outline,
        title: 'Could not read Trash', description: 'No data was reset.',
        actionLabel: 'Retry', onAction: () => setState(() => _rows = _load())));
      final rows = s.data!;
      return JournalPage(child: Column(children: [
        if (rows.isEmpty) const JournalMessage(icon: Icons.delete_outline,
          title: 'Nothing in Trash', description: 'Deleted journals can be restored here.'),
        for (final j in rows) ListTile(title: Text(j['name'] as String),
          trailing: TextButton(onPressed: _busy ? null : () => _restore(j), child: const Text('Restore'))),
      ]));
    }));
}
