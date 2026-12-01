import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/design/journal_components.dart';

void main() {
  test('approved palettes retain their exact canvas and text tokens', () {
    expect(JournalTheme.light().extension<JournalPalette>()!.canvas, const Color(0xFFF8F5EE));
    expect(JournalTheme.dark().extension<JournalPalette>()!.ink, const Color(0xFFF1EDE4));
  });
  test('phone and tablet breakpoints use the approved layout contract', () {
    expect(journalLayoutFor(599), JournalLayout.compact);
    expect(journalLayoutFor(600), JournalLayout.medium);
    expect(journalLayoutFor(839), JournalLayout.medium);
    expect(journalLayoutFor(840), JournalLayout.expanded);
  });
  for (final dark in [false, true]) {
    for (final width in [360.0, 840.0]) {
      testWidgets('message and action at 200% text: dark=$dark width=$width', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 740));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        var calls = 0;
        await tester.pumpWidget(MaterialApp(
          theme: dark ? JournalTheme.dark() : JournalTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(size: Size(width, 740), textScaler: const TextScaler.linear(2)),
            child: Scaffold(body: JournalPage(child: JournalMessage(
              icon: Icons.edit_outlined, title: 'Your first page',
              description: 'Start writing whenever you are ready.',
              actionLabel: 'Write an entry', onAction: () => calls++,
            ))),
          ),
        ));
        await tester.ensureVisible(find.text('Write an entry'));
        await tester.tap(find.text('Write an entry'));
        await tester.pump();
        expect(calls, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('unavailable action is disabled', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: JournalTheme.light(),
      home: const Scaffold(body: JournalAction(label: 'Not available', onPressed: null))));
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
  });
  testWidgets('reduced motion resolves to zero duration', (tester) async {
    Duration? duration;
    await tester.pumpWidget(MaterialApp(home: MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: Builder(builder: (context) {
        duration = JournalTheme.motion(context);
        return const SizedBox();
      }),
    )));
    expect(duration, Duration.zero);
  });
}
