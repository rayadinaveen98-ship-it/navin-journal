/// Fixture-only Android encrypted archive transport. Not an active backup
/// screen, vault activation, or cloud sync implementation.
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

class ArchiveSpoolReceipt {
  ArchiveSpoolReceipt._(this.length,this.sha256);
  final int length;
  final String sha256;
  factory ArchiveSpoolReceipt.parse(Map<dynamic,dynamic> raw){
    final length=raw['length'],digest=raw['sha256'];
    if(raw.length!=2||length is! int||length<1||
      length>MediaArchiveFixtureStore.maxSpoolBytes||digest is! String||
      digest.length!=64||!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)){
      throw const ArchiveRejected();
    }
    return ArchiveSpoolReceipt._(length,digest);
  }
  bool matches(ArchiveSpoolReceipt other)=>length==other.length&&sha256==other.sha256;
}

/// Incoming file is ciphertext ONLY, not an authenticated archive until the
/// recovery codec verifies it. Caller must explicitly reconcile/delete it.
class ImportedArchiveSpool {
  ImportedArchiveSpool._(this.file,this.receipt);
  final File file;
  final ArchiveSpoolReceipt receipt;
  Future<bool> isV5()async{
    if(await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file||
      await file.length()!=receipt.length)throw const ArchiveRejected();
    final handle=await file.open();
    try{
      final prefix=await handle.read(9);
      return ascii.decode(prefix,allowInvalid:true)=='NJRARC005';
    }finally{await handle.close();}
  }
  /// Only bounded legacy JSON can enter the old authenticated codec.
  /// A failed V5 authentication never calls this function.
  Future<Uint8List> readLegacy()async{
    if(await isV5()||receipt.length>12*1024*1024)throw const ArchiveRejected();
    final handle=await file.open();
    try{
      final bytes=await handle.read(receipt.length);
      if(bytes.length!=receipt.length||(await handle.read(1)).isNotEmpty||
        bytes.isEmpty||bytes.first!=123){
        bytes.fillRange(0,bytes.length,0);throw const ArchiveRejected();
      }
      return bytes;
    }finally{await handle.close();}
  }
}

class ArchiveSpoolFixture {
  ArchiveSpoolFixture({required this.privateRoot});
  final Future<Directory> Function() privateRoot;
  static const channel=MethodChannel('navin_journal/consumer_archive_fixture_v5');
  static bool _busy=false;

  Future<File> _spool(String token)async{
    final root=await privateRoot();
    if(await FileSystemEntity.type(root.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const ArchiveRejected();
    }
    return File((await root.resolveSymbolicLinks())+Platform.pathSeparator+'nj-v5-'+token+'.njr');
  }

  /// Export verification occurs in storage isolate, then native provider
  /// performs exact byte readback. Cancellation is not success.
  /// Private ciphertext spool retained on failure/cancel, never auto-adopted.
  Future<ArchiveSpoolReceipt?> export(MetadataStorageWorker worker,RecoveryKey recoveryKey)async{
    if(_busy||!worker.mediaFixture||worker.busy||worker.requiresReopen)throw const ArchiveRejected();
    _busy=true;
    try{
      final token=MetadataEditorSession.newEntryId(),spool=await _spool(token);
      final expected=ArchiveSpoolReceipt.parse(await worker.exportV5SpoolFixture(recoveryKey,spool.path));
      final raw=await channel.invokeMapMethod<String,dynamic>('export',
        {'token':token,'length':expected.length,'sha256':expected.sha256});
      if(raw==null)return null;
      final actual=ArchiveSpoolReceipt.parse(raw);
      if(!expected.matches(actual))throw const ArchiveRejected();
      // Only delete confirmed private spool, never the external provider file.
      await spool.delete();
      return actual;
    }finally{_busy=false;}
  }

  /// Native copies provider bytes into an exclusive private file with a hard
  /// bound and readback digest. No key or journal data decoded by transport.
  Future<ImportedArchiveSpool?> import()async{
    if(_busy)throw const ArchiveRejected();
    _busy=true;
    try{
      final token=MetadataEditorSession.newEntryId(),spool=await _spool(token);
      if(await FileSystemEntity.type(spool.path,followLinks:false)!=FileSystemEntityType.notFound){
        throw const ArchiveRejected();
      }
      final raw=await channel.invokeMapMethod<String,dynamic>('import',{'token':token});
      if(raw==null)return null;
      final receipt=ArchiveSpoolReceipt.parse(raw);
      if(await FileSystemEntity.type(spool.path,followLinks:false)!=FileSystemEntityType.file||
        await spool.length()!=receipt.length)throw const ArchiveRejected();
      return ImportedArchiveSpool._(spool,receipt);
    }finally{_busy=false;}
  }
}
