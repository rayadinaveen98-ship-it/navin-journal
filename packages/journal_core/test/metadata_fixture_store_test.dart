import 'dart:io';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/product_snapshot.dart';

void main(){
  late Directory dir;
  late String path,a,b,id;
  late TestVaultKey key;
  late MetadataFixtureStore store;
  setUp(() async {
    dir=Directory.systemTemp.createTempSync('nj-meta-store-');
    path=dir.path+'/vault.db';
    key=TestVaultKey.random();
    final v=JournalVault.open(path,key:key,create:true);
    try{
      a=v.createJournal('Fictional A');
      b=v.createJournal('Fictional B');
      id=v.createEntry(journalId:a,title:'Test',body:'తెలుగు example');
    }finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    store=MetadataFixtureStore(path:path,key:key);
  });
  tearDown((){key.destroy();dir.deleteSync(recursive:true);});

  Future<int> edit(MetadataFixtureStore s,int version,{String? mood='calm',String body='తెలుగు example'}) =>
    s.editEntry(entryId:id,expectedVersion:version,title:'Test',body:body,eventAtMs:null,
      mood:mood,tags:['Cinema','తెలుగు'],favorite:true,
      spans:[{'start':0,'end':2,'marks':['bold']}]);

  test('annotation revision persists with exact text across independent opens',() async{
    expect(await edit(store,1),2);
    expect(await edit(store,2),2);
    expect(await edit(store,2,mood:'happy'),3);
    final state=await MetadataFixtureStore(path:path,key:key).read();
    expect(state['annotations'],hasLength(2));
    expect(state['annotations'][0]['version'],2);
    expect(state['annotations'][0]['mood'],'calm');
    expect(state['annotations'][1]['mood'],'happy');
    expect(state['revisions'],hasLength(2));
    expect(state['entries'][0]['body'],'తెలుగు example');
    await expectLater(edit(store,1),throwsA(isA<JournalConflict>()));
    expect(()=>JournalVault.open(path,key:key),throwsA(isA<JournalUnavailable>()));
  });
  test('invalid metadata rolls back text and revision',() async{
    await expectLater(edit(store,1,mood:'invalid',body:'Changed'),throwsA(isA<ProductSnapshotRejected>()));
    final state=await store.read();
    expect(state['entries'][0]['version'],1);
    expect(state['entries'][0]['body'],'తెలుగు example');
    expect(state['annotations'],isEmpty);
    expect(state['revisions'],isEmpty);
  });
  test('injected transaction failure restores frozen state',() async{
    final fault=MetadataFixtureStore(path:path,key:key,injectFailure:(point){
      if(point=='after_metadata_revision')throw StateError('Injected fault');
    });
    await expectLater(edit(fault,1),throwsStateError);
    expect((await store.read())['revisions'],isEmpty);
    expect(await edit(store,1),2);
  });
  test('profile cover and order persist without losing other fields',() async{
    await store.updateProfile(expectedName:'',expectedDefault:null,name:'Fictional name',defaultJournalId:a);
    await store.updateCover(journalId:a,expectedCover:'sage',cover:'clay');
    final current=((await store.read())['journalPresentation'] as List).map((r)=>r['journalId'] as String).toList();
    await store.reorder(expectedOrder:current,newOrder:current.reversed.toList());
    final state=await store.read();
    expect(state['profile'],{'displayName':'Fictional name','defaultJournalId':a});
    expect(state['journalPresentation'][0]['journalId'],current.last);
    expect((state['journalPresentation'] as List).singleWhere((r)=>r['journalId']==a)['cover'],'clay');
    await expectLater(store.updateProfile(expectedName:'',expectedDefault:null,name:'Stale',defaultJournalId:b),throwsA(isA<JournalConflict>()));
    await expectLater(store.reorder(expectedOrder:current,newOrder:[a,b]),throwsA(isA<JournalConflict>()));
  });
  test('invalid default and duplicate order rejected',() async{
    await expectLater(store.updateProfile(expectedName:'',expectedDefault:null,name:'Name',defaultJournalId:'missing'),throwsA(isA<JournalUnavailable>()));
    final current=((await store.read())['journalPresentation'] as List).map((r)=>r['journalId'] as String).toList();
    await expectLater(store.reorder(expectedOrder:current,newOrder:[a,a]),throwsA(isA<JournalUnavailable>()));
    expect((await store.read())['profile'],{'displayName':'','defaultJournalId':null});
  });
}
