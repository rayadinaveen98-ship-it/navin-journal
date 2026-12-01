import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/settings/local_preferences.dart';
import 'package:navin_journal_consumer/settings/profile_screen.dart';

class MemoryPreferences implements PreferencesPort {
  LocalPreferences saved = const LocalPreferences();
  bool wrongReadback = false;
  @override Future<LocalPreferences> read() async => saved;
  @override Future<void> write(LocalPreferences value) async {
    if (!wrongReadback) saved = value;
  }
}

void main() {
  test('preferences confirmed before application and survive controller recreation', () async {
    final port = MemoryPreferences();
    final c = PreferencesController(port);
    await c.reload();
    await c.update(const LocalPreferences(appearance: ThemeMode.dark, textSize: 22, reduceMotion: true));
    expect(c.value.appearance, ThemeMode.dark);
    c.dispose();
    final reopened = PreferencesController(port);
    await reopened.reload();
    expect(reopened.value.textSize, 22);
    expect(reopened.value.reduceMotion, isTrue);
    reopened.dispose();
  });
  test('mismatched readback retains current setting and requires reinspection', () async {
    final port = MemoryPreferences();
    final c = PreferencesController(port);
    await c.reload();
    port.wrongReadback = true;
    await c.update(const LocalPreferences(appearance: ThemeMode.dark));
    expect(c.value.appearance, ThemeMode.system);
    expect(c.available, isFalse);
    expect(c.error, isNotNull);
    c.dispose();
  });
  test('statistics include archived but not trashed journals and count distinct days', () {
    final time = DateTime(2026,12,1).millisecondsSinceEpoch;
    final stats = JournalStatistics.fromRows([
      {'id':'a','deletedAtMs':null}, {'id':'b','archived':true,'deletedAtMs':null},
      {'id':'c','deletedAtMs':1},
    ], [
      {'journalId':'a','createdAtMs':time,'deletedAtMs':null},
      {'journalId':'b','createdAtMs':time,'deletedAtMs':null},
      {'journalId':'c','createdAtMs':time,'deletedAtMs':null},
      {'journalId':'a','createdAtMs':time,'deletedAtMs':1},
    ]);
    expect([stats.journals,stats.entries,stats.days],[2,2,1]);
  });
}
