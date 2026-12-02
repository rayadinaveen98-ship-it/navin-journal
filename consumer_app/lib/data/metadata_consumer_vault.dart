import 'dart:io';
import 'dart:typed_data';
import 'package:navin_journal_core/account_binding_store.dart';
import 'package:navin_journal_core/cloud_lifecycle_store.dart';
import 'package:navin_journal_core/cloud_recovery_store.dart';
import '../account/google_account_controller.dart';
import 'package:navin_journal_core/native_restore_publisher.dart';
import 'package:navin_journal_editor/metadata_recovery_worker.dart';
import 'package:navin_journal_editor/media_recovery_fixture_worker.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import 'package:navin_journal_editor/editor_save_checkpoint.dart';
import '../recovery/archive_spool_fixture.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'package:flutter/services.dart';
import 'package:navin_journal_bridge_probe/android_key_bridge.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_editor/metadata_vault_bootstrap.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_key_lifecycle_spike/key_envelope_coordinator.dart';
import '../first_run/first_run_controller.dart';

/// QA-only first-run adapter for schema 3. Explicit compile-time opt-in only.
/// Same canonical active path as schema 2: cannot create a parallel empty
/// journal if old data exists. No automatic migration/reset or recovery.
enum LocalCloudReadiness {unlinked,legacyJournal,linkedNotActivated,localRecoveryPending,uncertain}
class MetadataConsumerVault implements FirstRunPort {
  MetadataConsumerVault({
    required Future<Directory> Function() privateRoot,
    required DeviceKeyProtector protector,
    this.mediaQa=false,
  }):_privateRoot=privateRoot,_protector=protector;

  factory MetadataConsumerVault.android({bool mediaQa=false})=>MetadataConsumerVault(
    mediaQa:mediaQa,
    privateRoot:() async {
      const channel=MethodChannel('navin_journal/consumer_storage_v1');
      final path=await channel.invokeMethod<String>('getPrivateRoot');
      if(path==null||path.isEmpty)throw StateError('Private storage unavailable');
      return Directory(path);
    },protector:FlutterAndroidKeyProtector());

  final Future<Directory> Function() _privateRoot;
  final DeviceKeyProtector _protector;
  final bool mediaQa;
  MetadataStorageWorker? _worker;
  RandomAccessFile? _lease;
  Directory? _root;
  bool _busy=false,_closed=false;
  // POSIX advisory locks may be process-associated. Also forbid two instances
  // of this adapter in the same Dart isolate. Host must not run legacy adapter
  // concurrently; the QA entrypoint selects exactly one adapter.
  static final _leasedRoots=<String>{};

  MetadataStorageWorker get worker=>_worker??(throw StateError('Journal not open'));
  static Future<FileSystemEntityType> _type(String path)=>
    FileSystemEntity.type(path,followLinks:false);
  static Future<bool> _absent(String path) async =>
    await _type(path)==FileSystemEntityType.notFound;

