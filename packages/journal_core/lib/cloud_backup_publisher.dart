/// R07-E3a: provider-neutral verified recovery-point publication protocol.
/// Fictional QA only. No HTTP, hosting, deletion, scheduling or live account.
/// The remote port MUST enforce atomic shared quota, ownership, epoch and
/// immutable reservation/part/readback/commit receipts. A mock is not proof.
library;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'cloud_object_codec.dart';
import 'cloud_operation_codec.dart';
import 'journal_vault.dart';

class BackupPublicationRejected implements Exception {
  const BackupPublicationRejected();
  @override String toString()=>'BackupPublicationRejected';
}

class BackupPart {
  const BackupPart._(this.file,this.index,this.length,this.digest);
  final String file,digest;
  final int index,length;
  Map<String,Object> toMap()=>{'file':file,'index':index,'length':length,'sha256':digest};
}
class BackupPoint {
  BackupPoint._(this.scope,this.id,this.archiveDigest,this.ledgerDigest,
    this.archiveLength,this.ledgerLength,List<BackupPart> parts,this.digest):parts=List.unmodifiable(parts);
  final CloudNamespace scope;
  final String id,archiveDigest,ledgerDigest,digest;
  final int archiveLength,ledgerLength;
  final List<BackupPart> parts;
  int get bytes=>archiveLength+ledgerLength;
  Map<String,Object> toMap()=>{'format':'NJR-BACKUP-POINT-1',...scope.toMap(),
    'point':id,'archiveDigest':archiveDigest,'archiveLength':archiveLength,
    'ledgerDigest':ledgerDigest,'ledgerLength':ledgerLength,
    'parts':parts.map((p)=>p.toMap()).toList()};
}
enum BackupRemoteState {absent,reserved,verified}
class BackupRemoteReceipt {
  const BackupRemoteReceipt({required this.scope,required this.pointId,
    required this.descriptorDigest,required this.state,required this.bytes});
  final CloudNamespace scope;
  final String pointId,descriptorDigest;
  final BackupRemoteState state;
  final int bytes;
  bool matches(BackupPoint p)=>scope.vaultId==p.scope.vaultId&&scope.epoch==p.scope.epoch&&
    pointId==p.id&&descriptorDigest==p.digest&&bytes==p.bytes;
}

/// Only authenticated server responses may populate this port. Reserve
/// serializes with sync storage charges, counts incomplete reservations,
/// rejects point ID reuse and quota overflow, and never deletes old points.
/// put is create-only/exact replay, read returns independent stored bytes.
/// commit atomically marks the exact reservation verified AFTER all parts
/// have server-side readback receipts. lookup is authoritative, not cached.
/// Missing/ambiguous replies throw; no fallback success.
abstract interface class BackupPublicationPort {
  Future<bool> isCurrent();
  Future<BackupRemoteReceipt> lookup(BackupPoint point);
  Future<void> reserve(BackupPoint point);
  Future<void> put(BackupPoint point,BackupPart part,Uint8List ciphertext);
  Future<Uint8List> read(BackupPoint point,BackupPart part);
  Future<void> commit(BackupPoint point);
}
enum BackupPublishResult {verified,uncertain}

class CloudBackupPublisher {
  CloudBackupPublisher(this.port);
  final BackupPublicationPort port;
  static const partBytes=4*1024*1024;
  static const quotaBytes=100*1024*1024;
  bool _busy=false;

