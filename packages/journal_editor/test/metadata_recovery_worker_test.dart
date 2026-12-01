import 'dart:io';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_editor/metadata_recovery_worker.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

void main(){
  test('background V4 restore and independent comparison reject wrong key',() async{
    final dir=Directory.systemTemp.createTempSync('nj-recovery-worker-');
    final original=TestVaultKey.random(),targetKey=TestVaultKey.random(),wrong=TestVaultKey.random();
    final recovery=RecoveryKey.random();
    try{
      final path=dir.path+'/source.db';
      final v=JournalVault.open(path,key:original,create:true);
      try{v.createJournal('Fictional');}finally{v.close();}
      await MetadataMigration.prepareFixture(path:path,key:original);
      final archive=await MetadataFixtureStore(path:path,key:original).exportV4(recovery);
      final target=Directory(dir.path+'/restored');
      final report=await MetadataRecoveryWorker.authenticate(archive,recovery);
      expect(report.writable,isTrue);expect(report.journals,1);
      await MetadataRecoveryWorker.restore(archive,recovery,targetKey,target);
      expect((await MetadataRecoveryWorker.compare(archive,recovery,targetKey,target)).journals,1);
      await expectLater(MetadataRecoveryWorker.compare(archive,recovery,wrong,target),throwsA(anything));
    }finally{original.destroy();targetKey.destroy();wrong.destroy();recovery.destroy();dir.deleteSync(recursive:true);}
  });
}