  Future<Directory> _acquire() async {
    if(_lease!=null)return _root!;
    final root=await _privateRoot();
    if(await _type(root.path)!=FileSystemEntityType.directory)throw StateError('Private root unavailable');
    final canonical=Directory(await root.resolveSymbolicLinks());
    if(!_leasedRoots.add(canonical.path))throw StateError('Journal already in use');
    RandomAccessFile? lease;
    try{
      final lock=File(canonical.path+'/consumer-creation.lock');
      final kind=await _type(lock.path);
      if(kind!=FileSystemEntityType.file&&kind!=FileSystemEntityType.notFound) {
        throw StateError('Invalid lock file');
      }
      lease=await lock.open(mode:FileMode.append);
      await lease.lock(FileLock.exclusive);
      _lease=lease;_root=canonical;
      return canonical;
    }catch(_){
      try{await lease?.close();}finally{_leasedRoots.remove(canonical.path);}
      rethrow;
    }
  }
  Future<T> _exclusive<T>(Future<T> Function(Directory) action) async{
    if(_closed||_busy)throw StateError('Journal busy or closed');
    _busy=true;
    try{return await action(await _acquire());}
    finally{_busy=false;}
  }
  Directory _active(Directory root)=>Directory(root.path+'/consumer-vault-v1');
  File _eraseMarker(Directory root)=>File(root.path+'/consumer-metadata-erase-v3');
  File _reservation(Directory root)=>File(root.path+'/consumer-metadata-creation-v3');
  File _marker(Directory dir)=>File(dir.path+'/ready-v3');
  File _mediaMarker(Directory dir)=>File(dir.path+'/ready-v4');
  Directory _candidate(Directory root)=>Directory(root.path+'/consumer-metadata-restore-candidate-v3');
  File _restoreReservation(Directory root)=>File(root.path+'/consumer-metadata-restore-reservation-v3');
  Future<bool> _restorePending(Directory root) async=>!await _absent(_candidate(root).path)||!await _absent(_restoreReservation(root).path);
  String _db(Directory dir,{bool restored=false})=>dir.path+(restored?'/vault':'')+'/journal.sqlite3';
  KeyEnvelopeCoordinator _keys(Directory dir)=>KeyEnvelopeCoordinator(
    envelopeFile:File(dir.path+'/envelope.json'),protector:_protector);
  Future<bool> _legacyRecoveryPending(Directory root) async =>
    !await _absent(root.path+'/consumer-restore-candidate-v1')||
    !await _absent(root.path+'/consumer-restore-reservation-v1');

  // Any interrupted V5 candidate/key provisioning blocks fresh creation.
  // Spools alone are not authority to create or replace a vault.
  Future<bool> _mediaRecoveryPending(Directory root) async{
    await for(final item in root.list(followLinks:false)){
      final name=item.path.split(Platform.pathSeparator).last;
      if(name.startsWith('.navin-v5-verified-')||
        name.startsWith('.navin-v5-envelope-')||
        name.startsWith('.navin-v5-candidate-'))return true;
    }
    return false;
  }

  Future<bool> _validLayout(Directory dir) async{
    if(await _type(dir.path)!=FileSystemEntityType.directory)return false;
    if(!await _absent(_mediaMarker(dir).path)){
      if(!mediaQa||await _type(_mediaMarker(dir).path)!=FileSystemEntityType.file||
        await _mediaMarker(dir).length()!=1||await _mediaMarker(dir).readAsString()!='4'||
        await _type(_db(dir))!=FileSystemEntityType.file||
        await _type(dir.path+'/envelope.json')!=FileSystemEntityType.file||
        await _type(dir.path+'/media')!=FileSystemEntityType.directory)return false;
      const files={EditorSaveCheckpoint.filename,EditorSaveCheckpoint.stageName,AccountBindingStore.filename,AccountBindingStore.stageName,'ready-v4','journal.sqlite3','journal.sqlite3-wal','journal.sqlite3-shm','envelope.json'};
      await for(final child in dir.list(followLinks:false)){
        final name=child.path.split(Platform.pathSeparator).last;
        if(name=='media'){if(await _type(child.path)!=FileSystemEntityType.directory)return false;}
        else if(!files.contains(name)||await _type(child.path)!=FileSystemEntityType.file)return false;
      }
      await for(final child in Directory(dir.path+'/media').list(followLinks:false)){
        final name=child.path.split(Platform.pathSeparator).last;
        if(!RegExp(r'^(?:[0-9a-f]{32}|\.stage-[0-9a-f]{32}-[0-9a-f]{32})\.njm$').hasMatch(name)||
          await _type(child.path)!=FileSystemEntityType.file)return false;
      }
      return true;
    }
    if(await _type(dir.path+'/vault')==FileSystemEntityType.directory){
      if(!await NativeRestorePublisher.isFictionalActivationReady(dir)||
         await _type(dir.path+'/envelope.json')!=FileSystemEntityType.file)return false;
      const top={AccountBindingStore.filename,AccountBindingStore.stageName,'vault','envelope.json',NativeRestorePublisher.fictionalActivationMarker};
      await for(final child in dir.list(followLinks:false)){
        final name=child.path.split(Platform.pathSeparator).last;
        if(!top.contains(name)||await _type(child.path)!=(name=='vault'?FileSystemEntityType.directory:FileSystemEntityType.file))return false;
      }
      const nested={EditorSaveCheckpoint.filename,EditorSaveCheckpoint.stageName,'journal.sqlite3','journal.sqlite3-wal','journal.sqlite3-shm',NativeRestorePublisher.markerName};
      if(await _type(_db(dir,restored:true))!=FileSystemEntityType.file)return false;
      await for(final child in Directory(dir.path+'/vault').list(followLinks:false)){
        if(!nested.contains(child.path.split(Platform.pathSeparator).last)||await _type(child.path)!=FileSystemEntityType.file)return false;
      }
      return true;
    }
    final marker=_marker(dir);
    if(await _type(marker.path)!=FileSystemEntityType.file||
       await marker.length()!=1||await marker.readAsString()!='3'||
       await _type(_db(dir))!=FileSystemEntityType.file||
       await _type(dir.path+'/envelope.json')!=FileSystemEntityType.file)return false;
    const allowed={EditorSaveCheckpoint.filename,EditorSaveCheckpoint.stageName,AccountBindingStore.filename,AccountBindingStore.stageName,'ready-v3','journal.sqlite3','journal.sqlite3-wal','journal.sqlite3-shm','envelope.json'};
    await for(final child in dir.list(followLinks:false)){
      if(!allowed.contains(child.path.split(Platform.pathSeparator).last)||
         await _type(child.path)!=FileSystemEntityType.file)return false;
    }
    return true;
  }

