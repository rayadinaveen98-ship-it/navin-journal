import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_core/cloud_inbound.dart';
import 'package:navin_journal_core/cloud_inbox_fixture.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_operation_codec.dart';

final ns=CloudNamespace('11111111111111111111111111111111',1);
final secret=Uint8List.fromList(List.filled(32,9));
const id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',target='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const id2='cccccccccccccccccccccccccccccccc';
const body='Fictional Telugu తెలుగు diary fixture';
Future<SealedCloudOperation> op({String operationId=id,int base=0,String text=body,
  String format='NJR-FIXTURE-TEXT-1'})=>CloudOperationCodec().seal(
    CloudOperationHeader(namespace:ns,operationId:operationId,targetId:target,
      expectedRevision:base,objects:[]),secret,
      Uint8List.fromList(utf8.encode(jsonEncode({'format':format,'body':text}))));

class Feed implements CloudFeedPort{
  late CloudFeedRow row;
  @override Future<CloudFeedRow> next(CloudNamespace namespace,int after)async=>row;
}

void main(){
  late Directory root;
  late TestVaultKey key;
  late CloudInboxFixture store;
  late Feed feed;
  CloudInboxFixture open({void Function(String)? fault})=>CloudInboxFixture(
    path:root.path+'/inbox.db',namespace:ns,key:key,injectFailure:fault);
  Future<CloudInboundResult> step(CloudInboxFixture inbox)async{
    final c=CloudInboundCoordinator(namespace:ns,feed:feed,store:inbox,recoverySecret:secret);
    try{return await c.step();}finally{c.close();}
  }
  setUp(()async{
    root=Directory.systemTemp.createTempSync('nj-inbox-');key=TestVaultKey.random();
    store=open();store.create();feed=Feed();
    feed.row=CloudFeedRow(head:1,sequence:1,operation:await op());
  });
  tearDown((){key.destroy();root.deleteSync(recursive:true);});
  test('encrypted fixture independently reopens exact body and receipt',()async{
    expect(await step(store),CloudInboundResult.applied);
    final reopened=open();
    expect(reopened.inspectTarget(target),{'revision':1,'body':body,'draft':null});
    expect((await reopened.readCheckpoint()).cursor,1);
    expect((await reopened.readCheckpoint()).last!.digest,feed.row.operation!.digest);
    final raw=File(store.path).readAsBytesSync();
    expect(latin1.decode(raw).contains('SQLite format 3'),isFalse);
    expect(latin1.decode(raw).contains('Fictional Telugu'),isFalse);
    expect(()=>store.create(),throwsA(isA<FileSystemException>()));
    final wrong=TestVaultKey.random();
    try{
      final other=CloudInboxFixture(path:store.path,namespace:ns,key:wrong);
      await expectLater(other.readCheckpoint(),throwsA(isA<CloudInboundRejected>()));
    }finally{wrong.destroy();}
  });
  test('fault before receipt rolls back target and cursor; retry safe',()async{
    final fault=open(fault:(p){if(p=='after_target_before_receipt')throw StateError('fixture');});
    expect(await step(fault),CloudInboundResult.uncertain);
    expect(open().inspectTarget(target),isNull);
    expect((await open().readCheckpoint()).cursor,0);
    expect(await step(store),CloudInboundResult.applied);
  });
  test('lost post-commit acknowledgement reconciles through independent reopen',()async{
    final fault=open(fault:(p){if(p=='after_inbox_commit')throw StateError('fixture');});
    expect(await step(fault),CloudInboundResult.applied);
    expect(open().inspectTarget(target)!['revision'],1);
    expect((await open().readCheckpoint()).cursor,1);
  });
  test('dirty local draft and remote ciphertext survive conflict and reopen',()async{
    expect(await step(store),CloudInboundResult.applied);
    store.markDraft(target,'Local unsaved text');
    final incoming=await op(operationId:id2,base:1,text:'Remote text');
    feed.row=CloudFeedRow(head:2,sequence:2,operation:incoming);
    expect(await step(store),CloudInboundResult.conflictBlocked);
    expect(open().inspectTarget(target),{'revision':1,'body':body,'draft':'Local unsaved text'});
    expect(open().blockedDigest(),incoming.digest);
    expect((await open().readCheckpoint()).cursor,1);
    expect(await step(open()),CloudInboundResult.conflictBlocked);
    feed.row=CloudFeedRow(head:2,sequence:2,operation:await op(operationId:id2,base:1,text:'Changed remote'));
    expect(await step(open()),CloudInboundResult.uncertain);
    expect(open().blockedDigest(),incoming.digest);
  });
  test('all prior operation IDs reject replay, not merely latest receipt',()async{
    expect(await step(store),CloudInboundResult.applied);
    feed.row=CloudFeedRow(head:2,sequence:2,operation:await op(operationId:id2,base:1,text:'Second'));
    expect(await step(store),CloudInboundResult.applied);
    feed.row=CloudFeedRow(head:3,sequence:3,operation:await op(base:2,text:'Replay'));
    expect(await step(store),CloudInboundResult.uncertain);
    expect(open().inspectTarget(target)!['body'],'Second');
    expect((await open().readCheckpoint()).cursor,2);
  });
  test('unsupported mutation retained without creating a target',()async{
    feed.row=CloudFeedRow(head:1,sequence:1,operation:await op(format:'unknown'));
    expect(await step(store),CloudInboundResult.conflictBlocked);
    expect(open().inspectTarget(target),isNull);
    expect(open().blockedDigest(),feed.row.operation!.digest);
    expect((await open().readCheckpoint()).cursor,0);
  });
}
