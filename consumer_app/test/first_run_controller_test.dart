import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/first_run/first_run_controller.dart';

class _Port implements FirstRunPort {
  VaultPresence state = VaultPresence.absent;
  int creates = 0;
  bool failAfterCreate = false;
  Completer<void>? pause;
  @override
  Future<VaultPresence> inspect() async => state;
  @override
  Future<void> createFirstJournal(FirstJournalRequest request) async {
    creates++;
    if (pause != null) await pause!.future;
    state = VaultPresence.ready;
    if (failAfterCreate) throw StateError('Lost acknowledgement');
  }
}
const request = FirstJournalRequest(journalName: 'Test Journal');

Future<void> _setup(FirstRunController c) async {
  await c.inspect();
  c.startTour();
  c.finishTour();
}

void main() {
  test('existing vault routes directly to home', () async {
    final p = _Port()..state = VaultPresence.ready;
    final c = FirstRunController(p);
    addTearDown(c.dispose);
    await c.inspect();
    expect(c.stage, FirstRunStage.home);
    expect(p.creates, 0);
  });
  for (final entry in {
    VaultPresence.locked: FirstRunStage.locked,
    VaultPresence.recoveryPending: FirstRunStage.recovery,
    VaultPresence.inconsistent: FirstRunStage.blocked,
  }.entries) {
    test('existing unsafe state ${entry.key} cannot create', () async {
      final p = _Port()..state = entry.key;
      final c = FirstRunController(p);
      addTearDown(c.dispose);
      await c.inspect();
      await c.create(request);
      expect(c.stage, entry.value);
      expect(p.creates, 0);
    });
  }
  test('first creation waits for acknowledgement and suppresses duplicate requests', () async {
    final p = _Port()..pause = Completer<void>();
    final c = FirstRunController(p);
    addTearDown(c.dispose);
    await _setup(c);
    final first = c.create(request);
    await Future<void>.delayed(Duration.zero);
    expect(c.stage, FirstRunStage.creating);
    await c.create(request);
    expect(p.creates, 1);
    p.pause!.complete();
    await first;
    expect(c.stage, FirstRunStage.home);
  });
  test('changed storage state during setup prevents creation', () async {
    final p = _Port();
    final c = FirstRunController(p);
    addTearDown(c.dispose);
    await _setup(c);
    p.state = VaultPresence.recoveryPending;
    await c.create(request);
    expect(c.stage, FirstRunStage.recovery);
    expect(p.creates, 0);
  });
  test('lost acknowledgement requires inspection, not a second create', () async {
    final p = _Port()..failAfterCreate = true;
    final c = FirstRunController(p);
    addTearDown(c.dispose);
    await _setup(c);
    await c.create(request);
    expect(c.stage, FirstRunStage.blocked);
    expect(c.creationUncertain, isTrue);
    await c.create(request);
    expect(p.creates, 1);
    await c.inspect();
    expect(c.stage, FirstRunStage.home);
    expect(p.creates, 1);
  });
  test('invalid journal name never reaches port', () async {
    final p = _Port();
    final c = FirstRunController(p);
    addTearDown(c.dispose);
    await _setup(c);
    await c.create(const FirstJournalRequest(journalName: '  '));
    expect(c.stage, FirstRunStage.setup);
    expect(p.creates, 0);
  });
}