  Future<MetadataStorageWorker> _open(Directory dir,{bool freshMedia=false}) async{
    final restored=await _type(dir.path+'/vault')==FileSystemEntityType.directory;
    final path=_db(dir,restored:restored);
    final raw=await _keys(dir).unlock(databasePath:path);
    try{
      final key=TestVaultKey.fromBytes(raw);
      try{
        if(mediaQa&&(freshMedia||!await _absent(_mediaMarker(dir).path))){
          final envelope=await _keys(dir).readEnvelope();
          return await MetadataStorageWorker.openMediaFixture(path,key:key,
            mediaRoot:dir.path+'/media',vaultId:envelope.vaultId);
        }
        return await MetadataStorageWorker.open(path,key:key);
      }
      finally{key.destroy();}
    }finally{raw.fillRange(0,raw.length,0);}
  }
  Future<Map<String,dynamic>> _verify(MetadataStorageWorker opened) async{
    final state=await opened.catalog();
    if(!(state['journals'] as List).any((j)=>j['archived']==false&&j['deletedAtMs']==null)){
      throw StateError('No writable journal confirmed');
    }
    return state;
  }
  @override
  Future<VaultPresence> inspect()=>_exclusive((root) async{
    final dir=_active(root);
    if(!await _absent(_eraseMarker(root).path))return VaultPresence.recoveryPending;
    if(await _legacyRecoveryPending(root)||await _mediaRecoveryPending(root))return VaultPresence.recoveryPending;
    if(await _absent(dir.path)){
      if(!await _absent(_reservation(root).path)||await _restorePending(root))return VaultPresence.recoveryPending;
      return _worker==null?VaultPresence.absent:VaultPresence.inconsistent;
    }
    if(!await _validLayout(dir))return VaultPresence.inconsistent;
    MetadataStorageWorker? opened;
    try{
      final current=_worker;
      if(current!=null){
        if(current.busy)return VaultPresence.recoveryPending;
        if(!current.requiresReopen){await _verify(current);return VaultPresence.ready;}
        // Unknown acknowledgement: wait for actual isolate exit, never
        // issue another mutation to the poisoned connection.
        await current.close();
        _worker=null;
      }
      opened=await _open(dir);
      await _verify(opened);
      _worker=opened;opened=null;
      return VaultPresence.ready;
    }catch(_){
      await opened?.close();
      return VaultPresence.inconsistent;
    }
  });

