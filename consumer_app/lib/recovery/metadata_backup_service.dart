import 'dart:typed_data';
import 'package:navin_journal_editor/fictional_archive_exporter.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_editor/metadata_recovery_worker.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v4.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'backup_service.dart';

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
