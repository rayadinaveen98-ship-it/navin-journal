import 'dart:typed_data';
import 'package:navin_journal_editor/fictional_archive_exporter.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_editor/metadata_recovery_worker.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v4.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'backup_service.dart';
import 'archive_spool_fixture.dart';
import 'package:navin_journal_editor/media_recovery_fixture_worker.dart';

/// Local encrypted manual backup only. Verification authenticates content,
/// not a test restore; device restoration is the separate fresh-install flow.
class MetadataBackupService implements JournalBackupService {
  MetadataBackupService(this.worker,this.documents);
  final MetadataStorageWorker worker;
  final BackupDocuments documents;
  @override Future<FictionalArchiveExportReceipt?> export() async{
    final key=RecoveryKey.random();
    Uint8List? bytes;
    try{
      final archive=await worker.exportV4(key);bytes=archive;
      final report=await MetadataRecoveryWorker.authenticate(archive,key);
      if(report.format!=ProductArchiveV4Codec.format)throw const ArchiveRejected();
      if(!await documents.write(archive))return null;
      return FictionalArchiveExportReceipt(manualRecoveryKey:key.exportForOfflineStorage(),
        encryptedArchiveBytes:archive.length,providerReadbackVerified:true);
    }finally{key.destroy();if(bytes!=null)bytes.fillRange(0,bytes.length,0);}
  }
  @override Future<ArchiveCheck?> verify(String keyText) async{
    final key=RecoveryKey.parse(keyText.trim());
    Uint8List? bytes;
    try{
      final archive=await documents.read();bytes=archive;
      if(archive==null)return null;
      final report=await MetadataRecoveryWorker.authenticate(archive,key);
      return ArchiveCheck(journals:report.journals,entries:report.entries,revisions:report.revisions,
        attachments:report.attachments,restorationTested:false,
        authenticatedFormat:report.format,unknownProvenance:report.unknownProvenance);
    }finally{key.destroy();if(bytes!=null)bytes.fillRange(0,bytes.length,0);}
  }
}


/// Schema4 QA backup export and verification. Legacy verification remains
/// available through the original small-archive service path. Fresh V5
/// activation is separate and deliberately not advertised as completed.
class MediaQaBackupService implements JournalBackupService{
  MediaQaBackupService(this.worker,this.spool,this.legacy);
  final MetadataStorageWorker worker;
  final ArchiveSpoolFixture spool;
  final BackupDocuments legacy;
  @override Future<FictionalArchiveExportReceipt?> export()async{
    final key=RecoveryKey.random();
    try{
      final receipt=await spool.export(worker,key);
      if(receipt==null)return null;
      return FictionalArchiveExportReceipt(manualRecoveryKey:key.exportForOfflineStorage(),
        encryptedArchiveBytes:receipt.length,providerReadbackVerified:true);
    }finally{key.destroy();}
  }
  @override Future<ArchiveCheck?> verify(String keyText)async{
    final key=RecoveryKey.parse(keyText.trim());
    try{
      final imported=await spool.import();
      if(imported==null)return null;
      if(!await imported.isV5()){
        final bytes=await imported.readLegacy();
        try{
          final legacyReport=await MetadataRecoveryWorker.authenticate(bytes,key);
          await imported.file.delete();
          return ArchiveCheck(journals:legacyReport.journals,entries:legacyReport.entries,
            revisions:legacyReport.revisions,attachments:legacyReport.attachments,
            restorationTested:false,authenticatedFormat:legacyReport.format,
            unknownProvenance:legacyReport.unknownProvenance);
        }finally{bytes.fillRange(0,bytes.length,0);}
      }
      final root=await legacy.privateRoot();
      final report=await MediaRecoveryFixtureWorker.authenticateV5(spool:imported.file,
        length:imported.receipt.length,sha256:imported.receipt.sha256,
        privateParent:root,recoveryKey:key);
      // Only verified private spool is removed. No external file changed.
      await imported.file.delete();
      return ArchiveCheck(journals:report['journals'] as int,entries:report['entries'] as int,
        revisions:report['revisions'] as int,attachments:report['attachments'] as int,
        restorationTested:false,authenticatedFormat:'NJR-RECOVERY-5',
        unknownProvenance:report['unknownProvenance'] as bool);
    }finally{key.destroy();}
  }
}
