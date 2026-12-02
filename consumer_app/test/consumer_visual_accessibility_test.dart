import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/design/journal_cover.dart';
import 'package:navin_journal_consumer/first_run/setup_screen.dart';

double contrast(Color a,Color b){
  final x=a.computeLuminance(),y=b.computeLuminance();
  return x>y?(x+.05)/(y+.05):(y+.05)/(x+.05);
}
void main(){
  test('approved body and action contrast; stronger actionable outline',(){
    for(final palette in [JournalPalette.light,JournalPalette.dark]){
      final brightness=palette==JournalPalette.light?Brightness.light:Brightness.dark;
      expect(contrast(palette.ink,palette.paper),greaterThanOrEqualTo(4.5));
      expect(contrast(palette.secondary,palette.canvas),greaterThanOrEqualTo(4.5));
      expect(contrast(palette.action,palette.onAction),greaterThanOrEqualTo(4.5));
      expect(contrast(JournalTheme.controlOutline(brightness),palette.paper),greaterThanOrEqualTo(3));
    }
  });
  testWidgets('setup scrolls and cover choices remain reachable on narrow large-text phone',(tester) async{
    tester.view.physicalSize=const Size(320,600);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(theme:JournalTheme.light(),
      builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(textScaler:TextScaler.linear(2)),child:child!),
      home:FirstJournalSetup(onCreate:(_){},onBack:(){},allowAppearance:false)));
    expect(tester.takeException(),isNull);
    final slate=find.byWidgetPredicate((w)=>w is JournalCoverOption&&w.cover=='slate');
    await tester.ensureVisible(slate);await tester.tap(slate);await tester.pump();
    expect((tester.widget<JournalCoverOption>(slate)).selected,isTrue);
    expect(tester.takeException(),isNull);
  });
}
