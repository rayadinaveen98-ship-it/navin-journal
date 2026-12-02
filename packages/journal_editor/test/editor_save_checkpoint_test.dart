import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_editor/editor_save_checkpoint.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';

void main(){
  late Directory root;
  late String path,journal;
  late TestVaultKey key;
  late Map<String,Object?> attempt;
  late Uint8List dek;
  MetadataStorageWorker? worker;
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-editor-recovery-');
    path=root.path+'/journal.sqlite3';key=TestVaultKey.random();
    final hex=key.hex;dek=Uint8List.fromList(List.generate(32,(i)=>int.parse(hex.substring(i*2,i*2+2),radix:16)));
    final v=JournalVault.open(path,key:key,create:true);
    try{journal=v.createJournal('Fictional');}finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    attempt={'entryId':'1'.padLeft(32,'0'),'journalId':journal,'expectedVersion':0,
      'title':'Fictional checkpoint','body':'తెలుగు checkpoint','eventAtMs':null,'mood':'calm',
      'tags':['Cinema'],'favorite':true,'spans':<Map<String,dynamic>>[]};
  });
  tearDown(()async{await worker?.close();worker=null;key.destroy();dek.fillRange(0,dek.length,0);await root.delete(recursive:true);});
  Future<void> checkpoint()async{
    final record=await EditorSaveCheckpoint.open(root,dek);
    try{await record.prepare(attempt);}finally{record.close();}
  }
  test('interrupted precommit save resumes stable ID after explicit recovery',()async{
    await checkpoint();
    final w=await MetadataStorageWorker.open(path,key:key);worker=w;
    expect(w.recoveryPending,true);
    expect((await w.catalog())['entries'],isEmpty);
    expect(await w.pendingEditorSave(),attempt);
    expect(await w.recoverEditorSave(),true);
    expect(w.recoveryPending,false);
    expect((await w.entry(attempt['entryId'] as String))['entry']['body'],attempt['body']);
    expect(await File(root.path+'/'+EditorSaveCheckpoint.filename).exists(),false);
  });
  test('authenticated interrupted stage can be explicitly recovered',()async{
    await checkpoint();
    await File(root.path+'/'+EditorSaveCheckpoint.filename).rename(root.path+'/'+EditorSaveCheckpoint.stageName);
    final w=await MetadataStorageWorker.open(path,key:key);worker=w;
    expect(w.recoveryPending,true);
    expect(await w.pendingEditorSave(),attempt);
    expect(await w.recoverEditorSave(),true);
    expect((await w.entry(attempt['entryId'] as String))['entry']['version'],1);
    expect(await File(root.path+'/'+EditorSaveCheckpoint.stageName).exists(),false);
    expect(await File(root.path+'/'+EditorSaveCheckpoint.filename).exists(),false);
  });
  test('partial stage remains blocked and is never discarded',()async{
    final stage=File(root.path+'/'+EditorSaveCheckpoint.stageName);
    await stage.writeAsBytes([1,2,3],flush:true);
    final w=await MetadataStorageWorker.open(path,key:key);worker=w;
    expect(w.recoveryPending,true);
    await expectLater(w.pendingEditorSave(),throwsA(isA<MetadataWorkerUnknownAcknowledgement>()));
    expect(await stage.readAsBytes(),[1,2,3]);
  });
  test('already committed save is verified without duplicate version',()async{
    final s=MetadataFixtureStore(path:path,key:key);
    await s.createEntry(entryId:attempt['entryId'] as String,journalId:journal,title:attempt['title'] as String,
      body:attempt['body'] as String,eventAtMs:null,mood:'calm',tags:['Cinema'],favorite:true,spans:[]);
    await checkpoint();
    final w=await MetadataStorageWorker.open(path,key:key);worker=w;
    expect(await w.recoverEditorSave(),true);
    final saved=await w.entry(attempt['entryId'] as String);
    expect(saved['entry']['version'],1);expect(saved['revisions'],isEmpty);
  });
  test('competing page retains both evidence and original',()async{
    final s=MetadataFixtureStore(path:path,key:key);
    await s.createEntry(entryId:attempt['entryId'] as String,journalId:journal,title:'Competing',body:'Other',
      eventAtMs:null,mood:null,tags:[],favorite:false,spans:[]);
    await checkpoint();
    final w=await MetadataStorageWorker.open(path,key:key);worker=w;
    expect(await w.recoverEditorSave(),false);
    expect(w.recoveryPending,true);
    expect(await w.pendingEditorSave(),attempt);
    expect((await w.entry(attempt['entryId'] as String))['entry']['body'],'Other');
  });
}
