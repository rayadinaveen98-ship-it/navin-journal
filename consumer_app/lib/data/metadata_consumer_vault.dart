import 'dart:io';
import 'package:flutter/services.dart';
import 'package:navin_journal_bridge_probe/android_key_bridge.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_editor/metadata_vault_bootstrap.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_key_lifecycle_spike/key_envelope_coordinator.dart';
import '../first_run/first_run_controller.dart';

/// QA-only first-run adapter for schema 3. Not selected by main.dart yet.
/// Same canonical active path as schema 2: cannot create a parallel empty
/// journal if old data exists. No automatic migration/reset or recovery.
class MetadataConsumerVault implements FirstRunPort {
  MetadataConsumerVault({
    required Future<Directory> Function() privateRoot,
    required DeviceKeyProtector protector,
  }):_privateRoot=privateRoot,_protector=protector;

  factory MetadataConsumerVault.android()=>MetadataConsumerVault(
    privateRoot:() async {
      const channel=MethodChannel('navin_journal/consumer_storage_v1');
      final path=await channel.invokeMethod<String>('getPrivateRoot');
      if(path==null||path.isEmpty)throw StateError('Private storage unavailable');
      return Directory(path);
    },protector:FlutterAndroidKeyProtector());

  final Future<Directory> Function() _privateRoot;
  final DeviceKeyProtector _protector;
  MetadataStorageWorker? _worker;
  RandomAccessFile? _lease;
  Directory? _root;
  bool _busy=false,_closed=false;
  // POSIX advisory locks may be process-associated. Also forbid two instances
  // of this adapter in the same Dart isolate. Host must not run legacy adapter
  // concurrently; no alternate entrypoint is selected in this slice.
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
  File _reservation(Directory root)=>File(root.path+'/consumer-metadata-creation-v3');
  File _marker(Directory dir)=>File(dir.path+'/ready-v3');
  String _db(Directory dir)=>dir.path+'/journal.sqlite3';
  KeyEnvelopeCoordinator _keys(Directory dir)=>KeyEnvelopeCoordinator(
    envelopeFile:File(dir.path+'/envelope.json'),protector:_protector);
  Future<bool> _legacyRecoveryPending(Directory root) async =>
    !await _absent(root.path+'/consumer-restore-candidate-v1')||
    !await _absent(root.path+'/consumer-restore-reservation-v1');

  Future<bool> _validLayout(Directory dir) async{
    if(await _type(dir.path)!=FileSystemEntityType.directory)return false;
    final marker=_marker(dir);
    if(await _type(marker.path)!=FileSystemEntityType.file||
       await marker.length()!=1||await marker.readAsString()!='3'||
       await _type(_db(dir))!=FileSystemEntityType.file||
       await _type(dir.path+'/envelope.json')!=FileSystemEntityType.file)return false;
    const allowed={'ready-v3','journal.sqlite3','journal.sqlite3-wal','journal.sqlite3-shm','envelope.json'};
    await for(final child in dir.list(followLinks:false)){
      if(!allowed.contains(child.path.split(Platform.pathSeparator).last)||
         await _type(child.path)!=FileSystemEntityType.file)return false;
    }
    return true;
  }

  Future<MetadataStorageWorker> _open(Directory dir) async{
    final raw=await _keys(dir).unlock(databasePath:_db(dir));
    try{
      final key=TestVaultKey.fromBytes(raw);
      try{return await MetadataStorageWorker.open(_db(dir),key:key);}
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
    if(await _legacyRecoveryPending(root))return VaultPresence.recoveryPending;
    if(await _absent(dir.path)){
      if(!await _absent(_reservation(root).path))return VaultPresence.recoveryPending;
      return _worker==null?VaultPresence.absent:VaultPresence.inconsistent;
    }
    if(!await _validLayout(dir))return VaultPresence.inconsistent;
    MetadataStorageWorker? opened;
    try{
      if(_worker!=null){await _verify(worker);return VaultPresence.ready;}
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
    if(_worker!=null||!await _absent(dir.path)||!await _absent(reservation.path)||
       await _legacyRecoveryPending(root))throw StateError('Existing or interrupted vault');
    await reservation.create(exclusive:true);
    await reservation.writeAsString('metadata-creation-approved-v3',flush:true);
    if(!await _absent(dir.path))throw StateError('Vault already present');
    await dir.create();
    final raw=await _keys(dir).initialize(databasePath:_db(dir));
    late String id;
    try{
      final key=TestVaultKey.fromBytes(raw);
      try{
        id=await MetadataVaultBootstrap.createFresh(path:_db(dir),key:key,
          journalName:request.journalName.trim(),displayName:request.displayName.trim(),
          cover:request.cover.name);
      }finally{key.destroy();}
    }finally{raw.fillRange(0,raw.length,0);}
    MetadataStorageWorker? opened;
    try{
      // Bootstrap isolate has exited; unwrap again from the device envelope.
      opened=await _open(dir);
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
      final marker=_marker(dir);
      await marker.create(exclusive:true);
      await marker.writeAsString('3',flush:true);
      if(!await _validLayout(dir))throw StateError('Unexpected vault layout');
      _worker=opened;opened=null;
      // Reservation remains as evidence. Valid active layout takes precedence.
    }finally{await opened?.close();}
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
