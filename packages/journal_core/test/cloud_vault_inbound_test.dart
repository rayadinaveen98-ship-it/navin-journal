import 'dart:convert';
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
  late CloudFeedRow row;
  @override Future<CloudFeedRow> next(CloudNamespace namespace,int after)async=>row;
}
void main(){
  late Directory root;
  late String path,entry;
  late TestVaultKey key;
  late MediaVaultKeys mediaKeys;
  late EncryptedMediaStore media;
  late Feed feed;
  CloudVaultInboundFixture open({void Function(String)? fault})=>CloudVaultInboundFixture(
    path:path,key:key,media:media,namespace:ns,injectFailure:fault);
  Future<Map<String,dynamic>> inspect()=>CloudVaultPreparation.inspectFixture(path:path,key:key,media:media,vault:ns.vaultId,epoch:ns.epoch);
  Future<SealedCloudOperation> operation({String operationId=id,int base=0,String? digest,String mood='happy'})async{
    final hash=digest??await open().baseDigest(target);
    return CloudOperationCodec().seal(CloudOperationHeader(namespace:ns,operationId:operationId,
      targetId:target,expectedRevision:base,objects:[]),secret,Uint8List.fromList(utf8.encode(jsonEncode({
      'format':'NJR-RICH-EDIT-1','baseDigest':hash,'title':'Updated','body':'తెలుగు updated',
      'eventAtMs':null,'mood':mood,'tags':['Cinema'],'favorite':true,
      'spans':[{'start':0,'end':2,'marks':['bold']}]}))));
  }
  Future<CloudInboundResult> step({void Function(String)? fault})async{
    final c=CloudInboundCoordinator(namespace:ns,feed:feed,store:open(fault:fault),recoverySecret:secret);
    try{return await c.step();}finally{c.close();}
  }
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-rich-inbound-');path=root.path+'/vault.db';
    key=TestVaultKey.random();
    final v=JournalVault.open(path,key:key,create:true);
    try{entry=v.createEntry(journalId:v.createJournal('Fixture'),title:'Old',body:'Old body');}finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    mediaKeys=await MediaVaultKeys.derive(Uint8List.fromList(List.filled(32,7)),ns.vaultId);
    media=EncryptedMediaStore(root:await Directory(root.path+'/media').create(),keys:mediaKeys);
    await MediaCatalogMigration.prepareFixture(path:path,key:key,media:media);
    await CloudVaultPreparation.prepareFixture(path:path,key:key,media:media,vault:ns.vaultId,epoch:1,targets:{target:entry});
    feed=Feed();feed.row=CloudFeedRow(head:1,sequence:1,operation:await operation());
  });
  tearDown(()async{mediaKeys.destroy();key.destroy();await root.delete(recursive:true);});
  test('rich edit, history and sync receipt commit together and reopen',()async{
    expect(await step(),CloudInboundResult.applied);
    final state=await inspect(),meta=state['metadata'] as Map;
    expect(meta['entries'][0]['body'],'తెలుగు updated');
    expect(meta['revisions'][0]['body'],'Old body');
    expect(meta['annotations'][0]['favorite'],true);
    expect(meta['annotations'][0]['mood'],'happy');
    expect(state['checkpoint'],{'cursor':1,'head':1});
    expect((await open().readCheckpoint()).last!.digest,feed.row.operation!.digest);
  });
  test('wrong base fingerprint blocks without touching text or checkpoint',()async{
    feed.row=CloudFeedRow(head:1,sequence:1,operation:await operation(digest:List.filled(64,'0').join()));
    expect(await step(),CloudInboundResult.conflictBlocked);
    final state=await inspect();
    expect(state['metadata']['entries'][0]['body'],'Old body');
    expect(state['checkpoint']['cursor'],0);
    expect(await step(),CloudInboundResult.conflictBlocked);
  });
  test('precommit failure rolls back body and receipt; retry succeeds',()async{
    expect(await step(fault:(p){if(p=='after_rich_edit_before_receipt')throw StateError('fixture');}),CloudInboundResult.uncertain);
    expect((await inspect())['metadata']['entries'][0]['body'],'Old body');
    expect((await open().readCheckpoint()).cursor,0);
    expect(await step(),CloudInboundResult.applied);
  });
  test('lost acknowledgement independently confirms commit',()async{
    expect(await step(fault:(p){if(p=='after_rich_edit_commit')throw StateError('fixture');}),CloudInboundResult.applied);
    expect((await inspect())['metadata']['entries'][0]['version'],2);
  });
  test('invalid rich metadata rolls back; no cursor or revision advances',()async{
    feed.row=CloudFeedRow(head:1,sequence:1,operation:await operation(mood:'invalid'));
    expect(await step(),CloudInboundResult.uncertain);
    final state=await inspect();
    expect(state['metadata']['revisions'],isEmpty);
    expect(state['checkpoint']['cursor'],0);
  });
  test('old operation ID cannot replay after another committed edit',()async{
    expect(await step(),CloudInboundResult.applied);
    feed.row=CloudFeedRow(head:2,sequence:2,operation:await operation(operationId:id2,base:1));
    expect(await step(),CloudInboundResult.applied);
    feed.row=CloudFeedRow(head:3,sequence:3,operation:await operation(base:2));
    expect(await step(),CloudInboundResult.uncertain);
    expect((await open().readCheckpoint()).cursor,2);
  });
}
