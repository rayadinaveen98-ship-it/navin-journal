import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

const vaultId='11111111111111111111111111111111';
const attachment='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const nextId='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
void main(){
  late Directory root,mediaDir;
  late String path,entry;
  late TestVaultKey key;
  late MediaVaultKeys keys;
  late EncryptedMediaStore media;
  MetadataStorageWorker? worker;
  Future<MetadataStorageWorker> open()=>MetadataStorageWorker.openMediaFixture(path,
    key:key,mediaRoot:mediaDir.path,vaultId:vaultId);
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-media-worker-');
    path=root.path+'/vault.db';key=TestVaultKey.random();
    final v=JournalVault.open(path,key:key,create:true);
    try{final journal=v.createJournal('Fictional journal');
      entry=v.createEntry(journalId:journal,title:'Page',body:'Original');
    }finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    await MetadataFixtureStore(path:path,key:key).attachMedia(id:attachment,entryId:entry,
      expectedVersion:1,name:'Legacy.wav',mime:'audio/wav',bytes:Uint8List.fromList([1,2,3]));
    final raw=Uint8List.fromList(List.generate(32,(i)=>int.parse(key.hex.substring(i*2,i*2+2),radix:16)));
    try{keys=await MediaVaultKeys.derive(raw,vaultId);}finally{raw.fillRange(0,raw.length,0);}
    mediaDir=await Directory(root.path+'/media').create();
    media=EncryptedMediaStore(root:mediaDir,keys:keys);
    await MediaCatalogMigration.prepareFixture(path:path,key:key,media:media);
  });
  tearDown(()async{
    await worker?.close();worker=null;keys.destroy();key.destroy();await root.delete(recursive:true);
  });
  test('schema4 worker edits and reopens; legacy archive and byte APIs blocked',()async{
    worker=await open();
    expect(await worker!.edit({'entryId':entry,'expectedVersion':1,
      'title':'Page','body':'తెలుగు updated','eventAtMs':null,'mood':'calm',
      'tags':['Memory'],'favorite':true,'spans':<Map<String,dynamic>>[]}),2);
    final result=await worker!.entry(entry);
    expect(result['entry']['body'],'తెలుగు updated');
    expect(result['attachments'].single['id'],attachment);
    expect(result['attachments'].single.containsKey('data'),isFalse);
    final recovery=RecoveryKey.random();
    try{await expectLater(worker!.exportV4(recovery),throwsA(isA<MetadataWorkerUnavailable>()));}
    finally{recovery.destroy();}
    await expectLater(worker!.readMedia(entry,attachment),throwsA(isA<MetadataWorkerUnavailable>()));
    expect(worker!.requiresReopen,isFalse);
    await worker!.close();worker=await open();
    expect((await worker!.entry(entry))['entry']['version'],2);
  });
  test('register verified file and retire exact record without deleting bytes',()async{
    var remaining=4;
    final m=await media.publish(identity:MediaBlobIdentity(entryId:entry,attachmentId:nextId,
      plaintextLength:4),name:'New.wav',mime:'audio/wav',read:(n)async{
        final count=n<remaining?n:remaining;remaining-=count;return Uint8List(count);
      });
    worker=await open();
    await worker!.attachPublishedFixture(m.toMap(),1);
    expect((await worker!.entry(entry))['attachments'],hasLength(2));
    await expectLater(worker!.removeMedia(entry,1,nextId,'wrong'),throwsA(isA<MetadataWorkerConflict>()));
    await worker!.removeMedia(entry,1,nextId,m.cipherSha256);
    expect((await worker!.entry(entry))['attachments'],hasLength(1));
    expect(await worker!.mediaInventoryFixture(),contains(nextId+'.njm'));
    await expectLater(worker!.attachPublishedFixture(m.toMap(),1),throwsA(isA<MetadataWorkerConflict>()));
  });
  test('bounded pull import and verified stream readback through isolate',()async{
    worker=await open();
    final length=ChunkedMediaCodec.chunkBytes*2+71;
    var offset=0,received=0;
    await worker!.importMediaFixture(id:nextId,entryId:entry,expectedVersion:1,
      name:'Stream.wav',mime:'audio/wav',length:length,read:(maximum)async{
        expect(maximum,inInclusiveRange(1,ChunkedMediaCodec.chunkBytes));
        final n=(length-offset)<maximum?length-offset:maximum;
        final bytes=Uint8List.fromList(List.generate(n,(i)=>(offset+i)%251));
        offset+=n;return bytes;
      });
    await worker!.streamMediaFixture(entry,nextId,(bytes)async{
      expect(bytes.length,lessThanOrEqualTo(ChunkedMediaCodec.chunkBytes));
      for(var i=0;i<bytes.length;i++){
        if(bytes[i]!=(received+i)%251)fail('readback mismatch');
      }
      received+=bytes.length;
    });
    expect(received,length);
    expect((await worker!.entry(entry))['attachments'],hasLength(2));
  });
  test('truncated stream does not register media and requires reopen',()async{
    worker=await open();
    var count=0;
    await expectLater(worker!.importMediaFixture(id:nextId,entryId:entry,expectedVersion:1,
      name:'Short.wav',mime:'audio/wav',length:4,read:(n)async{
        count++;return count==1?Uint8List(2):Uint8List(0);
      }),throwsA(isA<MetadataWorkerUnknownAcknowledgement>()));
    expect(worker!.requiresReopen,isTrue);
    await worker!.close();worker=await open();
    expect((await worker!.entry(entry))['attachments'],hasLength(1));
  });
  test('verified range reader supports seek and blocks catalog mutations',()async{
    worker=await open();
    final length=ChunkedMediaCodec.chunkBytes+37;
    var offset=0;
    await worker!.importMediaFixture(id:nextId,entryId:entry,expectedVersion:1,
      name:'Seek.wav',mime:'audio/wav',length:length,read:(maximum)async{
        final count=(length-offset)<maximum?length-offset:maximum;
        final bytes=Uint8List.fromList(List.generate(count,(i)=>(offset+i)%251));
        offset+=count;return bytes;
      });
    final info=await worker!.openMediaReaderFixture(entry,nextId);
    expect(info['length'],length);expect(worker!.busy,isTrue);
    await expectLater(worker!.catalog(),throwsA(isA<MetadataWorkerUnavailable>()));
    final start=ChunkedMediaCodec.chunkBytes-12;
    expect(await worker!.readMediaAtFixture(start,32),
      List.generate(32,(i)=>(start+i)%251));
    expect(await worker!.readMediaAtFixture(0,11),List.generate(11,(i)=>i));
    expect(await worker!.readMediaAtFixture(length,1),isEmpty);
    await worker!.closeMediaReaderFixture();
    expect(worker!.busy,isFalse);
    expect((await worker!.entry(entry))['attachments'],hasLength(2));
  });
  test('pinned reader rejects mutation after verification',()async{
    worker=await open();
    await worker!.openMediaReaderFixture(entry,attachment);
    final file=File(mediaDir.path+'/'+attachment+'.njm');
    final corrupted=await file.readAsBytes();
    corrupted[ChunkedMediaCodec.headerBytes+12]^=1;
    await file.writeAsBytes(corrupted,flush:true);
    await expectLater(worker!.readMediaAtFixture(0,1),throwsA(isA<MetadataWorkerUnknownAcknowledgement>()));
    expect(worker!.requiresReopen,isTrue);
    await worker!.close();worker=null;
  });
  test('page purge retires references atomically while encrypted files remain',()async{
    worker=await open();
    final version=await worker!.changeEntry({'entryId':entry,'expectedVersion':1,
      'operation':'trash','destinationJournalId':null});
    final deleted=(await worker!.entry(entry))['entry']['deletedAtMs'] as int;
    await worker!.purgePage(entry,version,deleted);
    expect((await worker!.catalog())['entries'],isEmpty);
    expect(await worker!.mediaInventoryFixture(),contains(attachment+'.njm'));
    await worker!.close();worker=null;
    final reopened=await MediaCatalogMigration.inspectFixture(path:path,key:key,media:media);
    expect(reopened.manifests,isEmpty);
  });
}
