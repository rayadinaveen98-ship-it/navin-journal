/// R07-E4b: explicit foreground QA backup execution. No timer or app hook.
/// The caller owns exclusive source, schedule and spool leases, and must
/// destroy the recovery root on lock. Never construct the gate from UI flags.
library;
import 'dart:io';
import 'dart:typed_data';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'cloud_backup_publisher.dart';
import 'cloud_backup_schedule.dart';
import 'cloud_host_gate.dart';
import 'cloud_object_codec.dart';
import 'encrypted_media_store.dart';
import 'journal_vault.dart';
import 'native_restore_publisher.dart';

enum BackupExecutionResult {disabled,notDue,deferred,verified,needsReconciliation,uncertain,busy}
class BackupNetwork {
  const BackupNetwork({required this.online,required this.wifi});
  final bool online,wifi;
}
typedef BackupNetworkProbe=Future<BackupNetwork> Function();

/// Scope, host generation and network policy are fenced independently of
/// the native transport lease. In-flight calls can be uncertain; never
/// infer absence from a lost acknowledgement.
class _FencedPort implements BackupPublicationPort {
  _FencedPort(this.inner,this.allowed);
  final BackupPublicationPort inner;
  final Future<bool> Function() allowed;
  @override Future<bool> isCurrent()async{
    try{return await allowed()&&await inner.isCurrent()&&await allowed();}
    catch(_){return false;}
  }
  Future<T> _call<T>(Future<T> Function() work)async{
    if(!await isCurrent())throw const BackupPublicationRejected();
    final result=await work();
    if(!await isCurrent()){
      if(result is Uint8List)result.fillRange(0,result.length,0);
      throw const BackupPublicationRejected();
    }
    return result;
  }
  @override Future<BackupRemoteReceipt> lookup(BackupPoint p)=>_call(()=>inner.lookup(p));
  @override Future<void> reserve(BackupPoint p)=>_call(()=>inner.reserve(p));
  @override Future<void> put(BackupPoint p,BackupPart part,Uint8List bytes)=>_call(()=>inner.put(p,part,bytes));
  @override Future<Uint8List> read(BackupPoint p,BackupPart part)=>_call(()=>inner.read(p,part));
  @override Future<void> commit(BackupPoint p)=>_call(()=>inner.commit(p));
}

