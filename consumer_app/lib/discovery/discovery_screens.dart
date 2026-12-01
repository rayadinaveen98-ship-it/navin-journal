import 'package:flutter/material.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../library/journal_library.dart' show entryTitle;
import 'entry_queries.dart';

class EntryResults extends StatelessWidget {
  const EntryResults({super.key, required this.rows, required this.journals,
    required this.onOpen, required this.emptyTitle, required this.emptyDescription});
  final List<EntryRow> rows, journals;
  final ValueChanged<EntryRow> onOpen;
  final String emptyTitle, emptyDescription;
  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return JournalMessage(icon: Icons.menu_book_outlined,
      title: emptyTitle, description: emptyDescription);
    final names = {for (final j in journals) j['id']: j['name'] as String};
    final local = MaterialLocalizations.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final group in groupByDay(rows).entries) ...[
        Padding(padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Semantics(header: true, child: Text(local.formatFullDate(group.key),
            style: Theme.of(context).textTheme.titleLarge))),
        for (final e in group.value)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: JournalSurface(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: ListTile(contentPadding: EdgeInsets.zero,
              title: Text(entryTitle(e), maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(names[e['journalId']] ?? 'Journal',
                maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right), onTap: () => onOpen(e)))),
      ],
    ]);
  }
}

enum _MemoryMode { timeline, calendar, anniversary }

class MemoriesScreen extends StatefulWidget {
  const MemoriesScreen({super.key, required this.entries, required this.journals, required this.onOpen});
  final List<EntryRow> entries, journals;
  final ValueChanged<EntryRow> onOpen;
  @override
  State<MemoriesScreen> createState() => _MemoriesScreenState();
}
class _MemoriesScreenState extends State<MemoriesScreen> {
  _MemoryMode _mode = _MemoryMode.timeline;
  DateTime _day = localDay(DateTime.now());
  @override
  Widget build(BuildContext context) {
    final today = localDay(DateTime.now());
    var first = DateTime(today.year - 100, 1, 1);
    var last = DateTime(today.year + 10, 12, 31);
    for (final e in widget.entries) {
      final day = localDay(entryDate(e));
      if (day.isBefore(first)) first = day;
      if (day.isAfter(last)) last = day;
    }
    final selected = _day.isBefore(first) || _day.isAfter(last) ? today : _day;
    final rows = switch (_mode) {
      _MemoryMode.timeline => searchEntries(widget.entries),
      _MemoryMode.calendar => searchEntries(widget.entries, from: selected, through: selected),
      _MemoryMode.anniversary => onThisDay(widget.entries, today),
    };
    return JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('A life in pages', style: Theme.of(context).textTheme.headlineLarge),
      const SizedBox(height: 12),
      Text('Return to the moments you have written down.', style: JournalTheme.reading(context)),
      const SizedBox(height: 20),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final mode in _MemoryMode.values)
          ChoiceChip(label: Text(switch(mode) {
            _MemoryMode.timeline => 'Timeline',
            _MemoryMode.calendar => 'Calendar',
            _MemoryMode.anniversary => 'On this day',
          }), selected: _mode == mode, onSelected: (_) => setState(() => _mode = mode)),
      ]),
      if (_mode == _MemoryMode.calendar) ...[
        const SizedBox(height: 12),
        JournalSurface(padding: EdgeInsets.zero, child: CalendarDatePicker(
          initialDate: selected, firstDate: first, lastDate: last,
          onDateChanged: (d) => setState(() => _day = localDay(d)))),
        const SizedBox(height: 12),
        Text(MaterialLocalizations.of(context).formatFullDate(selected)),
      ],
      const SizedBox(height: 16),
      EntryResults(rows: rows, journals: widget.journals, onOpen: widget.onOpen,
        emptyTitle: switch (_mode) {
          _MemoryMode.timeline => 'Your story starts here',
          _MemoryMode.calendar => 'No entries on this day',
          _MemoryMode.anniversary => 'No memories from past years yet',
        },
        emptyDescription: 'Saved entries will appear when they match this view.'),
    ]));
  }
}

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key, required this.entries, required this.journals, required this.onOpen});
  final List<EntryRow> entries, journals;
  final ValueChanged<EntryRow> onOpen;
  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}
class _DiscoverScreenState extends State<DiscoverScreen> {
  final _query = TextEditingController();
  String? _journal;
  DateTimeRange? _range;
  @override
  void dispose() { _query.dispose(); super.dispose(); }
  Future<void> _pickDates() async {
    final today = DateTime.now();
    var first = DateTime(today.year - 100, 1, 1);
    var last = DateTime(today.year + 10, 12, 31);
    for (final e in widget.entries) {
      final day = localDay(entryDate(e));
      if (day.isBefore(first)) first = day;
      if (day.isAfter(last)) last = day;
    }
    final picked = await showDateRangePicker(context: context, firstDate: first, lastDate: last,
      initialDateRange: _range != null && !_range!.start.isBefore(first) &&
        !_range!.end.isAfter(last) ? _range : null);
    if (picked != null && mounted) setState(() => _range = picked);
  }
  @override
  Widget build(BuildContext context) {
    final active = widget.journals.where((j) => j['archived'] == false && j['deletedAtMs'] == null).toList();
    final journal = active.any((j) => j['id'] == _journal) ? _journal : null;
    final rows = searchEntries(widget.entries, query: _query.text, journalId: journal,
      from: _range?.start, through: _range?.end);
    final local = MaterialLocalizations.of(context);
    return JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Find a memory', style: Theme.of(context).textTheme.headlineLarge),
      const SizedBox(height: 12),
      Text('Search the words you have saved on this device.', style: JournalTheme.reading(context)),
      const SizedBox(height: 24),
      TextField(controller: _query, onChanged: (_) => setState(() {}),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(labelText: 'Search entries', prefixIcon: const Icon(Icons.search),
          suffixIcon: _query.text.isEmpty ? null : IconButton(tooltip: 'Clear search',
            onPressed: () { _query.clear(); setState(() {}); }, icon: const Icon(Icons.close)))),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: ValueKey(journal), initialValue: journal, isExpanded: true,
        decoration: const InputDecoration(labelText: 'Journal'),
        items: [
          const DropdownMenuItem<String>(value: null, child: Text('All journals')),
          for (final j in active) DropdownMenuItem(value: j['id'] as String,
            child: Text(j['name'] as String, overflow: TextOverflow.ellipsis)),
        ], onChanged: (value) => setState(() => _journal = value)),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(onPressed: _pickDates, icon: const Icon(Icons.date_range_outlined),
          label: Text(_range == null ? 'Date range' :
            '${local.formatShortDate(_range!.start)} – ${local.formatShortDate(_range!.end)}')),
        if (_range != null) TextButton(onPressed: () => setState(() => _range = null), child: const Text('Clear dates')),
      ]),
      const SizedBox(height: 16),
      Semantics(liveRegion: true, child: Text('${rows.length} ${rows.length == 1 ? 'entry' : 'entries'}',
        style: Theme.of(context).textTheme.labelLarge)),
      EntryResults(rows: rows, journals: widget.journals, onOpen: widget.onOpen,
        emptyTitle: 'No matching entries', emptyDescription: 'Try different words or remove a filter.'),
    ]));
  }
}
