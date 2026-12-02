import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';
import 'package:navin_journal_core/cloud_inbound.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_operation_codec.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';

final ns=CloudNamespace('11111111111111111111111111111111',1);
final secret=Uint8List.fromList(List.filled(32,9));
const target='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const id2='cccccccccccccccccccccccccccccccc';
class Feed implements CloudFeedPort{
  Feed(this.op);
  final SealedCloudOperation op;
  @override Future<CloudFeedRow> next(CloudNamespace namespace,int after)async=>
    CloudFeedRow(head:1,sequence:1,operation:op);
}
void main(){
  late Directory root;
  late String path,entry;
  late TestVaultKey key;
  late MediaVaultKeys mediaKeys;
  late EncryptedMediaStore media;
  CloudVaultLocalCaptureFixture open({void Function(String)? fault})=>CloudVaultLocalCaptureFixture(
    path:path,key:key,media:media,namespace:ns,injectFailure:fault);
  Future<Map<String,dynamic>> inspect()=>CloudVaultPreparation.inspectFixture(path:path,key:key,media:media,vault:ns.vaultId,epoch:ns.epoch);
  Future<SealedCloudOperation> save({String operationId=id,int version=1,String mood='happy',void Function(String)? fault})=>
    open(fault:fault).save(operationId:operationId,target:target,expectedLocalVersion:version,
      title:'New',body:'తెలుగు new',eventAtMs:null,mood:mood,tags:['Cinema'],favorite:true,
      spans:[{'start':0,'end':2,'marks':['bold']}],recoverySecret:secret);
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-local-capture-');path=root.path+'/vault.db';
    key=TestVaultKey.random();
    final v=JournalVault.open(path,key:key,create:true);
    try{entry=v.createEntry(journalId:v.createJournal('Fixture'),title:'Old',body:'Old body');}finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    mediaKeys=await MediaVaultKeys.derive(Uint8List.fromList(List.filled(32,7)),ns.vaultId);
    media=EncryptedMediaStore(root:await Directory(root.path+'/media').create(),keys:mediaKeys);
    await MediaCatalogMigration.prepareFixture(path:path,key:key,media:media);
    await CloudVaultPreparation.prepareFixture(path:path,key:key,media:media,vault:ns.vaultId,epoch:1,targets:{target:entry});
  });
  tearDown(()async{mediaKeys.destroy();key.destroy();await root.delete(recursive:true);});
  test('local text, revision and exact encrypted capture commit together',()async{
    final op=await save();
    final reopened=await open().readCapture(id,secret);
    expect(reopened!.digest,op.digest);expect(reopened.bytes,op.bytes);
    final state=await inspect(),meta=state['metadata'] as Map;
    expect(meta['entries'][0]['body'],'తెలుగు new');
    expect(meta['revisions'][0]['body'],'Old body');
    expect(meta['annotations'][0]['favorite'],true);
    expect(state['mappings'][0]['local_version'],2);
    expect(state['mappings'][0]['remote_revision'],0);
    await expectLater(open().readCapture(id,Uint8List(32)),throwsA(isA<CloudOperationRejected>()));
  });
  test('failure before capture rolls back edit and ledger',()async{
    await expectLater(save(fault:(p){if(p=='after_local_edit_before_capture')throw StateError('fixture');}),throwsStateError);
    expect((await inspect())['metadata']['entries'][0]['body'],'Old body');
    expect(await open().readCapture(id,secret),isNull);
    expect((await save()).header.operationId,id);
  });
  test('lost ACK recovered by exact operation ID, no resealing',()async{
    await expectLater(save(fault:(p){if(p=='after_local_capture_commit')throw StateError('fixture');}),throwsStateError);
    final recovered=await open().readCapture(id,secret);
    expect(recovered,isNotNull);
    await expectLater(save(),throwsA(isA<CloudInboundRejected>()));
    expect((await open().readCapture(id,secret))!.digest,recovered!.digest);
  });
  test('second unresolved local edit and incoming echo both fail closed',()async{
    final op=await save();
    await expectLater(save(operationId:id2,version:2),throwsA(isA<CloudInboundRejected>()));
    final c=CloudInboundCoordinator(namespace:ns,feed:Feed(op),
      store:CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns),recoverySecret:secret);
    try{expect(await c.step(),CloudInboundResult.uncertain);}finally{c.close();}
    final state=await inspect();
    expect(state['metadata']['entries'][0]['version'],2);
    expect(state['checkpoint']['cursor'],0);
    expect((await open().readCapture(id,secret))!.digest,op.digest);
  });
  test('invalid metadata or stale local version leaves no capture',()async{
    await expectLater(save(version:2),throwsA(isA<CloudInboundRejected>()));
    await expectLater(save(mood:'invalid'),throwsA(isA<Exception>()));
    expect(await open().readCapture(id,secret),isNull);
    expect((await inspect())['metadata']['entries'][0]['version'],1);
  });
}
