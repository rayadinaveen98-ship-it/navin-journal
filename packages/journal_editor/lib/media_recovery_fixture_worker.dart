/// Off-isolate V5 authentication, restoration and reserved non-active
/// candidate publication. Fixture only. Caller owns the root lease.
library;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/native_restore_publisher.dart';
import 'package:navin_journal_core/streaming_media_archive.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

class MediaRecoveryFixtureWorker {
  static Future<Map<String,Object>> authenticateV5({required File spool,
    required int length,required String sha256,required Directory privateParent,
    required RecoveryKey recoveryKey})=>_run('authenticate',spool,length,sha256,
      privateParent,recoveryKey);

  /// Requires the caller's unique reservation, verified envelope vault ID
  /// and newly generated destination DEK. Never publishes active paths.
  static Future<Map<String,Object>> prepareV5({required File spool,
    required int length,required String sha256,required Directory privateParent,
    required String operationId,required RecoveryKey recoveryKey,
    required TestVaultKey destinationKey,required String vaultId})=>
    _run('prepare',spool,length,sha256,privateParent,recoveryKey,
      operationId:operationId,destinationKey:destinationKey,vaultId:vaultId);

  /// Intended for independent unwrap and reopen with the device envelope.
  /// No mutation or cleanup, including on failure.
  static Future<Map<String,Object>> compareV5({required File spool,
    required int length,required String sha256,required Directory privateParent,
    required String operationId,required RecoveryKey recoveryKey,
    required TestVaultKey destinationKey,required String vaultId})=>
    _run('compare',spool,length,sha256,privateParent,recoveryKey,
      operationId:operationId,destinationKey:destinationKey,vaultId:vaultId);

  static Future<Map<String,Object>> compareActivatedV5({required File spool,
    required int length,required String sha256,required Directory privateParent,
    required String operationId,required RecoveryKey recoveryKey,
    required TestVaultKey destinationKey,required String vaultId})=>
    _run('compare_active',spool,length,sha256,privateParent,recoveryKey,
      operationId:operationId,destinationKey:destinationKey,vaultId:vaultId);

  static Future<Map<String,Object>> _run(String action,File spool,int length,
    String digest,Directory parent,RecoveryKey recoveryKey,{String? operationId,
    TestVaultKey? destinationKey,String? vaultId})async{
    if(const bool.fromEnvironment('dart.vm.product')||length<1||
      length>MediaArchiveFixtureStore.maxSpoolBytes||digest.length!=64||
      !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)||
      (action!='authenticate'&&(operationId==null||operationId.length!=32||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(operationId)||destinationKey==null||vaultId==null))){
      throw const ArchiveRejected();
    }
    final raw=recoveryKey.snapshot(),hex=destinationKey?.hex;
    final db=hex==null?Uint8List(0):
      Uint8List.fromList(List.generate(32,(i)=>int.parse(hex.substring(i*2,i*2+2),radix:16)));
    try{
      final k=TransferableTypedData.fromList([raw]),d=TransferableTypedData.fromList([db]);
      return await _spawn(action,spool.absolute.path,length,digest,parent.absolute.path,
        operationId,k,d,vaultId);
    }finally{raw.fillRange(0,raw.length,0);db.fillRange(0,db.length,0);}
  }
}

// Isolate closure captures only scalar paths/arguments and owned transfers,
// not the host or live key objects. No timeout force-kill of mutations.
Future<Map<String,Object>> _spawn(String action,String path,int length,String digest,
  String parent,String? operationId,TransferableTypedData k,TransferableTypedData d,
  String? vaultId)=>Isolate.run(()=>_task(action,path,length,digest,parent,operationId,k,d,vaultId));

