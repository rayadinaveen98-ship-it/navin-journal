import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/design/folded_page.dart';
import 'package:navin_journal_consumer/design/journal_navigation.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/first_run/welcome_screen.dart';

void main() {
  for (final width in [360.0, 700.0, 1024.0]) {
    for (final dark in [false, true]) {
      testWidgets('navigation callback and editor hiding width=$width dark=$dark', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        JournalDestination? chosen;
        Widget build(bool hidden) => MaterialApp(
          theme: dark ? JournalTheme.dark() : JournalTheme.light(),
          home: Scaffold(body: JournalNavigation(
            selected: JournalDestination.today, onSelected: (v) => chosen = v,
            hideNavigation: hidden, child: const Center(child: Text('Page')),
          )),
        );
        await tester.pumpWidget(build(false));
        await tester.tap(find.text('Journals'));
        expect(chosen, JournalDestination.journals);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(build(true));
        expect(find.text('Journals'), findsNothing);
        expect(find.text('Page'), findsOneWidget);
      });
    }
  }
  testWidgets('welcome omits unavailable account and restore actions', (tester) async {
    int calls = 0;
    await tester.pumpWidget(MaterialApp(theme: JournalTheme.light(),
      home: WelcomeScreen(onStartLocally: () => calls++, animateMark: false)));
    expect(find.byType(FoldedPage), findsOneWidget);
    expect(find.text('Create an account'), findsNothing);
    expect(find.text('Sign in'), findsNothing);
    expect(find.text('Restore an existing journal'), findsNothing);
    await tester.ensureVisible(find.text('Start my journal'));
    await tester.tap(find.text('Start my journal'));
    expect(calls, 1);
  });
  testWidgets('welcome provides only explicitly connected optional routes', (tester) async {
    int calls = 0;
    await tester.pumpWidget(MaterialApp(theme: JournalTheme.dark(),
      home: WelcomeScreen(onStartLocally: () {}, onRestore: () => calls++, animateMark: false)));
    await tester.ensureVisible(find.text('Restore an existing journal'));
    await tester.tap(find.text('Restore an existing journal'));
    expect(calls, 1);
    expect(find.text('Sign in'), findsNothing);
  });
}