  static Future<void> _fileCheck(File f,int length)async{
    if(await FileSystemEntity.type(f.path,followLinks:false)!=FileSystemEntityType.file||
      await f.length()!=length)throw const BackupPublicationRejected();
  }
  /// Verify the pair before generating the exact immutable part manifest.
  /// Whole-file digests must agree with authenticated pair receipt.
  /// Caller holds exclusive private spool lease throughout publication.
  static Future<BackupPoint> describe({required Directory spool,
    required CloudNamespace scope,required String pointId,required Uint8List recoverySecret})async{
    final verified=await CloudBackupFixture.verifyPair(spool:spool,scope:scope,
      pointId:pointId,recoverySecret:recoverySecret);
    final archive=verified['archive'] as Map;
    final al=archive['length'] as int,ll=verified['ledgerLength'] as int;
    final ad=archive['sha256'] as String,ld=verified['ledgerDigest'] as String;
    if(al<1||ll<29||al+ll>quotaBytes||!cloudDigestValid(ad)||!cloudDigestValid(ld)){
      throw const BackupPublicationRejected();
    }
    final parts=<BackupPart>[];
    for(final entry in [('journal.njr',al,ad),('cloud-ledger.enc',ll,ld)]){
      final file=File(spool.path+'/'+entry.$1);
      await _fileCheck(file,entry.$2);
      final input=await file.open();
      final hash=Sha256().newHashSink();
      var consumed=0,index=0;
      try{
        while(consumed<entry.$2){
          final remaining=entry.$2-consumed;
          final n=remaining<partBytes?remaining:partBytes;
          final bytes=await input.read(n);
          try{
            if(bytes.length!=n)throw const BackupPublicationRejected();
            hash.add(bytes);consumed+=n;
            parts.add(BackupPart._(entry.$1,index++,n,await cloudCipherDigest(bytes)));
          }finally{bytes.fillRange(0,bytes.length,0);}
        }
        if((await input.read(1)).isNotEmpty)throw const BackupPublicationRejected();
      }finally{hash.close();await input.close();}
      final digest=(await hash.hash()).bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
      if(digest!=entry.$3)throw const BackupPublicationRejected();
    }
    final draft=BackupPoint._(scope,pointId,ad,ld,al,ll,parts,'');
    final digest=await cloudCipherDigest(utf8.encode(jsonEncode(draft.toMap())));
    return BackupPoint._(scope,pointId,ad,ld,al,ll,parts,digest);
  }
  Future<void> _fence()async{
    if(!await port.isCurrent())throw const BackupPublicationRejected();
  }
  Future<BackupRemoteReceipt> _lookup(BackupPoint point)async{
    await _fence();final receipt=await port.lookup(point);await _fence();
    if(!receipt.matches(point))throw const BackupPublicationRejected();
    return receipt;
  }
  /// Explicit single attempt. Never reports success from commit response.
  /// No automatic retry or deletion, even if quota reservation fails.
  /// A later attempt reconciles the exact descriptor before sending bytes.
  Future<BackupPublishResult> publish({required Directory spool,
    required CloudNamespace scope,required String pointId,required Uint8List recoverySecret,
    BackupPoint? expectedPoint})async{
    if(_busy)throw const BackupPublicationRejected();
    _busy=true;
    final secret=Uint8List.fromList(recoverySecret);
    try{
      await _fence();
      final point=await describe(spool:spool,scope:scope,pointId:pointId,recoverySecret:secret);
      if(expectedPoint!=null&&(expectedPoint.id!=point.id||expectedPoint.digest!=point.digest||
        expectedPoint.scope.vaultId!=scope.vaultId||expectedPoint.scope.epoch!=scope.epoch||
        expectedPoint.bytes!=point.bytes))throw const BackupPublicationRejected();
      final before=await _lookup(point);
      if(before.state==BackupRemoteState.verified)return BackupPublishResult.verified;
      if(before.state==BackupRemoteState.absent){
        await _fence();await port.reserve(point);
        if((await _lookup(point)).state!=BackupRemoteState.reserved)throw const BackupPublicationRejected();
      }
      for(final part in point.parts){
        await _fence();
        final file=File(spool.path+'/'+part.file);
        await _fileCheck(file,part.file=='journal.njr'?point.archiveLength:point.ledgerLength);
        final input=await file.open();
        Uint8List? bytes,readback;
        try{
          await input.setPosition(part.index*partBytes);
          bytes=await input.read(part.length);
          if(bytes.length!=part.length||await cloudCipherDigest(bytes)!=part.digest){
            throw const BackupPublicationRejected();
          }
          await _fence();await port.put(point,part,bytes);
          await _fence();readback=await port.read(point,part);await _fence();
          if(readback.length!=part.length||await cloudCipherDigest(readback)!=part.digest){
            throw const BackupPublicationRejected();
          }
        }finally{
          bytes?.fillRange(0,bytes.length,0);readback?.fillRange(0,readback.length,0);
          await input.close();
        }
      }
      await _fence();
      try{await port.commit(point);}catch(_){/* unknown acknowledgement */}
      return (await _lookup(point)).state==BackupRemoteState.verified?
        BackupPublishResult.verified:BackupPublishResult.uncertain;
    }catch(_){return BackupPublishResult.uncertain;}
    finally{secret.fillRange(0,secret.length,0);_busy=false;}
  }
}

/// Retention advisory, not authorization to erase. All input rows must be
/// independently authenticated current-epoch VERIFIED points. Sequence
/// comes from server publication order, never wall-clock or local guesses.
class RetainedBackup {
  const RetainedBackup({required this.id,required this.sequence,required this.pinned});
  final String id;
  final int sequence;
  final bool pinned;
}
class BackupRetention {
  /// Keep newest verified point regardless of pin state, plus newest two
  /// automatic points and all pins (QA max one). No candidates are emitted
  /// until the new point itself appears in authoritative verified history.
  /// A backend must recheck this plan under its own serialized deletion fence.
  static List<String> candidates(List<RetainedBackup> verified,{required String newlyVerifiedId}){
    final rows=verified.toList();
    if(rows.any((r)=>r.sequence<1||!RegExp(r'^[a-f0-9]{32}$').hasMatch(r.id))||
      rows.map((r)=>r.id).toSet().length!=rows.length||
      rows.map((r)=>r.sequence).toSet().length!=rows.length||
      rows.where((r)=>r.pinned).length>1||
      !rows.any((r)=>r.id==newlyVerifiedId))throw const BackupPublicationRejected();
    rows.sort((a,b)=>b.sequence.compareTo(a.sequence));
    if(rows.first.id!=newlyVerifiedId)throw const BackupPublicationRejected();
    final keep={rows.first.id,...rows.where((r)=>r.pinned).map((r)=>r.id),
      ...rows.where((r)=>!r.pinned).take(2).map((r)=>r.id)};
    return List.unmodifiable(rows.where((r)=>!keep.contains(r.id)).map((r)=>r.id));
  }
}
