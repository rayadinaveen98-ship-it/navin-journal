import 'dart:io';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';

void main(){
  late Directory dir;
  late TestVaultKey key;
  late MetadataFixtureStore store;
  late String path,a,b;
  const id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const op='edit-00112233445566778899aabbccddeeff';
  setUp(() async {
    dir=Directory.systemTemp.createTempSync('nj-metadata-lifecycle-');
    path=dir.path+'/vault.db';
    key=TestVaultKey.random();
    final v=JournalVault.open(path,key:key,create:true);
    try{a=v.createJournal('A');b=v.createJournal('B');}finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    store=MetadataFixtureStore(path:path,key:key);
    await store.createEntry(entryId:id,journalId:a,title:'Test',body:'తెలుగు text',eventAtMs:null,
      mood:'calm',tags:['Cinema'],favorite:true,spans:[{'start':0,'end':2,'marks':['bold']}]);
  });
  tearDown((){key.destroy();dir.deleteSync(recursive:true);});
  Future<String> copy(MetadataFixtureStore s,{String body='Draft'})=>s.preserveConflictCopy(
    operationId:op,sourceEntryId:id,journalId:a,expectedOriginalVersion:1,competingVersion:2,
    title:'Copy',body:body,eventAtMs:null,mood:'happy',tags:['Draft'],favorite:false,
    spans:[{'start':0,'end':2,'marks':['italic']}]);
  Future<int> edit()=>store.editEntry(entryId:id,expectedVersion:1,title:'Test',body:'Changed',
    eventAtMs:null,mood:'happy',tags:['New'],favorite:false,spans:[]);

  test('move trash restore retain metadata across every revision',() async{
    expect(await store.changeEntry(entryId:id,expectedVersion:1,operation:'move',destinationJournalId:b),2);
    expect(await store.changeEntry(entryId:id,expectedVersion:2,operation:'trash'),3);
    expect(await store.changeEntry(entryId:id,expectedVersion:3,operation:'restore',destinationJournalId:a),4);
    final s=await store.read();
    expect(s['entries'][0]['journalId'],a);
    expect(s['entries'][0]['deletedAtMs'],isNull);
    expect(s['revisions'],hasLength(3));
    expect(s['annotations'],hasLength(4));
    for(final row in s['annotations']){
      expect(row['mood'],'calm');expect(row['tags'],['Cinema']);expect(row['favorite'],isTrue);
      expect(row['spans'],[{'start':0,'end':2,'marks':['bold']}]);
    }
    await expectLater(store.changeEntry(entryId:id,expectedVersion:1,operation:'trash'),throwsA(isA<JournalConflict>()));
  });
  test('revision restore uses exact historical body and annotations',() async{
    await edit();
    expect(await store.changeEntry(entryId:id,expectedVersion:2,operation:'restore_revision',revision:1),3);
    final s=await store.read();
    expect(s['entries'][0]['body'],'తెలుగు text');
    expect(s['annotations'][2]['mood'],'calm');
    expect(s['annotations'][2]['spans'],[{'start':0,'end':2,'marks':['bold']}]);
    expect(s['annotations'][1]['mood'],'happy');
  });
  test('journal lifecycle clears default atomically and retains cover/order',() async{
    const c='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    await store.createJournal(journalId:c,name:'C',cover:'clay');
    await store.updateProfile(expectedName:'',expectedDefault:null,name:'Sample',defaultJournalId:c);
    await store.changeJournal(journalId:c,expectedName:'C',expectedArchived:false,expectedDeletedAtMs:null,operation:'archive');
    final state=await store.read();
    expect(state['profile']['defaultJournalId'],isNull);
    expect((state['journalPresentation'] as List).singleWhere((r)=>r['journalId']==c)['cover'],'clay');
    await store.changeJournal(journalId:c,expectedName:'C',expectedArchived:true,expectedDeletedAtMs:null,operation:'trash');
    final trashed=(await store.read())['journals'].singleWhere((r)=>r['id']==c);
    await store.changeJournal(journalId:c,expectedName:'C',expectedArchived:true,expectedDeletedAtMs:trashed['deletedAtMs'] as int,operation:'restore');
    expect((await store.read())['journals'].singleWhere((r)=>r['id']==c)['deletedAtMs'],isNull);
  });
  test('conflict copy exact retry retains draft metadata and original',() async{
    await edit();
    final copied=await copy(store);
    expect(await copy(MetadataFixtureStore(path:path,key:key)),copied);
    final s=await store.read();
    expect(s['conflictCopyReceipts'],hasLength(1));
    expect(s['entries'],hasLength(2));
    expect(s['entries'].singleWhere((r)=>r['id']==id)['body'],'Changed');
    expect(s['annotations'].singleWhere((r)=>r['entryId']==copied)['tags'],['Draft']);
    await expectLater(copy(store,body:'Different'),throwsA(isA<JournalConflict>()));
  });
  test('fault between conflict page and receipt rolls back both',() async{
    await edit();
    final failing=MetadataFixtureStore(path:path,key:key,injectFailure:(point){
      if(point=='after_metadata_conflict_copy')throw StateError('Injected fault');
    });
    await expectLater(copy(failing),throwsStateError);
    final s=await store.read();
    expect(s['entries'],hasLength(1));
    expect(s['conflictCopyReceipts'],isEmpty);
    await copy(store);
    expect((await store.read())['conflictCopyReceipts'],hasLength(1));
  });
}
