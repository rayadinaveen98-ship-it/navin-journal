import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import 'package:navin_journal_consumer/design/journal_theme.dart';
import 'package:navin_journal_consumer/writing/writing_studio.dart';

class _Port implements DraftCommitPort {
  DraftContent? saved;
  bool fail = false;
  @override
  Future<CommitReceipt> commit({required String entryId,
    required int expectedVersion, required DraftContent content}) async {
    if (fail) throw StateError('Test write failure');
    saved = content;
    return CommitReceipt(entryId, expectedVersion + 1);
  }
}
void main() {
  testWidgets('free typing reaches commit and confirms saved status', (tester) async {
    final port = _Port();
    late final ValueNotifier<SaveIndicator> status;
    final draft = DraftAutosaveController(entryId: 'test', storage: port,
      onIndicator: (s) => status.value = s);
    status = ValueNotifier(draft.indicator);
    await tester.pumpWidget(MaterialApp(theme: JournalTheme.light(),
      home: WritingStudio(controller: draft, status: status, journalName: 'Test Journal')));
    await tester.enterText(find.byKey(const ValueKey('entry-body')), 'A new test thought. తెలుగు');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(port.saved?.body, 'A new test thought. తెలుగు');
    expect(find.text('Saved on this device'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await draft.closeSafely();
    status.dispose();
  });

  testWidgets('failed save stays open with live draft and can retry', (tester) async {
    final port = _Port()..fail = true;
    late final ValueNotifier<SaveIndicator> status;
    final draft = DraftAutosaveController(entryId: 'test', storage: port,
      onIndicator: (s) => status.value = s);
    status = ValueNotifier(draft.indicator);
    await tester.pumpWidget(MaterialApp(theme: JournalTheme.dark(),
      home: WritingStudio(controller: draft, status: status, journalName: 'Test Journal')));
    await tester.enterText(find.byKey(const ValueKey('entry-body')), 'Retain this text');
    await tester.tap(find.byTooltip('Close and save'));
    await tester.pumpAndSettle();
    expect(find.byType(WritingStudio), findsOneWidget);
    expect(draft.draft.body, 'Retain this text');
    expect(port.saved, isNull);
    port.fail = false;
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(port.saved?.body, 'Retain this text');
    await tester.pumpWidget(const SizedBox());
    await draft.closeSafely();
    status.dispose();
  });
}
