import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';

const attachment='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const nextId='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
void main(){
  late Directory root;
  late String path,entry;
  late TestVaultKey key;
  late MediaVaultKeys mediaKeys;
  late EncryptedMediaStore media;
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-media-catalog-');
    path=root.path+'/vault.db';
    key=TestVaultKey.random();
    final vault=JournalVault.open(path,key:key,create:true);
    try{
      final j=vault.createJournal('Fictional journal');
      entry=vault.createEntry(journalId:j,title:'Page',body:'తెలుగు example');
    }finally{vault.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    await MetadataFixtureStore(path:path,key:key).attachMedia(id:attachment,entryId:entry,
      expectedVersion:1,name:'Legacy.wav',mime:'audio/wav',bytes:Uint8List.fromList([1,2,3,4]));
    final directory=await Directory(root.path+'/media').create();
    mediaKeys=await MediaVaultKeys.derive(Uint8List.fromList(List.filled(32,7)),
      '11111111111111111111111111111111');
    media=EncryptedMediaStore(root:directory,keys:mediaKeys);
  });
  tearDown(()async{mediaKeys.destroy();key.destroy();await root.delete(recursive:true);});
  Future<void> prepare()=>MediaCatalogMigration.prepareFixture(path:path,key:key,media:media);
  Future<MediaCatalogInspection> inspect()=>MediaCatalogMigration.inspectFixture(path:path,key:key,media:media);
  test('migrate legacy attachment and preserve text; schema 3 fails closed',()async{
    final before=await MetadataFixtureStore(path:path,key:key).read();
    await prepare();
    final result=await inspect();
    expect(result.textMetadata['entries'],before['entries']);
    expect(result.textMetadata['attachments'],isEmpty);
    expect(result.manifests.single['attachmentId'],attachment);
    expect(result.manifests.single['name'],'Legacy.wav');
    expect(result.manifests.single['length'],4);
    await expectLater(MetadataFixtureStore(path:path,key:key).read(),throwsA(isA<JournalUnavailable>()));
  });
  test('precommit failure preserves legacy database and uncertain files',()async{
    await expectLater(MediaCatalogMigration.prepareFixture(path:path,key:key,media:media,
      injectFailure:(point){if(point=='before_media_catalog_commit')throw StateError('fixture');}),
      throwsStateError);
    expect((await MetadataFixtureStore(path:path,key:key).read())['attachments'],hasLength(1));
    expect(await media.inventory(),contains(attachment+'.njm'));
    await expectLater(prepare(),throwsA(isA<JournalUnavailable>()));
  });
  test('postcommit fault independently reopens migrated fixture',()async{
    await expectLater(MediaCatalogMigration.prepareFixture(path:path,key:key,media:media,
      injectFailure:(point){if(point=='after_media_catalog_commit')throw StateError('fixture');}),
      throwsStateError);
    expect((await inspect()).manifests,hasLength(1));
  });
  test('attach published record rejects stale version; verified CAS and no duplicate',()async{
    await prepare();
    var remaining=5;
    final manifest=await media.publish(identity:MediaBlobIdentity(entryId:entry,attachmentId:nextId,
      plaintextLength:5),name:'Next.wav',mime:'audio/wav',read:(n)async{
        final length=n<remaining?n:remaining;remaining-=length;return Uint8List(length);
      });
    Future<void> attach(int version)=>MediaCatalogMigration.attachPublishedFixture(path:path,key:key,
      media:media,record:manifest.toMap(),expectedVersion:version);
    await expectLater(attach(2),throwsA(isA<JournalConflict>()));
    expect((await inspect()).manifests,hasLength(1));
    await attach(1);
    expect((await inspect()).manifests,hasLength(2));
    await expectLater(attach(1),throwsA(isA<JournalConflict>()));
    expect(await media.inventory(),hasLength(2));
  });
}
