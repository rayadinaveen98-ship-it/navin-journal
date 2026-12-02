import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/native_restore_publisher.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';

const first='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const second='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const retired='cccccccccccccccccccccccccccccccc';
const sourceId='11111111111111111111111111111111';
const destinationId='22222222222222222222222222222222';
Future<MediaVaultKeys> derive(TestVaultKey key,String id)async{
  final hex=key.hex;
  final raw=Uint8List.fromList(List.generate(32,(i)=>int.parse(hex.substring(i*2,i*2+2),radix:16)));
  try{return await MediaVaultKeys.derive(raw,id);}finally{raw.fillRange(0,raw.length,0);}
}
void main(){
  late Directory root;
  late String path,entry;
  late TestVaultKey key,destinationKey;
  late RecoveryKey recovery;
  late MediaVaultKeys keys,destinationKeys;
  late EncryptedMediaStore media;
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-v5-fixture-');
    path=root.path+'/source.db';key=TestVaultKey.random();destinationKey=TestVaultKey.random();
    recovery=RecoveryKey.random();keys=await derive(key,sourceId);
    destinationKeys=await derive(destinationKey,destinationId);
    final v=JournalVault.open(path,key:key,create:true);
    try{final j=v.createJournal('Fictional journal');entry=v.createEntry(journalId:j,
      title:'Page',body:'తెలుగు example');}finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    await MetadataFixtureStore(path:path,key:key).attachMedia(id:first,entryId:entry,
      expectedVersion:1,name:'Old.wav',mime:'audio/wav',bytes:Uint8List.fromList([7,8,9]));
    media=EncryptedMediaStore(root:await Directory(root.path+'/media').create(),keys:keys);
  });
  tearDown(()async{
    keys.destroy();destinationKeys.destroy();key.destroy();destinationKey.destroy();
    recovery.destroy();await root.delete(recursive:true);
  });
  Future<void> prepare()=>MediaCatalogMigration.prepareFixture(path:path,key:key,media:media);
  Future<void> add(String id,int length)async{
    var offset=0;
    await MetadataFixtureStore(path:path,key:key,mediaFixture:media).importMediaFixture(
      id:id,entryId:entry,expectedVersion:1,name:'Generated.wav',mime:'audio/wav',
      length:length,read:(n)async{
        final count=math.min(n,length-offset);
        final data=Uint8List.fromList(List.generate(count,(i)=>(offset+i)%251));
        offset+=count;return data;
      });
  }
  Future<File> export()async{
    final file=File(root.path+'/archive.njr');
    final handle=await file.open(mode:FileMode.write);
    try{await MediaArchiveFixtureStore.export(path:path,key:key,media:media,
      recoveryKey:recovery,write:(b)async{
        expect(b.length,lessThanOrEqualTo(ChunkedMediaCodec.chunkBytes));
        await handle.writeFrom(b);
      });await handle.flush();}
    finally{await handle.close();}
    return file;
  }
  Future<MediaRestoreCandidate> restore(File file,{void Function(String)? failAt})async{
    final handle=await file.open();
    try{return await MediaArchiveFixtureStore.prepareV5(privateParent:root,
      destinationKey:destinationKey,destinationVaultId:destinationId,
      recoveryKey:recovery,read:handle.read,injectFailure:failAt);}
    finally{await handle.close();}
  }
  test('multiple media including exact 50 MiB, retired identity, new key and text equivalence',()async{
    await prepare();
    await add(second,ChunkedMediaCodec.maxPlaintextBytes);
    await add(retired,3);
    final s=MetadataFixtureStore(path:path,key:key,mediaFixture:media);
    final before=await s.readProjection();
    final removed=(before['attachments'] as List).singleWhere((m)=>m['id']==retired);
    await s.removeMedia(entryId:entry,expectedVersion:1,id:retired,
      expectedDigest:removed['sha256'] as String);
    final candidate=await restore(await export());
    final target=EncryptedMediaStore(root:candidate.mediaDirectory,keys:destinationKeys);
    final result=await MediaCatalogMigration.inspectFixture(path:candidate.databasePath,
      key:destinationKey,media:target,includeRetired:true);
    expect(candidate.recordCount,3);
    expect(result.textMetadata['entries'],before['entries']);
    expect(result.manifests.where((m)=>m['retired']==true).single['attachmentId'],retired);
    expect(await target.inventory(),[first+'.njm',second+'.njm']);
    final row=result.manifests.singleWhere((m)=>m['attachmentId']==second);
    final reader=await target.openVerifiedReader(row);
    try{
      expect(reader.length,ChunkedMediaCodec.maxPlaintextBytes);
      final offset=reader.length-1024;
      expect(await reader.readAt(offset,1024),List.generate(1024,(i)=>(offset+i)%251));
    }finally{await reader.close();}
    expect(await media.inventory(),hasLength(3));
  },timeout:Timeout(Duration(minutes:12)));
  test('bad footer and precommit fault do not leave a published candidate',()async{
    await prepare();
    final file=await export();
    final bytes=await file.readAsBytes();bytes[bytes.length-1]^=1;
    await file.writeAsBytes(bytes,flush:true);
    await expectLater(restore(file),throwsA(isA<Exception>()));
    expect((await root.list().toList()).where((e)=>e.path.contains(MediaArchiveFixtureStore.candidatePrefix)),isEmpty);
    final good=await export();
    await expectLater(restore(good,failAt:(p){
      if(p=='before_v5_candidate_catalog_commit')throw StateError('fixture');
    }),throwsA(isA<Exception>()));
    expect((await root.list().toList()).where((e)=>e.path.contains(MediaArchiveFixtureStore.candidatePrefix)),isEmpty);
    expect((await MediaCatalogMigration.inspectFixture(path:path,key:key,media:media)).manifests,hasLength(1));
  });
  test('reserved candidate publication rejects active path and preserves uncertain target',()async{
    await prepare();
    final archive=await export(),candidate=await restore(archive);
    Future<Map<String,Object>> compare(Directory dir)async{
      final input=await archive.open();
      try{return await MediaArchiveFixtureStore.compareV5(candidate:dir,key:destinationKey,
        vaultId:destinationId,recoveryKey:recovery,read:input.read);}
      finally{await input.close();}
    }
    expect((await compare(candidate.directory))['attachments'],1);
    await MediaArchiveFixtureStore.checkpointCandidate(candidate.directory,destinationKey);
    const op='dddddddddddddddddddddddddddddddd';
    final target=Directory(root.path+'/.navin-v5-verified-'+op);
    final reservation=File(target.path+'.reservation');
    await reservation.writeAsString(op,flush:true);
    final publisher=NativeRestorePublisher();
    await expectLater(publisher.publishMediaCandidate(staging:candidate.directory,
      destination:Directory(root.path+'/consumer-vault-v1'),reservation:reservation),
      throwsA(isA<NativeRestorePublicationUnavailable>()));
    await expectLater(publisher.publishMediaCandidate(staging:candidate.directory,
      destination:target,reservation:reservation,injectFailure:(p){
        if(p=='after_v5_candidate_noreplace')throw StateError('fixture');
      }),throwsStateError);
    expect(await target.exists(),isTrue);
    expect(await reservation.exists(),isTrue);
    expect((await compare(target))['attachments'],1);
    expect(await Directory(root.path+'/consumer-vault-v1').exists(),isFalse);
  });
  test('authenticated legacy V4 restore migrates media and preserves original data',()async{
    final archive=await MetadataFixtureStore(path:path,key:key).exportV4(recovery);
    final candidate=await MediaArchiveFixtureStore.prepareLegacy(privateParent:root,
      destinationKey:destinationKey,destinationVaultId:destinationId,
      recoveryKey:recovery,archive:archive);
    final target=EncryptedMediaStore(root:candidate.mediaDirectory,keys:destinationKeys);
    final result=await MediaCatalogMigration.inspectFixture(path:candidate.databasePath,
      key:destinationKey,media:target);
    expect(result.manifests.single['attachmentId'],first);
    final reader=await target.openVerifiedReader(result.manifests.single);
    try{expect(await reader.readAt(0,3),[7,8,9]);}finally{await reader.close();}
    expect((await MetadataFixtureStore(path:path,key:key).read())['attachments'],hasLength(1));
  });
}
