import 'dart:async';
import 'application/metadata_consumer_app.dart';
import 'package:flutter/material.dart';
import 'settings/local_preferences.dart';
import 'recovery/backup_service.dart';
import 'recovery/fresh_restore_screen.dart';
import 'data/consumer_vault.dart';
import 'first_run/first_run_controller.dart';
import 'first_run/first_run_gate.dart';
import 'application/consumer_home.dart';
import 'design/journal_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // The underlying engine is still experimental. No release/private-data
  // build until the separately documented security gates have passed.
  if (const bool.fromEnvironment('dart.vm.product')) {
    throw StateError('Consumer QA source is not cleared for release');
  }
  // Explicit QA build choice, never automatic migration or a runtime toggle.
  const metadata = bool.fromEnvironment('NAVIN_METADATA_QA');
  runApp(metadata ? const MetadataConsumerApp() : const NavinJournalApp());
}
class NavinJournalApp extends StatefulWidget {
  const NavinJournalApp({super.key});
  @override
  State<NavinJournalApp> createState() => _NavinJournalAppState();
}
class _NavinJournalAppState extends State<NavinJournalApp> {
  late final ConsumerVault _vault = ConsumerVault.android();
  late final FirstRunController _controller = FirstRunController(_vault);
  final _preferences = PreferencesController(AndroidPreferencesPort());
  @override
  void initState() { super.initState(); unawaited(_preferences.reload()); }
  @override
  void dispose() {
    _controller.dispose();
    _preferences.dispose();
    // Process teardown is handled by Android. Explicit close is integrated
    // with the editor lifecycle in UX-04; do not close during a pending write.
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: _preferences, builder: (context, _) => MaterialApp(
    title: 'Navin Journal', debugShowCheckedModeBanner: false,
    theme: JournalTheme.light(readingSize: _preferences.value.textSize),
    darkTheme: JournalTheme.dark(readingSize: _preferences.value.textSize),
    themeMode: _preferences.value.appearance,
    builder: (context, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(data: media.copyWith(disableAnimations: media.disableAnimations || _preferences.value.reduceMotion), child: child!);
    },
    home: FirstRunGate(controller: _controller, allowPersonalization: false,
      restorePage: (_) => FreshRestoreScreen(restore: _vault.restoreFresh, documents: AndroidBackupDocuments()),
      home: (context) => ConsumerHome(worker: _vault.worker, preferences: _preferences)),
  ));
}
