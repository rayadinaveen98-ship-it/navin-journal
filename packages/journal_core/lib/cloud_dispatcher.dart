/// R07-D1 outbound sync fixture. No HTTP, scheduling, live account or
/// journal mutation integration. Caller owns the exclusive vault/outbox lease.
library;
import 'cloud_object_codec.dart';
import 'cloud_operation_codec.dart';
import 'cloud_outbox.dart';

enum CloudDispatchResult { idle, verified, retryDeferred, conflict, paused, uncertain }

/// A transport must obtain these fields from the authenticated, revocation-
/// checked lookup of the exact request, not construct them from a cached
/// revision, HTTP error, commit response or local clock.
class CloudLookup {
  const CloudLookup({required this.operationId,required this.digest,
    required this.vaultId,required this.epoch,required this.targetId,
    required this.revision,required this.confirmed,this.sequence});
  final String operationId,digest,vaultId,targetId;
  final int epoch,revision;
  final bool confirmed;
  final int? sequence;
  bool matches(SealedCloudOperation op){
    final h=op.header;
    return operationId==h.operationId&&digest==op.digest&&
      vaultId==h.namespace.vaultId&&epoch==h.namespace.epoch&&
      targetId==h.targetId&&revision>=0&&revision<=0x7fffffff&&
      (confirmed?revision==h.expectedRevision+1&&sequence!=null&&
        sequence!>=1&&sequence!<=4096:sequence==null);
  }
}

/// Scoped to one explicitly enrolled account and namespace. The production
/// adapter must reject identity changes and enforce request/time/byte limits.
/// Objects are immutable; returned refs require server finalize/readback
/// evidence. Missing or unknown results throw, never report success.
abstract interface class CloudDispatchPort {
  Future<List<CloudObjectRef>> ensureObjects(SealedCloudOperation operation);
  Future<void> commit(SealedCloudOperation operation);
  Future<CloudLookup> lookup(SealedCloudOperation operation);
}

/// One operation per explicit call. No internal retries or background work.
/// Reconciliation is prioritized; a network failure never deletes data or
/// resets the base revision. All transitions use the existing durable queue.
class CloudDispatcher {
  CloudDispatcher(this.outbox,this.port);
  final CloudOutbox outbox;
  final CloudDispatchPort port;
  bool _busy=false;

  Future<CloudDispatchResult> step() async {
    if(_busy)throw const CloudQueueRejected();
    _busy=true;
    try{
      final rows=outbox.items;
      // In-flight states are only allowed within this dispatcher call.
      // A reopened queue normalizes them to reconcileRequired.
      if(rows.any((r)=>r.state==CloudQueueState.uploading||
        r.state==CloudQueueState.commitPending))throw const CloudQueueRejected();
      CloudQueueItem? selected;
      for(final state in [CloudQueueState.reconcileRequired,CloudQueueState.queued]){
        for(final row in rows){
          if(row.state==state){selected=row;break;}
        }
        if(selected!=null)break;
      }
      if(selected==null)return CloudDispatchResult.idle;
      final op=selected.operation,id=op.header.operationId;
      if(selected.state==CloudQueueState.reconcileRequired){
        return await _reconcile(op);
      }
      await outbox.beginUpload(id);
      List<CloudObjectRef>? refs;
      try{
        refs=await port.ensureObjects(op);
      }catch(_){
        await outbox.markUnknown(id);
        return CloudDispatchResult.uncertain;
      }
      if(!_sameRefs(op.header.objects,refs)){
        await outbox.markUnknown(id);
        return CloudDispatchResult.uncertain;
      }
      await outbox.objectsVerified(id);
      // Even a successful commit response is not final evidence. An
      // exception may mean the commit succeeded but its ACK was lost.
      try{await port.commit(op);}catch(_){/* resolve by independent lookup */}
      await outbox.markUnknown(id);
      return await _reconcile(op);
    }finally{_busy=false;}
  }

  bool _sameRefs(List<CloudObjectRef> a,List<CloudObjectRef> b){
    if(a.length!=b.length)return false;
    for(var i=0;i<a.length;i++){
      if(a[i].objectId!=b[i].objectId||
        a[i].manifestLength!=b[i].manifestLength||
        a[i].manifestDigest!=b[i].manifestDigest)return false;
    }
    return true;
  }

  Future<CloudDispatchResult> _reconcile(SealedCloudOperation op)async{
    CloudLookup result;
    try{result=await port.lookup(op);}catch(_){return CloudDispatchResult.uncertain;}
    if(!result.matches(op))return CloudDispatchResult.uncertain;
    final h=op.header;
    if(result.confirmed){
      await outbox.confirm(CloudCommitEvidence(operationId:result.operationId,
        digest:result.digest,vaultId:result.vaultId,epoch:result.epoch,
        targetId:result.targetId,remoteRevision:result.revision));
      return CloudDispatchResult.verified;
    }
    if(result.revision>h.expectedRevision){
      await outbox.conflict(h.operationId,epoch:result.epoch,
        observedRevision:result.revision);
      return CloudDispatchResult.conflict;
    }
    // A lower revision is inconsistent (rollback or wrong server); never
    // authorize retry or drop the pending operation.
    if(result.revision!=h.expectedRevision)return CloudDispatchResult.uncertain;
    await outbox.reconcileAbsent(h.operationId,epoch:result.epoch,
      observedRevision:result.revision);
    return outbox.item(h.operationId)!.state==CloudQueueState.paused?
      CloudDispatchResult.paused:CloudDispatchResult.retryDeferred;
  }
}