  @override
  Future<void> createFirstJournal(FirstJournalRequest request)=>_exclusive((root) async{
    if(const bool.fromEnvironment('dart.vm.product'))throw StateError('QA only');
    // Appearance is device-local and will be committed by the future setup
    // coordinator; don't silently accept unsupported values here.
    if(!request.valid||request.appearance!=JournalAppearance.system)throw ArgumentError('Unsupported setup');
    final dir=_active(root), reservation=_reservation(root);
    if(!await _absent(_eraseMarker(root).path)||_worker!=null||!await _absent(dir.path)||!await _absent(reservation.path)||
       await _legacyRecoveryPending(root)||await _restorePending(root)||await _mediaRecoveryPending(root))throw StateError('Existing or interrupted vault');
    await reservation.create(exclusive:true);
    final approval=mediaQa?'metadata-creation-approved-v4-qa':'metadata-creation-approved-v3';
    await reservation.writeAsString(approval,flush:true);
    await NativeRestorePublisher().syncLocalLifecycleMarker(reservation,approval);
    if(!await _absent(dir.path))throw StateError('Vault already present');
    await dir.create();
    final raw=await _keys(dir).initialize(databasePath:_db(dir));
    late String id;
    try{
      final key=TestVaultKey.fromBytes(raw);
      try{
        String? mediaRoot,vaultId;
        if(mediaQa){
          mediaRoot=(await Directory(dir.path+'/media').create()).path;
          vaultId=(await _keys(dir).readEnvelope()).vaultId;
        }
        id=await MetadataVaultBootstrap.createFresh(path:_db(dir),key:key,
          journalName:request.journalName.trim(),displayName:request.displayName.trim(),
          cover:request.cover.name,mediaRoot:mediaRoot,vaultId:vaultId);
      }finally{key.destroy();}
    }finally{raw.fillRange(0,raw.length,0);}
    MetadataStorageWorker? opened;
    try{
      // Bootstrap isolate has exited; unwrap again from the device envelope.
      opened=await _open(dir,freshMedia:mediaQa);
      final state=await _verify(opened);
      final profile=state['profile'] as Map;
      final journals=state['journals'] as List;
      final covers=state['journalPresentation'] as List;
      if(journals.length!=1||journals.single['id']!=id||
         journals.single['name']!=request.journalName.trim()||
         covers.length!=1||covers.single['journalId']!=id||
         covers.single['cover']!=request.cover.name||
         profile['displayName']!=request.displayName.trim()||profile['defaultJournalId']!=id){
        throw StateError('Independent setup verification failed');
      }
      final marker=mediaQa?_mediaMarker(dir):_marker(dir);
      await marker.create(exclusive:true);
      await marker.writeAsString(mediaQa?'4':'3',flush:true);
      await NativeRestorePublisher().syncLocalLifecycleMarker(marker,mediaQa?'4':'3');
      if(!await _validLayout(dir))throw StateError('Unexpected vault layout');
      _worker=opened;opened=null;
      // Reservation remains as evidence. Valid active layout takes precedence.
    }finally{await opened?.close();}
  });

  /// Fresh-install only. Authentication precedes reservations and key creation.
  /// A failed publication retains evidence; never overwrite or auto-reset.
  Future<void> restoreFresh(Uint8List archive,String keyText)=>_exclusive((root) async{
    final dir=_active(root),candidate=_candidate(root),reservation=_restoreReservation(root);
    if(!await _absent(_eraseMarker(root).path)||_worker!=null||!await _absent(dir.path)||!await _absent(_reservation(root).path)||
       await _legacyRecoveryPending(root)||await _restorePending(root)||await _mediaRecoveryPending(root))throw StateError('Existing or interrupted vault');
    final key=RecoveryKey.parse(keyText.trim());
    MetadataStorageWorker? opened;
    try{
      final report=await MetadataRecoveryWorker.authenticate(archive,key);
      if(!report.writable)throw StateError('No writable journal in archive');
      await reservation.create(exclusive:true);
      await reservation.writeAsString('metadata-restore-approved-v3',flush:true);
      await NativeRestorePublisher().syncLocalLifecycleMarker(reservation,'metadata-restore-approved-v3');
      await candidate.create();
      final nested=Directory(candidate.path+'/vault');
      final path=_db(candidate,restored:true);
      final raw=await _keys(candidate).initialize(databasePath:path);
      try{
        final dbKey=TestVaultKey.fromBytes(raw);
        try{await MetadataRecoveryWorker.restore(archive,key,dbKey,nested);}
        finally{dbKey.destroy();}
      }finally{raw.fillRange(0,raw.length,0);}
      await _compareRestored(candidate,archive,key);
      await NativeRestorePublisher().activateApprovedFictionalCandidate(candidate:candidate,
        activeDestination:dir,exclusiveActivationReservation:reservation);
      if(!await _validLayout(dir))throw StateError('Unexpected restored layout');
      await _compareRestored(dir,archive,key);
      opened=await _open(dir);
      await _verify(opened);
      _worker=opened;opened=null;
    }finally{
      try{await opened?.close();}finally{key.destroy();}
    }
  });
  Future<void> _compareRestored(Directory dir,Uint8List archive,RecoveryKey key) async{
    final raw=await _keys(dir).unlock(databasePath:_db(dir,restored:true));
    try{
      final dbKey=TestVaultKey.fromBytes(raw);
      try{await MetadataRecoveryWorker.compare(archive,key,dbKey,Directory(dir.path+'/vault'));}
      finally{dbKey.destroy();}
    }finally{raw.fillRange(0,raw.length,0);}
  }

