import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/design/journal_cover.dart';
import 'package:navin_journal_consumer/first_run/first_run_controller.dart';
import 'package:navin_journal_consumer/first_run/onboarding_screen.dart';
import 'package:navin_journal_consumer/first_run/setup_screen.dart';

void main(){
  testWidgets('tour previous and continue retain existing flow',(tester) async{
    var done=0;
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.light(),
      home:OnboardingScreen(onFinish:()=>done++)));
    expect(find.text('A space for every thought'),findsOneWidget);
    await tester.ensureVisible(find.text('Continue'));await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Keep what matters'),findsOneWidget);
    await tester.tap(find.byTooltip('Previous'));await tester.pumpAndSettle();
    expect(find.text('A space for every thought'),findsOneWidget);
    await tester.tap(find.text('Skip'));expect(done,1);
  });

  testWidgets('cover preview follows typed name and submit retains exact choice',(tester) async{
    FirstJournalRequest? result;
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.dark(),
      home:FirstJournalSetup(onCreate:(r)=>result=r,onBack:(){},allowAppearance:false)));
    final fields=find.byType(TextFormField);
    await tester.enterText(fields.at(1),'My memories');
    await tester.pump();
    final slate=find.byWidgetPredicate((w)=>w is JournalCoverOption&&w.cover=='slate');
    await tester.ensureVisible(slate);await tester.tap(slate);await tester.pump();
    final option=tester.widget<JournalCoverOption>(slate);
    expect(option.previewName,'My memories');expect(option.selected,isTrue);
    final submit=find.text('Create my journal');
    await tester.ensureVisible(submit);await tester.tap(submit);await tester.pump();
    expect(result?.journalName,'My memories');expect(result?.cover,JournalCover.slate);
    expect(tester.takeException(),isNull);
  });
}
