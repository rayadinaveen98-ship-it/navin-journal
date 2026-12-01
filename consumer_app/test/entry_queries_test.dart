import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/discovery/entry_queries.dart';

EntryRow row(String id, String journal, DateTime date, String text, {bool deleted = false, DateTime? event}) => {
  'id': id, 'journalId': journal, 'title': '', 'body': text,
  'createdAtMs': date.millisecondsSinceEpoch, 'eventAtMs': event?.millisecondsSinceEpoch,
  'deletedAtMs': deleted ? 1 : null,
};
void main() {
  final rows = [
    row('a','one',DateTime(2026,12,1,23,59),'Cinema తెలుగు'),
    row('b','one',DateTime(2025,12,1),'A cinema memory'),
    row('c','two',DateTime(2026,12,2),'cinema'),
    row('d','one',DateTime(2026,12,1),'cinema',deleted:true),
    row('e','three',DateTime(2026,12,1),'cinema'),
  ];
  final journals = [
    {'id':'one','archived':false,'deletedAtMs':null},
    {'id':'two','archived':true,'deletedAtMs':null},
    {'id':'three','archived':false,'deletedAtMs':1},
  ];
  test('excludes trash and archived journals before discovery', () {
    expect(visibleEntries(rows,journals).map((e)=>e['id']), ['a','b']);
  });
  test('matches English case and exact Telugu words without an index', () {
    expect(searchEntries(rows,query:'CINEMA తెలుగు').map((e)=>e['id']), ['a']);
  });
  test('inclusive local end date and journal filter', () {
    expect(searchEntries(rows,journalId:'one',from:DateTime(2026,12,1),
      through:DateTime(2026,12,1)).map((e)=>e['id']), ['a']);
  });
  test('anniversaries exclude current year', () {
    expect(onThisDay(rows,DateTime(2026,12,1)).map((e)=>e['id']), ['b']);
  });
  test('event date takes precedence over creation date', () {
    final e = row('event','one',DateTime(2026,12,2),'event',event:DateTime(2025,12,1));
    expect(sameDay(entryDate(e),DateTime(2025,12,1)),isTrue);
  });
}