  /// Explicit fictional-data-only V5 restore preparation. Requires an
  /// absent active slot and exclusive lifetime root lease. Does NOT activate
  /// the candidate, change the app's default schema or claim restore success.
  /// The separate device envelope is retained as recovery evidence on any
  /// failure; no automatic key retirement/reprovision or directory deletion.
  Future<Map<String,Object>> prepareMediaRestoreFixture(ImportedArchiveSpool imported,
    String keyText,{bool activate=false})=>_exclusive((root) async{
    if(const bool.fromEnvironment('dart.vm.product')||(activate&&!mediaQa)||_worker!=null||
      !await _absent(_active(root).path)||!await _absent(_eraseMarker(root).path)||
      !await _absent(_reservation(root).path)||await _legacyRecoveryPending(root)||
      await _restorePending(root)||await _mediaRecoveryPending(root)){
      throw StateError('Existing or interrupted vault');
    }
    final spool=imported.file.absolute,receipt=imported.receipt;
    if(spool.parent.path!=root.path||
      await _type(spool.path)!=FileSystemEntityType.file||
      await spool.length()!=receipt.length)throw StateError('Invalid archive spool');
    final recovery=RecoveryKey.parse(keyText.trim());
    try{
      final report=await MediaRecoveryFixtureWorker.authenticateV5(spool:spool,
        length:receipt.length,sha256:receipt.sha256,privateParent:root,recoveryKey:recovery);
      if(report['writable']!=true)throw StateError('No writable journal in archive');
      final operation=MetadataEditorSession.newEntryId();
      final target=Directory(root.path+'/.navin-v5-verified-'+operation);
      final reservation=File(target.path+'.reservation');
      final envelopeDir=Directory(root.path+'/.navin-v5-envelope-'+operation);
      final databasePath=target.path+'/journal.sqlite3';
      await reservation.create(exclusive:true);
      await reservation.writeAsString(operation,flush:true);
      final publisher=NativeRestorePublisher();
      await publisher.syncMediaRecoveryReservation(reservation);
      await envelopeDir.create();
      final coordinator=_keys(envelopeDir);
      final raw=await coordinator.initialize(databasePath:databasePath);
      late String vaultId;
      Map<String,Object>? prepared;
      try{
        final envelope=await coordinator.readEnvelope();
        vaultId=envelope.vaultId;
        await publisher.syncMediaRecoveryEnvelope(envelopeDir,reservation);
        final key=TestVaultKey.fromBytes(raw);
        try{
          prepared=await MediaRecoveryFixtureWorker.prepareV5(spool:spool,
            length:receipt.length,sha256:receipt.sha256,privateParent:root,
            operationId:operation,recoveryKey:recovery,destinationKey:key,vaultId:vaultId);
        }finally{key.destroy();}
      }finally{raw.fillRange(0,raw.length,0);}
      if(prepared==null||prepared['candidatePath']!=target.path||
        !await _absent(_active(root).path))throw StateError('Unexpected candidate');
      // Reopen via the actual device wrapper, never the original raw DEK.
      final envelope=await coordinator.readEnvelope();
      if(envelope.vaultId!=vaultId)throw StateError('Envelope identity changed');
      final unwrapped=await coordinator.unlock(databasePath:databasePath);
      try{
        final key=TestVaultKey.fromBytes(unwrapped);
        try{
          final compared=await MediaRecoveryFixtureWorker.compareV5(spool:spool,
            length:receipt.length,sha256:receipt.sha256,privateParent:root,
            operationId:operation,recoveryKey:recovery,destinationKey:key,vaultId:vaultId);
          if(report.length!=compared.length||report.keys.any((k)=>report[k]!=compared[k])||
            compared.keys.any((k)=>prepared![k]!=compared[k])){
            throw StateError('Independent device-key verification failed');
          }
          if(!activate)return {...compared,'candidatePath':target.path,'operationId':operation,
            'activationPending':true};
          // All candidate handles closed. No activation for existing vaults.
          final active=_active(root);
          await publisher.activateMediaCandidate(candidate:target,envelope:envelopeDir,
            activeDestination:active,reservation:reservation);
          if(!await _validLayout(active))throw StateError('Unexpected active layout');
          final activeEnvelope=await _keys(active).readEnvelope();
          if(activeEnvelope.vaultId!=vaultId)throw StateError('Active envelope mismatch');
          final activeRaw=await _keys(active).unlock(databasePath:_db(active));
          try{
            final activeKey=TestVaultKey.fromBytes(activeRaw);
            try{
              final verified=await MediaRecoveryFixtureWorker.compareActivatedV5(spool:spool,
                length:receipt.length,sha256:receipt.sha256,privateParent:root,
                operationId:operation,recoveryKey:recovery,destinationKey:activeKey,vaultId:vaultId);
              if(verified.length!=compared.length||verified.keys.any((k)=>verified[k]!=compared[k])){
                throw StateError('Active archive comparison failed');
              }
            }finally{activeKey.destroy();}
          }finally{activeRaw.fillRange(0,activeRaw.length,0);}
          MetadataStorageWorker? opened;
          try{
            opened=await _open(active);
            await _verify(opened);
            await publisher.finishMediaActivation(active:active,envelope:envelopeDir,reservation:reservation);
            if(await _mediaRecoveryPending(root))throw StateError('Recovery cleanup not confirmed');
            _worker=opened;opened=null;
            return {...compared,'activationPending':false};
          }finally{await opened?.close();}
        }finally{key.destroy();}
      }finally{unwrapped.fillRange(0,unwrapped.length,0);}
    }finally{recovery.destroy();}
  });

