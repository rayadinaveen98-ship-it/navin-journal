import 'dart:io';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';

void main(){
  late Directory dir;
  late TestVaultKey key;
  late String path,journal,other,entry;
  late MetadataStorageWorker worker;
  setUp(() async{
    dir=Directory.systemTemp.createTempSync('nj-purge-');
    key=TestVaultKey.random();path=dir.path+'/vault.db';
    final v=JournalVault.open(path,key:key,create:true);
    try{
      journal=v.createJournal('Fictional');other=v.createJournal('Keep');
      entry=v.createEntry(journalId:journal,title:'Fictional page',body:'Sample');
    }finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    worker=await MetadataStorageWorker.open(path,key:key);
  });
  tearDown(() async{await worker.close();key.destroy();dir.deleteSync(recursive:true);});
  test('only a matching trashed entry may be purged; revisions gone on reopen',() async{
    await expectLater(worker.purgePage(entry,1,1),throwsA(isA<MetadataWorkerConflict>()));
    await worker.changeEntry({'entryId':entry,'expectedVersion':1,'operation':'trash'});
    final row=(await worker.entry(entry))['entry'] as Map;
    await worker.purgePage(entry,row['version'] as int,row['deletedAtMs'] as int);
    expect((await worker.catalog())['entries'],isEmpty);
    await worker.close();worker=await MetadataStorageWorker.open(path,key:key);
    expect((await worker.catalog())['entries'],isEmpty);
    expect((await worker.catalog())['journals'],hasLength(2));
  });
  test('journal purge needs exact member versions and keeps other journal',() async{
    await worker.changeJournal({'journalId':journal,'expectedName':'Fictional','expectedArchived':false,
      'expectedDeletedAtMs':null,'operation':'trash'});
    final state=await worker.catalog();
    final row=(state['journals'] as List).singleWhere((j)=>j['id']==journal);
    final stamp=row['deletedAtMs'] as int;
    await expectLater(worker.purgeJournal(journal,stamp,{}),throwsA(isA<MetadataWorkerConflict>()));
    await worker.purgeJournal(journal,stamp,{entry:1});
    final result=await worker.catalog();
    expect(result['entries'],isEmpty);
    expect(result['journals'].single['id'],other);
    expect(result['journalPresentation'].single['order'],0);
  });
  test('moved entry history prevents journal purge',() async{
    await worker.changeEntry({'entryId':entry,'expectedVersion':1,'operation':'move','destinationJournalId':other});
    await worker.changeJournal({'journalId':journal,'expectedName':'Fictional','expectedArchived':false,
      'expectedDeletedAtMs':null,'operation':'trash'});
    final state=await worker.catalog();
    final row=(state['journals'] as List).singleWhere((j)=>j['id']==journal);
    await expectLater(worker.purgeJournal(journal,row['deletedAtMs'] as int,{}),throwsA(isA<MetadataWorkerConflict>()));
    expect((await worker.entry(entry))['entry']['journalId'],other);
  });
}
