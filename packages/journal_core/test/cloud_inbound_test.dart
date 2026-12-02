import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_operation_codec.dart';
import 'package:navin_journal_core/cloud_inbound.dart';

final ns=CloudNamespace('11111111111111111111111111111111',1);
final secret=Uint8List.fromList(List.filled(32,9));
const id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',target='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
Future<SealedCloudOperation> operation({String operationId=id,int base=0,Uint8List? key,
  CloudNamespace? scope})=>CloudOperationCodec().seal(
    CloudOperationHeader(namespace:scope??ns,operationId:operationId,
      targetId:target,expectedRevision:base,objects:[]),key??secret,Uint8List.fromList([1,2,3]));

class FakeFeed implements CloudFeedPort{
  late CloudFeedRow row;
  int calls=0;
  @override Future<CloudFeedRow> next(CloudNamespace namespace,int after)async{
    calls++;return row;
  }
}

/// In-memory test double, not an encrypted durable store or crash proof.
class FakeStore implements CloudInboundStore{
  CloudInboundCheckpoint checkpoint=CloudInboundCheckpoint(namespace:ns,cursor:0,highWater:0,last:null);
  int calls=0,writes=0;
  bool dirty=false,loseAck=false,skipCommit=false,wrongReceipt=false,echo=false;
  Uint8List? borrowed;
  @override Future<CloudInboundCheckpoint> readCheckpoint()async=>checkpoint;
  @override Future<CloudApplyKind> applyNext({required CloudInboundCheckpoint expected,
    required CloudFeedRow row,required SealedCloudOperation operation,required Uint8List payload})async{
    calls++;borrowed=payload;
    expect(payload,[1,2,3]);
    if(dirty)return CloudApplyKind.conflictBlocked;
    final kind=echo?CloudApplyKind.ownEcho:CloudApplyKind.applied;
    if(skipCommit)return kind;
    if(!echo)writes++;
    checkpoint=CloudInboundCheckpoint(namespace:ns,cursor:row.sequence,highWater:row.head,
      last:CloudApplyReceipt(sequence:row.sequence,head:row.head,
        operationId:operation.header.operationId,
        digest:wrongReceipt?List.filled(64,'0').join():operation.digest,
        targetId:operation.header.targetId,revision:operation.header.expectedRevision+1,kind:kind));
    if(loseAck)throw StateError('fixture');
    return kind;
  }
}

void main(){
  late FakeFeed feed;
  late FakeStore store;
  late CloudInboundCoordinator engine;
  late SealedCloudOperation op;
  setUp(()async{
    feed=FakeFeed();store=FakeStore();op=await operation();
    feed.row=CloudFeedRow(head:1,sequence:1,operation:op);
    engine=CloudInboundCoordinator(namespace:ns,feed:feed,store:store,recoverySecret:secret);
  });
  tearDown(()=>engine.close());
  test('ordered authenticated apply with exact receipt; borrowed payload wiped',()async{
    expect(await engine.step(),CloudInboundResult.applied);
    expect(store.checkpoint.cursor,1);expect(store.writes,1);
    expect(store.borrowed,[0,0,0]);
    feed.row=const CloudFeedRow(head:1,sequence:1,operation:null);
    expect(await engine.step(),CloudInboundResult.idle);
    expect(store.calls,1);
  });
  test('gap, foreign epoch and wrong key never invoke transaction',()async{
    feed.row=CloudFeedRow(head:2,sequence:2,operation:op);
    expect(await engine.step(),CloudInboundResult.uncertain);
    feed.row=CloudFeedRow(head:1,sequence:1,operation:await operation(scope:CloudNamespace(ns.vaultId,2)));
    expect(await engine.step(),CloudInboundResult.uncertain);
    feed.row=CloudFeedRow(head:1,sequence:1,operation:await operation(key:Uint8List(32)));
    expect(await engine.step(),CloudInboundResult.uncertain);
    expect(store.calls,0);expect(store.checkpoint.cursor,0);
  });
  test('dirty target blocks cursor and preserves local data',()async{
    store.dirty=true;
    expect(await engine.step(),CloudInboundResult.conflictBlocked);
    expect(store.checkpoint.cursor,0);expect(store.writes,0);
    expect(store.borrowed,[0,0,0]);
  });
  test('lost local ACK verifies exact receipt without second write',()async{
    store.loseAck=true;
    expect(await engine.step(),CloudInboundResult.applied);
    expect(store.writes,1);
    feed.row=const CloudFeedRow(head:1,sequence:1,operation:null);
    expect(await engine.step(),CloudInboundResult.idle);
    expect(store.calls,1);
  });
  test('false success or mismatched receipt is not acknowledged',()async{
    store.skipCommit=true;
    expect(await engine.step(),CloudInboundResult.uncertain);
    expect(store.checkpoint.cursor,0);
    store.skipCommit=false;store.wrongReceipt=true;
    expect(await engine.step(),CloudInboundResult.uncertain);
  });
  test('exact own echo does not rewrite; known head rollback and duplicate rejected',()async{
    store.echo=true;
    feed.row=CloudFeedRow(head:3,sequence:1,operation:op);
    expect(await engine.step(),CloudInboundResult.ownEcho);
    expect(store.writes,0);expect(store.checkpoint.highWater,3);
    feed.row=const CloudFeedRow(head:1,sequence:1,operation:null);
    expect(await engine.step(),CloudInboundResult.uncertain);
    feed.row=CloudFeedRow(head:3,sequence:2,operation:op);
    expect(await engine.step(),CloudInboundResult.uncertain);
    expect(store.calls,1);
  });
}