  /// Explicit format dispatch from one picked ciphertext spool. V5
  /// authentication failure is NEVER retried as legacy. Legacy archives
  /// keep their established schema3 restore path and original 2 MiB limit.
  Future<void> restoreMediaSpool(ImportedArchiveSpool imported,String keyText)async{
    if(!mediaQa)throw StateError('Media QA disabled');
    if(await imported.isV5()){
      await prepareMediaRestoreFixture(imported,keyText,activate:true);
    }else{
      final bytes=await imported.readLegacy();
      try{await restoreFresh(bytes,keyText);}
      finally{bytes.fillRange(0,bytes.length,0);}
    }
    // Successful activation is independent of disposable ciphertext cleanup.
    try{await imported.file.delete();}catch(_){}
  }

  /// Device-local binding is deliberately outside portable backups. Only
  /// an already open, idle, verified journal may be linked.
  Future<T> _accountOperation<T>(Future<T> Function(AccountBindingStore,Uint8List) action)=>
    _exclusive((root)async{
      final current=_worker,dir=_active(root);
      if(current==null||current.busy||current.requiresReopen||current.recoveryPending||
        !await _validLayout(dir)||await _mediaRecoveryPending(root)||
        !await _absent(_eraseMarker(root).path))throw StateError('Journal unavailable');
      final envelope=await _keys(dir).readEnvelope();
      final restored=await _type(dir.path+'/vault')==FileSystemEntityType.directory;
      final raw=await _keys(dir).unlock(databasePath:_db(dir,restored:restored));
      try{return await action(AccountBindingStore(dir,envelope.vaultId),raw);}
      finally{raw.fillRange(0,raw.length,0);}
    });
  Future<VaultAccountBinding?> readAccountBinding()=>_accountOperation((store,key)=>store.read(key));
  /// Read-only local readiness projection. No Firebase call, remote scope
  /// allocation, recovery key generation or native transport lease.
  /// Even a matching binding is NOT a confirmed current cloud account.
  Future<LocalCloudReadiness> readLocalCloudReadiness()async{
    try{
      final current=_worker;
      if(current==null||current.busy||current.requiresReopen||current.recoveryPending){
        return LocalCloudReadiness.localRecoveryPending;
      }
      return await _accountOperation((store,key)async{
        if(await CloudLifecycleStore.blocksCloud(store.root)||
          !await _absent(store.root.path+'/'+CloudRecoveryStore.stageName)){
          return LocalCloudReadiness.localRecoveryPending;
        }
        final binding=await store.read(key);
        if(binding==null)return LocalCloudReadiness.unlinked;
        if(!current.mediaFixture)return LocalCloudReadiness.legacyJournal;
        return LocalCloudReadiness.linkedNotActivated;
      });
    }catch(_){return LocalCloudReadiness.uncertain;}
  }
  Future<void> linkConfirmedAccount(GoogleAccount expected,GoogleAccountPort port)=>
    _accountOperation((store,key)async{
      // Reconfirm provider session after explicit user consent.
      final confirmed=await port.confirm();
      if(confirmed==null||!confirmed.binding.matches(expected.binding)){
        throw StateError('Account identity changed');
      }
      await store.bind(key,confirmed.binding);
    });

