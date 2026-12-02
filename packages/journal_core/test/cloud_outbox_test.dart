import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_operation_codec.dart';
import 'package:navin_journal_core/cloud_outbox.dart';

final ns=CloudNamespace('11111111111111111111111111111111',1);
final secret=Uint8List.fromList(List.filled(32,9));
final dek=Uint8List.fromList(List.filled(32,7));
const id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',target='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
Future<SealedCloudOperation> operation({String operationId=id,int base=2})=>
  CloudOperationCodec().seal(CloudOperationHeader(namespace:ns,operationId:operationId,
    targetId:target,expectedRevision:base,objects:[]),secret,Uint8List.fromList([1,2,3,4]));
CloudCommitEvidence evidence(SealedCloudOperation op,{String? digest,int revision=3})=>
  CloudCommitEvidence(operationId:op.header.operationId,digest:digest??op.digest,
    vaultId:ns.vaultId,epoch:ns.epoch,targetId:target,remoteRevision:revision);

void main(){
  late Directory root;
  CloudOutbox? q;
  Future<CloudOutbox> open()=>CloudOutbox.open(root:root,namespace:ns,deviceDek:dek);
  setUp(()async{root=await Directory.systemTemp.createTemp('nj-outbox-');q=await open();});
  tearDown(()async{q?.close();await root.delete(recursive:true);});
  test('operation routing metadata and epoch authenticated; exact bytes retained',()async{
    final op=await operation();
    final round=await CloudOperationCodec().parse(op.toMap());
    expect(round.bytes,op.bytes);
    expect(await CloudOperationCodec().open(round,secret,ns),[1,2,3,4]);
    await expectLater(CloudOperationCodec().open(round,Uint8List(32),ns),throwsA(isA<CloudOperationRejected>()));
    await expectLater(CloudOperationCodec().open(round,secret,CloudNamespace(ns.vaultId,2)),throwsA(isA<CloudOperationRejected>()));
    final altered=op.toMap();
    altered['header']={...op.header.toMap(),'base':3};
    await expectLater(CloudOperationCodec().parse(altered),throwsA(isA<CloudOperationRejected>()));
  });
  test('crash during commit requires reconciliation; exact matching receipt confirms',()async{
    final op=await operation();await q!.enqueue(op,secret);
    await q!.beginUpload(id);await q!.objectsVerified(id);
    q!.close();q=await open();
    expect(q!.item(id)!.state,CloudQueueState.reconcileRequired);
    expect(q!.item(id)!.operation.bytes,op.bytes);
    await expectLater(q!.beginUpload(id),throwsA(isA<CloudQueueRejected>()));
    await expectLater(q!.confirm(evidence(op,digest:List.filled(64,'0').join())),throwsA(isA<CloudQueueRejected>()));
    await q!.confirm(evidence(op));
    q!.close();q=await open();
    expect(q!.item(id)!.state,CloudQueueState.verified);
    expect(q!.item(id)!.remoteRevision,3);
  });
  test('only same epoch and unchanged revision allow retry; capped attempts',()async{
    final op=await operation();await q!.enqueue(op,secret);
    for(var i=0;i<CloudOutbox.maxAttempts;i++){
      await q!.beginUpload(id);await q!.markUnknown(id);
      await expectLater(q!.reconcileAbsent(id,epoch:2,observedRevision:2),throwsA(isA<CloudQueueRejected>()));
      await expectLater(q!.reconcileAbsent(id,epoch:1,observedRevision:3),throwsA(isA<CloudQueueRejected>()));
      await q!.reconcileAbsent(id,epoch:1,observedRevision:2);
    }
    expect(q!.item(id)!.state,CloudQueueState.paused);
    expect(q!.item(id)!.attempts,CloudOutbox.maxAttempts);
    await expectLater(q!.beginUpload(id),throwsA(isA<CloudQueueRejected>()));
  });
  test('duplicate operation and unresolved same-target mutation blocked; conflict retained',()async{
    final op=await operation();await q!.enqueue(op,secret);
    await expectLater(q!.enqueue(op,secret),throwsA(isA<CloudQueueRejected>()));
    await expectLater(q!.enqueue(await operation(operationId:'cccccccccccccccccccccccccccccccc'),secret),
      throwsA(isA<CloudQueueRejected>()));
    await q!.beginUpload(id);await q!.objectsVerified(id);
    await q!.conflict(id,epoch:1,observedRevision:4);
    q!.close();q=await open();
    expect(q!.item(id)!.state,CloudQueueState.conflict);
    expect(q!.item(id)!.operation.digest,op.digest);
  });
  test('post-rename uncertainty poisons live queue; reopen reconstructs published event',()async{
    await q!.enqueue(await operation(),secret);await q!.beginUpload(id);
    await expectLater(q!.markUnknown(id,injectFailure:(p){
      if(p=='after_media_noreplace')throw StateError('fixture');
    }),throwsA(isA<CloudQueueRejected>()));
    expect(q!.requiresReopen,isTrue);
    q!.close();q=await open();
    expect(q!.item(id)!.state,CloudQueueState.reconcileRequired);
  });
  test('tampered event or incomplete stage blocks reopen',()async{
    await q!.enqueue(await operation(),secret);q!.close();q=null;
    final file=File(root.path+'/event-00000001.enc');
    final bytes=await file.readAsBytes(),bad=Uint8List.fromList(bytes);bad[13]^=1;
    await file.writeAsBytes(bad,flush:true);
    await expectLater(open(),throwsA(isA<CloudQueueRejected>()));
    await file.writeAsBytes(bytes,flush:true);
    await File(root.path+'/event-00000002.enc.stage').create();
    await expectLater(open(),throwsA(isA<CloudQueueRejected>()));
  });
}
