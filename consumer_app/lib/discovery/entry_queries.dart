/// Pure in-memory queries over the encrypted worker's current read result.
/// No network, plaintext index, persistent query history or extra cache.
typedef EntryRow = Map<String, Object?>;

DateTime entryDate(EntryRow entry) => DateTime.fromMillisecondsSinceEpoch(
  (entry['eventAtMs'] ?? entry['createdAtMs']) as int);
DateTime localDay(DateTime date) => DateTime(date.year, date.month, date.day);
bool sameDay(DateTime a, DateTime b) =>
  a.year == b.year && a.month == b.month && a.day == b.day;

List<EntryRow> visibleEntries(Iterable<EntryRow> entries, Iterable<EntryRow> journals) {
  final ids = journals.where((j) => j['deletedAtMs'] == null && j['archived'] == false)
    .map((j) => j['id']).toSet();
  return entries.where((e) => e['deletedAtMs'] == null && ids.contains(e['journalId'])).toList();
}

List<EntryRow> searchEntries(Iterable<EntryRow> entries, {
  String query = '', String? journalId, DateTime? from, DateTime? through,
}) {
  final words = query.trim().toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  final start = from == null ? null : localDay(from);
  final end = through == null ? null : DateTime(through.year, through.month, through.day + 1);
  final rows = entries.where((e) {
    if (e['deletedAtMs'] != null || (journalId != null && e['journalId'] != journalId)) return false;
    final date = entryDate(e);
    if ((start != null && date.isBefore(start)) || (end != null && !date.isBefore(end))) return false;
    final text = '${e['title']}\n${e['body']}'.toLowerCase();
    return words.every(text.contains);
  }).toList();
  rows.sort((a,b) {
    final date = entryDate(b).compareTo(entryDate(a));
    return date != 0 ? date : (a['id'] as String).compareTo(b['id'] as String);
  });
  return rows;
}

List<EntryRow> onThisDay(Iterable<EntryRow> entries, DateTime today) =>
  searchEntries(entries).where((e) {
    final date = entryDate(e);
    return date.year < today.year && date.month == today.month && date.day == today.day;
  }).toList();

Map<DateTime, List<EntryRow>> groupByDay(Iterable<EntryRow> entries) {
  final result = <DateTime, List<EntryRow>>{};
  for (final row in searchEntries(entries)) {
    result.putIfAbsent(localDay(entryDate(row)), () => <EntryRow>[]).add(row);
  }
  return result;
}
