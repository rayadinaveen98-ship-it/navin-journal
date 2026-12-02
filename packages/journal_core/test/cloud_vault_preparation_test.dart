import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';

const vaultId='11111111111111111111111111111111';
const target='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const attachment='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

void main(){
  late Directory root;
  late String path,entry,other;
  late TestVaultKey key;
  late MediaVaultKeys mediaKeys;
  late EncryptedMediaStore media;
  Future<void> prepare({Map<String,String>? targets,void Function(String)? fault})=>
    CloudVaultPreparation.prepareFixture(path:path,key:key,media:media,vault:vaultId,
      epoch:1,targets:targets??{target:entry},injectFailure:fault);
  Future<Map<String,dynamic>> inspect({int epoch=1})=>
    CloudVaultPreparation.inspectFixture(path:path,key:key,media:media,vault:vaultId,epoch:epoch);
  Future<MediaCatalogInspection> old()=>MediaCatalogMigration.inspectFixture(path:path,key:key,media:media);
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-cloud-vault-');path=root.path+'/vault.db';
    key=TestVaultKey.random();
    final vault=JournalVault.open(path,key:key,create:true);
    try{
      final j=vault.createJournal('Fictional journal');
      entry=vault.createEntry(journalId:j,title:'Page',body:'తెలుగు example');
      other=vault.createEntry(journalId:j,title:'Other',body:'Unmapped');
    }finally{vault.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    final store=MetadataFixtureStore(path:path,key:key);
    await store.editEntry(entryId:entry,expectedVersion:1,title:'Page',body:'తెలుగు revised',
      eventAtMs:null,mood:'calm',tags:['Cinema'],favorite:true,
      spans:[{'start':0,'end':2,'marks':['bold']}]);
    await store.attachMedia(id:attachment,entryId:entry,expectedVersion:2,
      name:'Fixture.wav',mime:'audio/wav',bytes:Uint8List.fromList([1,2,3,4]));
    mediaKeys=await MediaVaultKeys.derive(Uint8List.fromList(List.filled(32,7)),vaultId);
    media=EncryptedMediaStore(root:await Directory(root.path+'/media').create(),keys:mediaKeys);
    await MediaCatalogMigration.prepareFixture(path:path,key:key,media:media);
  });
  tearDown(()async{mediaKeys.destroy();key.destroy();await root.delete(recursive:true);});
  test('same database preparation preserves rich metadata, revisions and verified media',()async{
    final before=await old();
    await prepare();
    final after=await inspect();
    final metadata=Map<String,dynamic>.from(after['metadata'] as Map)..remove('exportedAtUtc');
    final original=Map<String,dynamic>.from(before.textMetadata)..remove('exportedAtUtc');
    expect(metadata,original);expect(after['media'],before.manifests);
    expect(after['checkpoint'],{'cursor':0,'head':0});
    final version=(original['entries'] as List).singleWhere((r)=>r['id']==entry)['version'];
    expect(after['mappings'],[{'target_id':target,'entry_id':entry,'local_version':version,'remote_revision':0}]);
    await expectLater(old(),throwsA(isA<JournalUnavailable>()));
    await expectLater(prepare(),throwsA(isA<JournalUnavailable>()));
    await expectLater(inspect(epoch:2),throwsA(isA<JournalUnavailable>()));
  });
  test('precommit fault leaves exact schema4 metadata and media readable',()async{
    final before=await old();
    await expectLater(prepare(fault:(p){if(p=='before_cloud_prepare_commit')throw StateError('fixture');}),
      throwsStateError);
    final after=await old();
    expect(after.textMetadata['entries'],before.textMetadata['entries']);
    expect(after.manifests,before.manifests);
    await prepare();expect((await inspect())['checkpoint'],{'cursor':0,'head':0});
  });
  test('postcommit unknown outcome independently reopens, never reprepare',()async{
    await expectLater(prepare(fault:(p){if(p=='after_cloud_prepare_commit')throw StateError('fixture');}),
      throwsStateError);
    expect((await inspect())['checkpoint'],{'cursor':0,'head':0});
    await expectLater(prepare(),throwsA(isA<JournalUnavailable>()));
  });
  test('local ID routing and nonexistent mapping rejected without schema changes',()async{
    await expectLater(prepare(targets:{other:entry}),throwsA(isA<JournalUnavailable>()));
    await expectLater(prepare(targets:{target:'cccccccccccccccccccccccccccccccc'}),throwsA(isA<JournalUnavailable>()));
    expect((await old()).textMetadata['entries'],hasLength(2));
  });
}
