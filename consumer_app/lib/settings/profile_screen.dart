import 'package:flutter/material.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../discovery/entry_queries.dart';
import '../first_run/onboarding_screen.dart';
import '../library/journal_library.dart';
import 'local_preferences.dart';
import '../recovery/backup_screen.dart';
import '../recovery/backup_service.dart';

@immutable
class JournalStatistics {
  const JournalStatistics(this.journals, this.entries, this.days);
  final int journals, entries, days;
  factory JournalStatistics.fromRows(List<EntryRow> journals, List<EntryRow> entries) {
    final ids = journals.where((j) => j['deletedAtMs'] == null).map((j) => j['id']).toSet();
    final rows = entries.where((e) => e['deletedAtMs'] == null && ids.contains(e['journalId'])).toList();
    final days = rows.map((e) => localDay(DateTime.fromMillisecondsSinceEpoch(e['createdAtMs'] as int))).toSet();
    return JournalStatistics(ids.length, rows.length, days.length);
  }
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.worker, required this.preferences});
  final JournalEditorWorker worker;
  final PreferencesController preferences;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}
class _ProfileScreenState extends State<ProfileScreen> {
  late Future<JournalStatistics> _stats;
  @override
  void initState() { super.initState(); _stats = _load(); }
  Future<JournalStatistics> _load() async =>
    JournalStatistics.fromRows(await widget.worker.listJournals(), await widget.worker.listEntries());
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return Scaffold(appBar: AppBar(title: const Text('Your space')), body: JournalPage(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft, child: CircleAvatar(radius: 30,
          backgroundColor: p.subtle, foregroundColor: p.action,
          child: const Icon(Icons.person_outline, size: 30))),
        const SizedBox(height: 16),
        Text('Your journal journey', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 8),
        Text('Local journal · No account required', style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 24),
        FutureBuilder<JournalStatistics>(future: _stats, builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (s.hasError || !s.hasData) return JournalMessage(icon: Icons.error_outline,
            title: 'Statistics unavailable', description: 'Could not read the saved library.',
            actionLabel: 'Retry', onAction: () => setState(() => _stats = _load()));
          final stats = s.data!;
          return JournalSurface(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final item in [('Journals', stats.journals), ('Saved entries', stats.entries), ('Days represented', stats.days)])
              Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(children: [
                Expanded(child: Text(item.$1)),
                Text(item.$2.toString(), style: Theme.of(context).textTheme.titleLarge),
              ])),
            const SizedBox(height: 8),
            Text('Includes archived journals, excludes Trash. Days are based on entry creation dates.',
              style: Theme.of(context).textTheme.bodyMedium),
          ]));
        }),
        const SizedBox(height: 24),
        JournalAction(label: 'Settings', onPressed: () => Navigator.push<void>(context,
          MaterialPageRoute(builder: (_) => SettingsScreen(worker: widget.worker, preferences: widget.preferences)))),
      ]),
    ));
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.worker, required this.preferences});
  final JournalEditorWorker worker;
  final PreferencesController preferences;
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Settings')),
    body: ListenableBuilder(listenable: preferences, builder: (context, _) {
      final prefs = preferences.value;
      final enabled = preferences.available && !preferences.busy;
      return JournalPage(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Appearance', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        JournalSurface(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final mode in ThemeMode.values) ChoiceChip(label: Text(switch(mode) {
              ThemeMode.system => 'System', ThemeMode.light => 'Light', ThemeMode.dark => 'Dark',
            }), selected: prefs.appearance == mode, onSelected: enabled ? (_) {
              preferences.update(prefs.copyWith(appearance: mode));
            } : null),
          ]),
          const SizedBox(height: 20),
          Text('Writing and reading text size', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final size in LocalPreferences.allowedSizes) ChoiceChip(label: Text(size.toInt().toString()),
              selected: prefs.textSize == size, onSelected: enabled ? (_) {
                preferences.update(prefs.copyWith(textSize: size));
              } : null),
          ]),
          const SizedBox(height: 12),
          Text('A little room for your thoughts.', style: JournalTheme.reading(context)),
          const Divider(),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Reduce motion'),
            subtitle: const Text('System accessibility preferences are always respected.'),
            value: prefs.reduceMotion, onChanged: enabled ? (value) {
              preferences.update(prefs.copyWith(reduceMotion: value));
            } : null),
          if (preferences.busy) const LinearProgressIndicator(),
          if (preferences.error != null) ...[
            Text(preferences.error!, style: TextStyle(color: JournalPalette.of(context).error)),
            TextButton(onPressed: preferences.busy ? null : preferences.reload, child: const Text('Check again')),
          ],
        ])),
        const SizedBox(height: 24),
        Text('Library', style: Theme.of(context).textTheme.titleLarge),
        ListTile(leading: const Icon(Icons.delete_outline), title: const Text('Journal Trash'),
          trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push<void>(context,
            MaterialPageRoute(builder: (_) => JournalTrash(worker: worker)))),
        const SizedBox(height: 16),
        Text('Privacy and recovery', style: Theme.of(context).textTheme.titleLarge),
        ListTile(leading: const Icon(Icons.shield_outlined), title: const Text('Backup and verification'),
          trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push<void>(context,
            MaterialPageRoute(builder: (_) => BackupScreen(service: BackupService(worker, AndroidBackupDocuments()))))),
        const SizedBox(height: 16),
        Text('Help and about', style: Theme.of(context).textTheme.titleLarge),
        ListTile(leading: const Icon(Icons.auto_stories_outlined), title: const Text('Show app tour'),
          trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push<void>(context,
            MaterialPageRoute(builder: (ctx) => OnboardingScreen(replay: true,
              onFinish: () => Navigator.pop(ctx))))),
        ListTile(leading: const Icon(Icons.info_outline), title: const Text('About Navin Journal'),
          trailing: const Icon(Icons.chevron_right), onTap: () => showAboutDialog(context: context,
            applicationName: 'Navin Journal', applicationVersion: '0.3.0 · QA',
            children: [const Text('A private space for writing and remembering. This QA candidate is not cleared for sensitive personal diaries.')])),
      ]));
    }));
}
