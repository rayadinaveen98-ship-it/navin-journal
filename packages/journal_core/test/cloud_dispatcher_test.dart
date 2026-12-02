import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_operation_codec.dart';
import 'package:navin_journal_core/cloud_outbox.dart';
import 'package:navin_journal_core/cloud_dispatcher.dart';

final ns=CloudNamespace('11111111111111111111111111111111',1);
final secret=Uint8List.fromList(List.filled(32,9));
const id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',target='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

class FakePort implements CloudDispatchPort{
  int uploads=0,commits=0,lookups=0;
  bool failUpload=false,loseAck=false,offline=false,confirmed=true,wrongEpoch=false;
  int revision=3;
  Future<void>? waitUpload;
  @override Future<List<CloudObjectRef>> ensureObjects(SealedCloudOperation op)async{
    uploads++;
    if(waitUpload!=null)await waitUpload;
    if(failUpload)throw StateError('fixture');
    return op.header.objects;
  }
  @override Future<void> commit(SealedCloudOperation op)async{
    commits++;if(loseAck)throw StateError('fixture');
  }
  @override Future<CloudLookup> lookup(SealedCloudOperation op)async{
    lookups++;if(offline)throw StateError('fixture');
    return CloudLookup(operationId:op.header.operationId,digest:op.digest,
      vaultId:ns.vaultId,epoch:wrongEpoch?2:ns.epoch,targetId:target,
      revision:revision,confirmed:confirmed,sequence:confirmed?1:null);
  }
}

void main(){
  late Directory root;
  late CloudOutbox q;
  late SealedCloudOperation op;
  late FakePort port;
  late CloudDispatcher dispatcher;
  Future<CloudOutbox> reopen()=>CloudOutbox.open(root:root,namespace:ns,deviceDek:Uint8List(32));
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-dispatch-');
    q=await reopen();
    op=await CloudOperationCodec().seal(CloudOperationHeader(namespace:ns,
      operationId:id,targetId:target,expectedRevision:2,objects:[]),
      secret,Uint8List.fromList([1,2,3]));
    await q.enqueue(op,secret);port=FakePort();dispatcher=CloudDispatcher(q,port);
  });
  tearDown(()async{q.close();await root.delete(recursive:true);});
  test('lost commit ACK uses independent exact receipt without second commit',()async{
    port.loseAck=true;
    expect(await dispatcher.step(),CloudDispatchResult.verified);
    expect(port.commits,1);expect(port.lookups,1);
    expect(q.item(id)!.state,CloudQueueState.verified);
    expect(await dispatcher.step(),CloudDispatchResult.idle);
    expect(port.commits,1);
  });
  test('offline lookup preserves uncertain state across reopen',()async{
    port.offline=true;
    expect(await dispatcher.step(),CloudDispatchResult.uncertain);
    expect(q.item(id)!.state,CloudQueueState.reconcileRequired);
    q.close();q=await reopen();dispatcher=CloudDispatcher(q,port);
    expect(await dispatcher.step(),CloudDispatchResult.uncertain);
    expect(port.commits,1);
    port.offline=false;
    expect(await dispatcher.step(),CloudDispatchResult.verified);
    expect(port.commits,1);
  });
  test('authoritative absence defers bounded retry; no commit during reconciliation',()async{
    port.failUpload=true;port.confirmed=false;port.revision=2;
    for(var i=0;i<CloudOutbox.maxAttempts;i++){
      expect(await dispatcher.step(),CloudDispatchResult.uncertain);
      expect(await dispatcher.step(),i==CloudOutbox.maxAttempts-1?
        CloudDispatchResult.paused:CloudDispatchResult.retryDeferred);
    }
    expect(port.commits,0);expect(port.uploads,CloudOutbox.maxAttempts);
    expect(q.item(id)!.state,CloudQueueState.paused);
  });
  test('wrong epoch and lower revision never authorize retry',()async{
    port.wrongEpoch=true;
    expect(await dispatcher.step(),CloudDispatchResult.uncertain);
    port.wrongEpoch=false;port.confirmed=false;port.revision=1;
    expect(await dispatcher.step(),CloudDispatchResult.uncertain);
    expect(port.commits,1);expect(q.item(id)!.state,CloudQueueState.reconcileRequired);
  });
  test('higher revision with exact absence preserves conflict ciphertext',()async{
    port.confirmed=false;port.revision=4;
    expect(await dispatcher.step(),CloudDispatchResult.conflict);
    expect(q.item(id)!.operation.bytes,op.bytes);
    expect(q.item(id)!.remoteRevision,4);
    expect(await dispatcher.step(),CloudDispatchResult.idle);
    expect(port.commits,1);
  });
}
