import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/design/journal_index.dart';

void main(){
  testWidgets('writing desk exposes real journal and write action',(tester) async{
    var writes=0;
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.light(),home:Scaffold(
      body:SingleChildScrollView(child:WritingDeskPage(journalName:'My memories',
        writtenToday:2,onWrite:()=>writes++)))));
    expect(find.text('Writing in My memories'),findsOneWidget);
    expect(find.text('2 pages written today.'),findsOneWidget);
    await tester.ensureVisible(find.text('Write an entry'));
    await tester.tap(find.text('Write an entry'));expect(writes,1);
    expect(tester.takeException(),isNull);
  });
  testWidgets('index row stays readable on narrow large-text phone and routes once',(tester) async{
    await tester.binding.setSurfaceSize(const Size(320,600));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    var opens=0;
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.dark(),
      builder:(context,child)=>MediaQuery(data:MediaQuery.of(context)
        .copyWith(textScaler:TextScaler.linear(2)),child:child!),
      home:Scaffold(body:SingleChildScrollView(child:JournalIndexRow(
        title:'A memory worth keeping తెలుగు',date:DateTime(2026,12,2),
        journalName:'My memories',favorite:true,onOpen:()=>opens++)))));
    await tester.tap(find.text('A memory worth keeping తెలుగు'));expect(opens,1);
    expect(find.text('My memories'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
