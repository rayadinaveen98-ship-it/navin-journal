import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v4.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

void main(){
  test('saved media bytes persist, metadata projection omits payload, export preserves attachment',() async{
    final dir=Directory.systemTemp.createTempSync('nj-media-');
    final key=TestVaultKey.random(),recovery=RecoveryKey.random();
    MetadataStorageWorker? worker;
    try{
      final path=dir.path+'/vault.db';
      final base=JournalVault.open(path,key:key,create:true);
      late String entry;
      try{final j=base.createJournal('Fixture');entry=base.createEntry(journalId:j,title:'Sample',body:'Fictional');}
      finally{base.close();}
      await MetadataMigration.prepareFixture(path:path,key:key);
      worker=await MetadataStorageWorker.open(path,key:key);
      const id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final bytes=Uint8List.fromList([1,2,3,4]); // storage fixture, not decodable audio
      await worker.attachMedia(id:id,entryId:entry,expectedVersion:1,name:'Audio.mp3',mime:'audio/mpeg',bytes:bytes);
      final read=await worker.entry(entry);
      expect(read['attachments'][0].containsKey('data'),isFalse);
      expect(await worker.readMedia(entry,id),bytes);
      await expectLater(worker.attachMedia(id:id,entryId:entry,expectedVersion:1,name:'Audio.mp3',mime:'audio/mpeg',bytes:bytes),
        throwsA(isA<MetadataWorkerConflict>()));
      final archive=await worker.exportV4(recovery);
      final report=await ProductArchiveV4Codec().verify(recoveryKey:recovery,archive:archive);
      expect(report.snapshot['attachments'],hasLength(1));
      await worker.close();worker=await MetadataStorageWorker.open(path,key:key);
      expect(await worker.readMedia(entry,id),bytes);
    }finally{await worker?.close();key.destroy();recovery.destroy();dir.deleteSync(recursive:true);}
  });
}
