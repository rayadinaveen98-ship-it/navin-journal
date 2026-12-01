import 'dart:async';
import 'package:test/test.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';

class _ControlledPort implements DraftCommitPort {
  final calls=<DraftContent>[];
  final pending=<Completer<CommitReceipt>>[];
  @override Future<CommitReceipt> commit({required String entryId,required int expectedVersion,required DraftContent content}){
    calls.add(content);
    final c=Completer<CommitReceipt>();pending.add(c);return c.future;
  }
}
DraftContent content(String text)=>DraftContent(title:'',body:text,metadata:'{}');
void main(){
  test('metadata composition arriving during in-flight save is not committed by drain',() async{
    final port=_ControlledPort();
    final c=DraftAutosaveController(entryId:'page',storage:port,initial:content(''),
      debounce:const Duration(days:1));
    c.updateContent(content('First'));
    final first=c.flush();
    expect(port.calls,hasLength(1));
    c.startComposition();c.updateContent(content('తెలు'));
    port.pending[0].complete(const CommitReceipt('page',1));
    await first;
    expect(port.calls,hasLength(1));
    expect(c.indicator.hasUnsavedChanges,isTrue);
    await c.flush();
    expect(port.calls,hasLength(1));
    c.updateContent(content('తెలుగు'));c.endComposition();
    final second=c.flush();
    expect(port.calls,hasLength(2));
    port.pending[1].complete(const CommitReceipt('page',2));
    await second;
    expect(c.indicator.phase,SavePhase.saved);
    expect(await c.closeSafely(),isTrue);
  });
  test('explicit verified no-op receipt accepts same existing version for metadata only',() async{
    final port=_ControlledPort();
    final c=DraftAutosaveController(entryId:'page',storage:port,initial:content('First'),
      committedVersion:2,debounce:const Duration(days:1));
    c.updateContent(content('New'));
    final saving=c.flush();
    port.pending.single.complete(const CommitReceipt('page',2,verifiedUnchanged:true));
    await saving;
    expect(c.indicator.phase,SavePhase.saved);
    expect(c.indicator.databaseVersion,2);
    expect(await c.closeSafely(),isTrue);
  });
  test('ordinary same-version acknowledgement remains rejected',() async{
    final port=_ControlledPort();
    final c=DraftAutosaveController(entryId:'page',storage:port,initial:content('First'),
      committedVersion:2,debounce:const Duration(days:1));
    c.updateContent(content('New'));
    final saving=c.flush();
    port.pending.single.complete(const CommitReceipt('page',2));
    await saving;
    expect(c.indicator.phase,SavePhase.error);
    c.abandonFictionalTestDraft();
  });
}