  /// Called only from root navigation, with no editor or modal operation.
  Future<void> suspend()=>_exclusive((root) async{
    final current=_worker;
    if(current==null)return;
    if(current.busy||current.requiresReopen)throw StateError('Journal operation unresolved');
    await current.close();
    _worker=null;
  });

  /// QA-only erase engine. Explicit native credential authorization is
  /// supplied by the host via the one-shot retirement callback. Failure
  /// leaves a blocking marker; no automatic retry or creation.
  Future<void> eraseLocalVault(Future<bool> Function(List<String>) retire)=>_exclusive((root) async{
    final current=_worker,dir=_active(root),marker=_eraseMarker(root);
    if(current==null||current.busy||current.requiresReopen||current.recoveryPending||!await _absent(marker.path)||
      await _legacyRecoveryPending(root)||await _mediaRecoveryPending(root)||!await _absent(_candidate(root).path)||!await _validLayout(dir)){
      throw StateError('Vault not eligible for erase');
    }
    await _verify(current);
    final envelope=await _keys(dir).readEnvelope();
    final aliases=envelope.slots.map((s)=>s.alias).toList(growable:false);
    final reservations=[_reservation(root),_restoreReservation(root)];
    for(final file in reservations){
      final kind=await _type(file.path);
      if(kind!=FileSystemEntityType.file&&kind!=FileSystemEntityType.notFound)throw StateError('Unexpected recovery state');
    }
    await marker.create(exclusive:true);
    await marker.writeAsString('approved-local-erase-v3',flush:true);
    await NativeRestorePublisher().syncLocalLifecycleMarker(marker,'approved-local-erase-v3');
    await current.close();
    _worker=null;
    if(!await retire(aliases))throw StateError('Key retirement not confirmed');
    // Known app-private layout only; no provider documents, no unrelated files.
    if(!await _validLayout(dir))throw StateError('Unexpected vault layout');
    await dir.delete(recursive:true);
    for(final file in reservations){if(await _type(file.path)==FileSystemEntityType.file)await file.delete();}
    if(!await _absent(dir.path)||await _restorePending(root)||!await _absent(_reservation(root).path)){
      throw StateError('Local removal not confirmed');
    }
    await NativeRestorePublisher().finishLocalErase(marker);
  });

  Future<void> close() async{
    if(_busy||(_worker?.busy??false))throw StateError('Journal busy');
    if(_closed)return;
    _closed=true;
    // Never release lifetime ownership before the worker has actually exited.
    await _worker?.close();
    _worker=null;
    try{await _lease?.close();}
    finally{
      final root=_root;
      if(root!=null)_leasedRoots.remove(root.path);
      _lease=null;_root=null;
    }
  }
}
