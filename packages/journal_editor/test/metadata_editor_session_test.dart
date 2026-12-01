import 'dart:io';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';

void main(){
  late Directory dir;
  late String path,journal;
  late TestVaultKey key;
  late MetadataStorageWorker worker;
  setUp(() async{
    dir=Directory.systemTemp.createTempSync('nj-meta-session-');
    path=dir.path+'/vault.db';key=TestVaultKey.random();
    final v=JournalVault.open(path,key:key,create:true);
    try{journal=v.createJournal('Fictional');}finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    worker=await MetadataStorageWorker.open(path,key:key);
  });
  tearDown(() async{await worker.close();key.destroy();dir.deleteSync(recursive:true);});
  MetadataDraft draft({String mood='calm',String body='తెలుగు text'}) =>
    MetadataDraft(title:'Test',body:body,eventAtMs:null,mood:mood,tags:['Cinema'],favorite:true,
      spans:[{'start':0,'end':2,'marks':['bold']}]);
  Future<MetadataEditorSession> open({String? id})=>MetadataEditorSession.open(
    worker:worker,journalId:journal,existingEntryId:id,debounce:const Duration(days:1));
  test('metadata-only edit saves a new version and reopens exact data',() async{
    final s=await open();
    s.update(draft());await s.flush();
    expect(s.indicator.phase,SavePhase.saved);
    expect(s.indicator.databaseVersion,1);
    s.update(draft(mood:'happy'));await s.flush();
    expect(s.indicator.databaseVersion,2);
    expect(await s.closeSafely(),isTrue);
    final reopened=await open(id:s.entryId);
    expect(reopened.draft.fields,draft(mood:'happy').fields);
    expect(await reopened.closeSafely(),isTrue);
  });
  test('untouched blank never creates a page; metadata-only blank rejected',() async{
    final s=await open();
    expect(()=>s.update(MetadataDraft(title:'',body:'',eventAtMs:null,mood:'calm',tags:[],favorite:false,spans:[])),throwsArgumentError);
    expect(await s.closeSafely(),isTrue);
    expect((await worker.catalog())['entries'],isEmpty);
  });
  test('composition blocks safe close and preserves complete payload on save',() async{
    final s=await open();
    s.startComposition();s.update(draft());
    expect(await s.closeSafely(),isFalse);
    s.endComposition();expect(await s.closeSafely(),isTrue);
    final read=await worker.entry(s.entryId);
    expect(read['annotations'][0]['tags'],['Cinema']);
  });
  test('stale external version latches conflict and retains local draft',() async{
    final s=await open();s.update(draft());await s.flush();
    await worker.edit({'entryId':s.entryId,'expectedVersion':1,...draft(mood:'happy').fields});
    s.update(draft(mood:'sad'));await s.flush();
    expect(s.hasConflict,isTrue);
    expect(s.draft.fields['mood'],'sad');
    expect(await s.closeSafely(),isFalse);
    expect((await worker.entry(s.entryId))['annotations'].last['mood'],'happy');
  });
  test('keep both verifies full metadata and does not change original',() async{
    final s=await open();s.update(draft());await s.flush();
    await worker.edit({'entryId':s.entryId,'expectedVersion':1,...draft(mood:'happy').fields});
    s.update(draft(mood:'sad'));await s.flush();
    final reviewed=await s.readConflict();
    expect(reviewed.version,2);
    expect(reviewed.draft.fields['mood'],'happy');
    expect(await s.preserveReviewedConflict(reviewed),isTrue);
    final source=await worker.entry(s.entryId);
    expect(source['entry']['version'],2);
    expect(MetadataDraft.fromRead(source).fields,draft(mood:'happy').fields);
    final receipt=(source['receipts'] as List).single;
    final copy=await worker.entry(receipt['copyEntryId'] as String);
    expect(MetadataDraft.fromRead(copy).fields,draft(mood:'sad').fields);
    expect(copy['entry']['version'],1);
    expect(await s.preserveReviewedConflict(reviewed),isFalse);
    expect((await worker.catalog())['entries'],hasLength(2));
  });
  test('stale conflict review cannot copy until refreshed',() async{
    final s=await open();s.update(draft());await s.flush();
    await worker.edit({'entryId':s.entryId,'expectedVersion':1,...draft(mood:'happy').fields});
    s.update(draft(mood:'sad'));await s.flush();
    final old=await s.readConflict();
    await worker.edit({'entryId':s.entryId,'expectedVersion':2,...draft(mood:'hopeful').fields});
    await expectLater(s.preserveReviewedConflict(old),throwsA(isA<MetadataWorkerConflict>()));
    expect(s.copyAttempted,isFalse);
    expect((await worker.catalog())['entries'],hasLength(1));
    final current=await s.readConflict();
    expect(current.version,3);
    expect(await s.preserveReviewedConflict(current),isTrue);
    expect((await worker.catalog())['entries'],hasLength(2));
  });
  test('unconfirmed save does not permit closing',() async{
    final s=await open();s.update(draft(mood:'invalid'));await s.flush();
    expect(s.indicator.phase,SavePhase.error);
    expect(s.requiresReconciliation,isTrue);
    expect(await s.closeSafely(),isFalse);
    expect(s.draft.fields['mood'],'invalid');
  });
}