/// Fixed private spool inventory. Untracked or partially exported spools
/// block automatic work rather than being silently adopted or removed.
/// The most recent verified local spool may be removed ONLY after exact
/// durable confirmation and explicit reconciliation in a later cleanup gate.
class CloudBackupExecution {
  CloudBackupExecution({required this.schedule,required this.host,required this.port,
    required this.network,required this.spoolRoot,required this.path,required this.key,
    required this.media,DateTime Function()? clock}):clock=clock??DateTime.now;
  final BackupScheduleStore schedule;
  final CloudHostGate host;
  final BackupPublicationPort port;
  final BackupNetworkProbe network;
  final Directory spoolRoot;
  final String path;
  final TestVaultKey key;
  final EncryptedMediaStore media;
  final DateTime Function() clock;
  bool _busy=false,_closed=false;
  void close(){_closed=true;}
  bool _scope(CloudNamespace s)=>s.vaultId==schedule.scope.vaultId&&s.epoch==schedule.scope.epoch;
  Future<bool> _allowed(CloudHostGeneration permission)async{
    if(_closed||!_scope(permission.scope)||!host.isCurrent(permission))return false;
    final n=await network();
    final state=schedule.state;
    return !_closed&&host.isCurrent(permission)&&n.online&&(!state.wifiOnly||n.wifi)&&
      clock().millisecondsSinceEpoch>=state.observedAt;
  }
  Future<void> _inventory(BackupScheduleState state)async{
    if(await FileSystemEntity.type(spoolRoot.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const BackupScheduleRejected();
    }
    // Bound local encrypted spool duplication. No unrelated files or
    // symlinks, and never automatically discard unresolved material.
    await for(final f in spoolRoot.list(followLinks:false)){
      final name=f.uri.pathSegments.where((p)=>p.isNotEmpty).last;
      if(await FileSystemEntity.type(f.path,followLinks:false)!=FileSystemEntityType.directory||
        (name!=state.pendingPoint&&name!=state.lastPoint))throw const BackupScheduleRejected();
    }
    // Prior verified spool cleanup is an explicit subsequent operation.
    // Do not create another while the previous local copy still occupies
    // the sole completed slot, unless it is the current pending attempt.
    if(!state.pending&&state.lastPoint!=null&&
      await FileSystemEntity.type(spoolRoot.path+'/'+state.lastPoint!,followLinks:false)!=FileSystemEntityType.notFound){
      throw const BackupScheduleRejected();
    }
  }

  /// One explicit step from a foreground host. Automatic eligibility is
  /// computed from encrypted state; manual starts still obey network policy.
  /// On reopen, only exact pending point can resume. No retry loop.
  Future<BackupExecutionResult> step({required Uint8List recoverySecret,bool manual=false,
    void Function(String)? injectFailure})async{
    if(_busy)return BackupExecutionResult.busy;
    if(_closed)return BackupExecutionResult.deferred;
    _busy=true;
    final root=Uint8List.fromList(recoverySecret);
    try{
      final state=schedule.state;
      final permission=host.authorize();
      final now=clock();
      if(now.millisecondsSinceEpoch<state.observedAt)return BackupExecutionResult.deferred;
      if(!state.pending&&!manual){
        final due=state.due(now:now,authorized:true,online:true,wifi:true);
        if(due==BackupDue.disabled)return BackupExecutionResult.disabled;
        if(due==BackupDue.notDue)return BackupExecutionResult.notDue;
      }
      if(root.length!=32||permission==null||!await _allowed(permission)||!await port.isCurrent()){
        return BackupExecutionResult.deferred;
      }
      final guarded=_FencedPort(port,()=>_allowed(permission));
      await _inventory(state);
      final pointId=state.pendingPoint??newCloudId();
      final spool=Directory(spoolRoot.path+'/'+pointId);
      if(!state.pending){
        if(await FileSystemEntity.type(spool.path,followLinks:false)!=FileSystemEntityType.notFound){
          throw const BackupScheduleRejected();
        }
        await spool.create();
        await CloudBackupFixture.exportPair(path:path,key:key,media:media,scope:schedule.scope,
          pointId:pointId,recoverySecret:root,spool:spool);
        await NativeRestorePublisher().syncBackupSpool(spool);
        injectFailure?.call('after_backup_spool_durable');
      }
      final point=await CloudBackupPublisher.describe(spool:spool,scope:schedule.scope,
        pointId:pointId,recoverySecret:root);
      if(!await guarded.isCurrent())return BackupExecutionResult.deferred;
      if(state.pending){
        if(!schedule.matchesPending(point))return BackupExecutionResult.needsReconciliation;
      }else{
        final n=await network();
        await schedule.begin(point:point,now:clock(),manual:manual,
          authorized:await guarded.isCurrent(),online:n.online,wifi:n.wifi);
        injectFailure?.call('after_backup_attempt_durable');
      }
      final result=await CloudBackupPublisher(guarded).publish(spool:spool,scope:schedule.scope,
        pointId:pointId,recoverySecret:root,expectedPoint:point);
      if(result!=BackupPublishResult.verified)return BackupExecutionResult.needsReconciliation;
      final receipt=await guarded.lookup(point);
      if(!receipt.matches(point)||receipt.state!=BackupRemoteState.verified||
        !await guarded.isCurrent())return BackupExecutionResult.needsReconciliation;
      await schedule.confirm(point:point,receipt:receipt,now:clock());
      injectFailure?.call('after_backup_success_durable');
      return BackupExecutionResult.verified;
    }catch(_){return BackupExecutionResult.uncertain;}
    finally{root.fillRange(0,root.length,0);_busy=false;}
  }
  /// Explicit cleanup of ONLY the exact last verified encrypted local pair.
  /// Never delete a pending, untracked, partial, externally selected or
  /// remote archive. A fresh authenticated remote receipt is mandatory.
  /// A crash between unlink operations leaves a blocked partial spool;
  /// reconciliation of that case remains a reliability gate.
  Future<bool> cleanupVerifiedSpool({required Uint8List recoverySecret})async{
    if(_busy||_closed||recoverySecret.length!=32)return false;
    _busy=true;
    final root=Uint8List.fromList(recoverySecret);
    try{
      final s=schedule.state,permission=host.authorize();
      if(s.pending||s.lastPoint==null||permission==null||!await _allowed(permission))return false;
      if(await FileSystemEntity.type(spoolRoot.path,followLinks:false)!=FileSystemEntityType.directory)return false;
      final spool=Directory(spoolRoot.path+'/'+s.lastPoint!);
      if(await FileSystemEntity.type(spool.path,followLinks:false)!=FileSystemEntityType.directory)return false;
      final all=await spoolRoot.list(followLinks:false).toList();
      if(all.length!=1||all.single.path!=spool.path)return false;
      final files=await spool.list(followLinks:false).toList();
      if(files.length!=2)return false;
      for(final name in ['journal.njr','cloud-ledger.enc']){
        if(await FileSystemEntity.type(spool.path+'/'+name,followLinks:false)!=FileSystemEntityType.file)return false;
      }
      final point=await CloudBackupPublisher.describe(spool:spool,scope:schedule.scope,
        pointId:s.lastPoint!,recoverySecret:root);
      if(!schedule.matchesLastVerified(point))return false;
      final guarded=_FencedPort(port,()=>_allowed(permission));
      final receipt=await guarded.lookup(point);
      if(!receipt.matches(point)||receipt.state!=BackupRemoteState.verified||
        !await guarded.isCurrent()||!schedule.matchesLastVerified(point))return false;
      // Exclusive spool lease is required by the caller. No recursive delete.
      await File(spool.path+'/journal.njr').delete();
      await File(spool.path+'/cloud-ledger.enc').delete();
      await spool.delete();
      return await FileSystemEntity.type(spool.path,followLinks:false)==FileSystemEntityType.notFound;
    }catch(_){return false;}
    finally{root.fillRange(0,root.length,0);_busy=false;}
  }

}