Future<Map<String,Object>> _task(String action,String path,int length,String digest,String parent,
  String? operationId,TransferableTypedData recoveryTransfer,
  TransferableTypedData dbTransfer,String? vaultId)async{
  final raw=recoveryTransfer.materialize().asUint8List();
  final db=dbTransfer.materialize().asUint8List();
  RecoveryKey? recovery;
  TestVaultKey? key;
  try{
    final rk=RecoveryKey.fromBytes(raw);recovery=rk;
    final spool=File(path),root=Directory(parent);
    if(await FileSystemEntity.type(parent,followLinks:false)!=FileSystemEntityType.directory||
      spool.parent.absolute.path!=root.absolute.path||
      !RegExp(r'^nj-v5-[a-f0-9]{32}\.njr$').hasMatch(spool.uri.pathSegments.last)){
      throw const ArchiveRejected();
    }
    // Each pass verifies the exact transport receipt using the same open
    // descriptor as the archive reader. No filename-only trust.
    Future<T> pass<T>(Future<T> Function(Future<Uint8List> Function(int) read) work)async{
      if(await FileSystemEntity.type(path,followLinks:false)!=FileSystemEntityType.file){
        throw const ArchiveRejected();
      }
      final handle=await spool.open();
      final hash=Sha256().newHashSink();
      var count=0;
      T result;
      try{
        if(await handle.length()!=length)throw const ArchiveRejected();
        result=await work((maximum)async{
          if(maximum<1||maximum>256*1024)throw const ArchiveRejected();
          final bytes=await handle.read(maximum);
          count+=bytes.length;hash.add(bytes);
          if(count>length)throw const ArchiveRejected();
          return bytes;
        });
        if(count!=length)throw const ArchiveRejected();
      }finally{hash.close();await handle.close();}
      final actual=(await hash.hash()).bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
      if(actual!=digest)throw const ArchiveRejected();
      return result;
    }
    if(action=='authenticate'){
      final verified=await pass((read)=>StreamingMediaArchive().verify(recoveryKey:rk,read:read));
      final s=verified.textMetadata;
      return {'journals':(s['journals'] as List).length,'entries':(s['entries'] as List).length,
        'revisions':(s['revisions'] as List).length,
        'attachments':verified.records.where((r)=>!r.retired).length,
        'writable':(s['journals'] as List).any((j)=>j['archived']==false&&j['deletedAtMs']==null),
        'unknownProvenance':s['legacyConflictProvenance']=='legacyV2Unknown'};
    }
    final id=operationId!,vid=vaultId!;
    final dk=TestVaultKey.fromBytes(db);key=dk;
    final name='.navin-v5-verified-'+id;
    final target=Directory(parent+'/'+name),reservation=File(parent+'/'+name+'.reservation');
    if(await FileSystemEntity.type(reservation.path,followLinks:false)!=FileSystemEntityType.file||
      await reservation.length()!=32||await reservation.readAsString()!=id)throw const ArchiveRejected();
    Future<Map<String,Object>> compare(Directory dir)=>pass((read)=>
      MediaArchiveFixtureStore.compareV5(candidate:dir,key:dk,vaultId:vid,recoveryKey:rk,read:read));
    Future<void> checkMarker()async{
      if(await FileSystemEntity.type(target.path,followLinks:false)!=FileSystemEntityType.directory){
        throw const ArchiveRejected();
      }
      final marker=File(target.path+'/'+NativeRestorePublisher.mediaCandidateMarker);
      if(await FileSystemEntity.type(marker.path,followLinks:false)!=FileSystemEntityType.file||
        await marker.length()!=NativeRestorePublisher.mediaCandidateContents.length||
        await marker.readAsString()!=NativeRestorePublisher.mediaCandidateContents){
        throw const ArchiveRejected();
      }
    }
    if(action=='compare_active'){
      final active=Directory(parent+'/consumer-vault-v1');
      final ready=File(active.path+'/ready-v4');
      if(await FileSystemEntity.type(target.path,followLinks:false)!=FileSystemEntityType.notFound||
        await FileSystemEntity.type(active.path,followLinks:false)!=FileSystemEntityType.directory||
        await FileSystemEntity.type(ready.path,followLinks:false)!=FileSystemEntityType.file||
        await ready.length()!=1||await ready.readAsString()!='4'){
        throw const ArchiveRejected();
      }
      return await compare(active);
    }
    if(action=='compare'){
      await checkMarker();
      return await compare(target);
    }
    if(action!='prepare'||await FileSystemEntity.type(target.path,followLinks:false)!=FileSystemEntityType.notFound){
      throw const ArchiveRejected();
    }
    final candidate=await pass((read)=>MediaArchiveFixtureStore.prepareV5(privateParent:root,
      destinationKey:dk,destinationVaultId:vid,recoveryKey:rk,read:read));
    final report=await compare(candidate.directory);
    if(report['writable']!=true)throw const ArchiveRejected();
    await MediaArchiveFixtureStore.checkpointCandidate(candidate.directory,dk);
    await NativeRestorePublisher().publishMediaCandidate(staging:candidate.directory,
      destination:target,reservation:reservation);
    await checkMarker();
    final reopened=await compare(target);
    if(report.length!=reopened.length||report.keys.any((k)=>report[k]!=reopened[k])){
      throw const ArchiveRejected();
    }
    return {...reopened,'candidatePath':target.path};
    // Failure leaves reservation and any uncertain encrypted candidate;
    // never delete, auto-adopt, or recreate the active journal.
  }finally{recovery?.destroy();key?.destroy();raw.fillRange(0,raw.length,0);db.fillRange(0,db.length,0);}
}
