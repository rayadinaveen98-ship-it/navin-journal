/// QA-only off-UI recovery. Return record counts, never decrypted snapshots.
library;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/native_restore_publisher.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v4.dart';
import 'package:navin_journal_recovery_archive_spike/product_snapshot.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

class MetadataRecoveryReport {
  const MetadataRecoveryReport(this.format,this.journals,this.entries,this.revisions,this.attachments,this.writable,this.unknownProvenance);
  final String format;
  final int journals,entries,revisions,attachments;
  final bool writable,unknownProvenance;
  factory MetadataRecoveryReport.fromVerified(VerifiedMetadataArchive value){
    final s=value.snapshot;
    final j=s['journals'] as List;
    return MetadataRecoveryReport(value.sourceFormat,j.length,(s['entries'] as List).length,
      (s['revisions'] as List).length,(s['attachments'] as List).length,
      j.any((r)=>r['archived']==false&&r['deletedAtMs']==null),value.hasUnknownHistoricalProvenance);
  }
}

class MetadataRecoveryWorker {
  static Future<MetadataRecoveryReport> authenticate(Uint8List archive,RecoveryKey key)=>
    _run(archive,key);
  static Future<MetadataRecoveryReport> restore(Uint8List archive,RecoveryKey key,TestVaultKey databaseKey,Directory target)=>
    _run(archive,key,dbKey:databaseKey,path:target.path,restore:true);
  static Future<MetadataRecoveryReport> compare(Uint8List archive,RecoveryKey key,TestVaultKey databaseKey,Directory target)=>
    _run(archive,key,dbKey:databaseKey,path:target.path);

  static Future<MetadataRecoveryReport> _run(Uint8List archive,RecoveryKey key,{
    TestVaultKey? dbKey,String? path,bool restore=false,
  }) async{
    if(const bool.fromEnvironment('dart.vm.product')||archive.isEmpty||
       archive.length>ProductSnapshotCodec.maxPayloadBytes*2)throw const ArchiveRejected();
    final keyBytes=key.snapshot();
    final hex=dbKey?.hex;
    final dbBytes=hex==null?Uint8List(0):Uint8List.fromList([
      for(var i=0;i<hex.length;i+=2)int.parse(hex.substring(i,i+2),radix:16),
    ]);
    try{
      final archiveTransfer=TransferableTypedData.fromList([archive]);
      final keyTransfer=TransferableTypedData.fromList([keyBytes]);
      final dbTransfer=TransferableTypedData.fromList([dbBytes]);
      return await Isolate.run(()=>_recoveryTask(archiveTransfer,keyTransfer,dbTransfer,path,restore));
    }finally{keyBytes.fillRange(0,keyBytes.length,0);dbBytes.fillRange(0,dbBytes.length,0);}
  }
}

Future<MetadataRecoveryReport> _recoveryTask(TransferableTypedData a,TransferableTypedData k,
  TransferableTypedData d,String? path,bool restore) async{
  final archive=a.materialize().asUint8List(),raw=k.materialize().asUint8List(),db=d.materialize().asUint8List();
  RecoveryKey? key;
  TestVaultKey? dbKey;
  try{
    final owned=RecoveryKey.fromBytes(raw);key=owned;
    final verified=await ProductArchiveV4Codec().verify(recoveryKey:owned,archive:archive);
    final report=MetadataRecoveryReport.fromVerified(verified);
    if(path!=null){
      final ownedDb=TestVaultKey.fromBytes(db);dbKey=ownedDb;
      final target=Directory(path);
      if(restore){
        if(!report.writable)throw const ArchiveRejected();
        await MetadataArchiveRestorer().restoreNew(encryptedArchive:archive,recoveryKey:owned,
          destinationKey:ownedDb,destination:target);
      }
      if(!await NativeRestorePublisher.isReady(target))throw const ArchiveRejected();
      final state=await MetadataMigration.inspectFixture(path:target.path+'/journal.sqlite3',key:ownedDb);
      if(!MetadataArchiveRestorer.equivalent(verified.snapshot,state))throw const ArchiveRejected();
    }
    return report;
  }finally{
    key?.destroy();dbKey?.destroy();
    archive.fillRange(0,archive.length,0);raw.fillRange(0,raw.length,0);db.fillRange(0,db.length,0);
  }
}
