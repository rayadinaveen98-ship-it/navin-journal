import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/recovery/cloud_backup_panel.dart';
import 'package:navin_journal_core/cloud_backup_schedule.dart';

class Fixture implements CloudBackupSettingsPort{
  BackupFrequency frequency=BackupFrequency.off;
  bool wifi=true,pending=false;
  bool fail=false;
  @override Future<CloudBackupView> read()async=>CloudBackupView(frequency:frequency,wifiOnly:wifi,
    pending:pending,available:true,lastVerifiedAt:null,nextDueAt:null);
  @override Future<void> configure(BackupFrequency f,bool w)async{if(fail)throw StateError('fixture');frequency=f;wifi=w;}
  @override Future<void> runOrReconcile()async{pending=true;}
}
void main(){
  testWidgets('unconfigured cloud has no fake enabled controls',(tester)async{
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.light(),home:const Scaffold(
      body:SingleChildScrollView(child:CloudBackupPanel()))));
    expect(find.textContaining('Cloud backup is not enabled'),findsOneWidget);
    expect(find.text('Back up now'),findsNothing);
    expect(find.byType(SwitchListTile),findsNothing);
  });
  testWidgets('local account status never enables cloud controls',(tester)async{
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.light(),home:const Scaffold(
      body:SingleChildScrollView(child:CloudBackupPanel(localStatus:'Local journal linked. Cloud enrollment required.')))));
    expect(find.textContaining('Local journal linked'),findsOneWidget);
    expect(find.text('Back up now'),findsNothing);
    expect(find.byType(SwitchListTile),findsNothing);
  });
  testWidgets('preferences read back and pending action remains truthful',(tester)async{
    final fixture=Fixture();
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.dark(),home:Scaffold(
      body:SingleChildScrollView(child:CloudBackupPanel(port:fixture)))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Daily'));
    await tester.tap(find.text('Daily'));await tester.pumpAndSettle();
    expect(fixture.frequency,BackupFrequency.daily);
    await tester.ensureVisible(find.text('Back up now'));
    await tester.tap(find.text('Back up now'));await tester.pumpAndSettle();
    expect(find.text('Backup confirmation pending'),findsOneWidget);
    expect(find.text('Check unfinished backup'),findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,isNull);
    expect(tester.takeException(),isNull);
  });
}
