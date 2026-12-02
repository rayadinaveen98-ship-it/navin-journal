import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import 'package:navin_journal_consumer/design/journal_page_detail.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';

void main(){
  testWidgets('save seal never shows confirmation for pending or blocked state',(tester) async{
    Future<void> show(SavePhase phase,{bool blocked=false,bool composing=false,int local=1,int ack=1,int version=1}) =>
      tester.pumpWidget(MaterialApp(theme:JournalTheme.light(),home:Scaffold(body:PageSaveSeal(
        indicator:SaveIndicator(phase:phase,localRevision:local,acknowledgedRevision:ack,databaseVersion:version),
        label:blocked?'Save unconfirmed':composing?'Typing…':'Storage status',
        blocked:blocked,composing:composing))));
    await show(SavePhase.saved);
    expect(find.byIcon(Icons.check_circle_outline),findsOneWidget);
    await show(SavePhase.saved,local:2);
    expect(find.byIcon(Icons.check_circle_outline),findsNothing);
    await show(SavePhase.saved,blocked:true);
    expect(find.byIcon(Icons.error_outline),findsOneWidget);
    await show(SavePhase.saved,composing:true);
    expect(find.byIcon(Icons.check_circle_outline),findsNothing);
    await show(SavePhase.pristine,local:0,ack:0,version:0);
    expect(find.byIcon(Icons.check_circle_outline),findsNothing);
  });
  testWidgets('page imprint and status wrap on narrow large-text layout',(tester) async{
    await tester.binding.setSurfaceSize(const Size(320,500));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.dark(),
      builder:(context,child)=>MediaQuery(data:MediaQuery.of(context)
        .copyWith(textScaler:TextScaler.linear(2)),child:child!),
      home:Scaffold(body:Padding(padding:const EdgeInsets.all(24),child:Column(children:[
        const PageImprint(label:'Wednesday, December 2, 2026',favorite:true),
        const PageSaveSeal(indicator:SaveIndicator(phase:SavePhase.conflict,
          localRevision:2,acknowledgedRevision:1,databaseVersion:1),
          label:'Edit conflict. Review before saving',blocked:true,composing:false),
      ])))));
    expect(tester.takeException(),isNull);
    expect(find.byIcon(Icons.bookmark),findsOneWidget);
    expect(find.byIcon(Icons.error_outline),findsOneWidget);
  });
}
