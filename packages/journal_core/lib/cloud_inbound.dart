/// R07-D2: provider-neutral inbound feed coordinator, fictional QA only.
/// The host must serialize this with local writes, outbound dispatch and
/// account changes under its exclusive vault lease. No live transport here.
library;
import 'dart:typed_data';
import 'cloud_object_codec.dart';
import 'cloud_operation_codec.dart';

enum CloudInboundResult { idle, applied, ownEcho, conflictBlocked, uncertain }
enum CloudApplyKind { applied, ownEcho, conflictBlocked }

class CloudInboundRejected implements Exception {
  const CloudInboundRejected();
  @override String toString()=>'CloudInboundRejected';
}

/// A verified, account-bound feed response from the trusted server.
/// Sequence/head are server metadata, not authenticated by operation AEAD.
/// A malicious server could omit/reorder history; external anchors pending.
class CloudFeedRow {
  const CloudFeedRow({required this.head,required this.sequence,required this.operation});
  final int head,sequence;
  final SealedCloudOperation? operation;
}

abstract interface class CloudFeedPort {
  /// Transport validates enrollment, current identity, epoch, shape, and
  /// hard response bounds before constructing this result.
  Future<CloudFeedRow> next(CloudNamespace namespace,int after);
}

/// Retain the exact last receipt and observed high-water in the same
/// transaction as the applied mutation. Do not persist a cursor alone.
class CloudApplyReceipt {
  const CloudApplyReceipt({required this.sequence,required this.head,
    required this.operationId,required this.digest,required this.targetId,
    required this.revision,required this.kind});
  final int sequence,head,revision;
  final String operationId,digest,targetId;
  final CloudApplyKind kind;

  bool matches(CloudFeedRow row,SealedCloudOperation op)=>
    kind!=CloudApplyKind.conflictBlocked&&sequence==row.sequence&&head==row.head&&
    operationId==op.header.operationId&&digest==op.digest&&
    targetId==op.header.targetId&&revision==op.header.expectedRevision+1;
}

class CloudInboundCheckpoint {
  const CloudInboundCheckpoint({required this.namespace,required this.cursor,
    required this.highWater,required this.last});
  final CloudNamespace namespace;
  final int cursor,highWater;
  final CloudApplyReceipt? last;
  bool validFor(CloudNamespace expected){
    final receipt=last;
    return namespace.vaultId==expected.vaultId&&namespace.epoch==expected.epoch&&
      cursor>=0&&highWater>=cursor&&highWater<=4096&&
      (cursor==0?receipt==null&&highWater==0:
        receipt!=null&&receipt.sequence==cursor&&receipt.head==highWater&&
        receipt.kind!=CloudApplyKind.conflictBlocked&&
        receipt.revision>=1&&receipt.revision<=0x7fffffff&&
        _id(receipt.operationId)&&_id(receipt.targetId)&&cloudDigestValid(receipt.digest));
  }
  static bool _id(String value)=>value.length==32&&RegExp(r'^[a-f0-9]{32}$').hasMatch(value);
}

abstract interface class CloudInboundStore {
  /// Independent durable readback, not a cached in-memory cursor.
  Future<CloudInboundCheckpoint> readCheckpoint();

  /// Atomic compare-and-apply contract, NOT implemented by this coordinator.
  /// In a single transaction recheck checkpoint, account/epoch, target base,
  /// local dirty state, draft/outbox references and operation ID reuse.
  /// - Clean matching base: validate mutation schema, stage/verify all
  ///   authenticated objects into encrypted storage, apply and publish receipt.
  /// - Exact local echo: only with durable matching acknowledged operation
  ///   identity/digest and base; advance cursor without rewriting local data.
  /// - Dirty, conflicting or unsupported mutation: preserve all local data,
  ///   return conflictBlocked and do not advance the cursor.
  /// Never acknowledge a partial apply. Unknown outcomes require readback;
  /// no automatic second write in the same call. No plaintext persistence.
  /// The borrowed payload must not be retained after this Future completes.
  Future<CloudApplyKind> applyNext({required CloudInboundCheckpoint expected,
    required CloudFeedRow row,required SealedCloudOperation operation,
    required Uint8List payload});
}

class CloudInboundCoordinator {
  CloudInboundCoordinator({required this.namespace,required this.feed,
    required this.store,required Uint8List recoverySecret}):
    _secret=Uint8List.fromList(recoverySecret){
    if(recoverySecret.length!=32){
      _secret.fillRange(0,_secret.length,0);
      throw const CloudInboundRejected();
    }
  }
  final CloudNamespace namespace;
  final CloudFeedPort feed;
  final CloudInboundStore store;
  final Uint8List _secret;
  bool _busy=false,_closed=false;

  /// Exactly one feed item per explicit call; no hidden retry or scheduler.
  Future<CloudInboundResult> step()async{
    if(_busy||_closed)throw const CloudInboundRejected();
    _busy=true;
    Uint8List? payload;
    try{
      final before=await store.readCheckpoint();
      if(!before.validFor(namespace))return CloudInboundResult.uncertain;
      final row=await feed.next(namespace,before.cursor);
      if(row.head<before.highWater||row.head>4096||
        row.sequence<before.cursor||row.sequence>row.head){
        return CloudInboundResult.uncertain;
      }
      final op=row.operation;
      if(op==null){
        return row.head==before.cursor&&row.sequence==before.cursor?
          CloudInboundResult.idle:CloudInboundResult.uncertain;
      }
      if(row.sequence!=before.cursor+1||
        op.header.namespace.vaultId!=namespace.vaultId||
        op.header.namespace.epoch!=namespace.epoch||
        before.last?.operationId==op.header.operationId){
        return CloudInboundResult.uncertain;
      }
      // Authenticate the exact payload and every routing/object reference
      // before passing any clear bytes to the transaction port.
      final clear=await CloudOperationCodec().open(op,_secret,namespace);
      payload=clear;
      CloudApplyKind? result;
      try{
        result=await store.applyNext(expected:before,row:row,operation:op,payload:clear);
      }catch(_){/* uncertain local ACK: independent readback below */}
      final after=await store.readCheckpoint();
      if(!after.validFor(namespace))return CloudInboundResult.uncertain;
      if(result==CloudApplyKind.conflictBlocked){
        return _unchanged(before,after)?CloudInboundResult.conflictBlocked:
          CloudInboundResult.uncertain;
      }
      final receipt=after.last;
      if(receipt==null||after.cursor!=row.sequence||after.highWater!=row.head||
        !receipt.matches(row,op)||(result!=null&&result!=receipt.kind)){
        return CloudInboundResult.uncertain;
      }
      return receipt.kind==CloudApplyKind.ownEcho?
        CloudInboundResult.ownEcho:CloudInboundResult.applied;
    }catch(_){return CloudInboundResult.uncertain;}
    finally{payload?.fillRange(0,payload.length,0);_busy=false;}
  }

  bool _unchanged(CloudInboundCheckpoint a,CloudInboundCheckpoint b){
    if(a.cursor!=b.cursor||a.highWater!=b.highWater)return false;
    final x=a.last,y=b.last;
    if(x==null||y==null)return x==null&&y==null;
    return x.sequence==y.sequence&&x.head==y.head&&x.operationId==y.operationId&&
      x.digest==y.digest&&x.targetId==y.targetId&&x.revision==y.revision&&x.kind==y.kind;
  }

  void close(){
    if(_busy)throw const CloudInboundRejected();
    if(_closed)return;
    _closed=true;_secret.fillRange(0,_secret.length,0);
  }
}
