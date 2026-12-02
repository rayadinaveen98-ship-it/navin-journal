import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/design/journal_index.dart';
import 'package:navin_journal_consumer/settings/local_preferences.dart';
import 'package:navin_journal_consumer/settings/metadata_profile_screen.dart';

class _Preferences implements PreferencesPort{
  LocalPreferences value=const LocalPreferences();
  @override Future<LocalPreferences> read() async=>value;
  @override Future<void> write(LocalPreferences next) async{value=next;}
}
void main(){
  testWidgets('archive row retains actual metadata and favorite, grouped date not repeated',(tester) async{
    var opened=0;
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.light(),home:Scaffold(
      body:JournalIndexRow(title:'తెలుగు memory',date:DateTime(2026,12,2),showDate:false,
        journalName:'My Journal',metadata:'calm · family',favorite:true,onOpen:()=>opened++))));
    expect(find.text('calm · family'),findsOneWidget);
    expect(find.byIcon(Icons.bookmark),findsOneWidget);
    await tester.tap(find.text('తెలుగు memory'));expect(opened,1);
    expect(tester.takeException(),isNull);
  });
  testWidgets('refined settings retain verified preference changes and no fake cloud route',(tester) async{
    final port=_Preferences(),controller=PreferencesController(port);
    await controller.reload();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.light(),home:MetadataSettingsScreen(preferences:controller)));
    await tester.ensureVisible(find.text('Midnight Archive'));
    await tester.tap(find.text('Midnight Archive'));await tester.pumpAndSettle();
    expect(controller.value.appearance,ThemeMode.dark);
    expect(port.value.appearance,ThemeMode.dark);
    expect(find.text('Cloud sync and account access are not enabled.'),findsOneWidget);
    expect(find.text('Backup and verification'),findsNothing);
    expect(tester.takeException(),isNull);
  });
}
